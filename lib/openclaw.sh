#!/usr/bin/env bash
# DEPRECATED: gone in core v2.0.0 (docs/workstation-apps.md#openclaw-is-deprecated); an extension carries it instead.
# Declared OpenClaw configuration: compare it with the app's live settings, and push the difference
# (docs/workstation-apps.md, OpenClaw configuration). Generic: every machine detail lives in a policy folder.
#
# Usage: openclaw.sh check
#        openclaw.sh apply [--add-missing] [--roles]
#   Policy folder: settings key openclaw.policyDir, default ${XDG_CONFIG_HOME:-~/.config}/dotfiles/openclaw. It
#   holds policy.json ({"schemaVersion":1, "config":{...declared paths and values}, "agents":{"<id>":{...}}}; the
#   agents land at agents.entries.<id>) and roles/<id>.md (an agent's brief, its workspace AGENTS.md). No folder:
#   the feature is off, and both commands print nothing and exit 0.
#   check   read-only. Reads each declared top-level section with `openclaw config get <section> --json` (redacted;
#           never openclaw.json or its .bak files, never the gateway) and prints one drift row per finding, as
#           bin/drift prints them (kind TAB target TAB action):
#             openclaw-policy <path>        a declared leaf differs from the app's value
#             openclaw-agent <id> missing|extra   a declared agent is absent / an undeclared agent exists
#             openclaw-role <id>            roles/<id>.md differs from (or lacks) the agent's workspace AGENTS.md
#             openclaw-policy-refused       the policy is unusable (secret-looking leaf, null, READONLY switch, bad shape)
#             openclaw-probe-failed         the CLI or box could not be reached, or answered nonsense: never a pass
#           Exit 0 in sync, 1 on any row.
#   apply   builds a patch of only the differing declared leaves and runs `openclaw config patch --dry-run --json`. When
#           that passes it takes the gateway's own snapshot and revision hash (`openclaw gateway call config.get --json`), checks the
#           declared sections in it against the ones the patch was built from, and sends the patch with `openclaw gateway call config.patch --json` and that hash as baseHash,
#           so the write goes only through a running gateway, and only if the settings are still the ones it compared
#           (the gateway rejects a stale hash; there is no local-file fallback). Leaves whose change could restart the
#           gateway, and auth-mode changes (which can drop a saved credential), are left unapplied and reported. Never
#           restarts the gateway, never deletes an agent. A missing agent is added only with --add-missing; a role
#           brief is written only when the workspace has none, or with --roles. dotfiles apply never runs it.
#   The box: from outside it, the CLI runs through the container manager's exec, but only while the box is already running.
# Test seams: OPENCLAW_CLI (the CLI to run, directly), OPENCLAW_BOX (run it in this box), OPENCLAW_POLICY_DIR, OPENCLAW_CHEZMOI_ARGS,
# OPENCLAW_STATE_DIR (default ~/.openclaw), DOTFILES_CONTAINER_MARKER.
set -uo pipefail

MODE="${1:-}"
[ "$#" -eq 0 ] || shift
ADD_MISSING=false ROLES=false
case "$MODE" in
  check) [ "$#" -eq 0 ] || { echo "dotfiles openclaw: check takes no arguments" >&2; exit 2; } ;;
  apply)
    for a in "$@"; do
      case "$a" in
        --add-missing) ADD_MISSING=true ;;
        --roles) ROLES=true ;;
        *) echo "dotfiles openclaw: unknown option $a (apply takes --add-missing and --roles)" >&2; exit 2 ;;
      esac
    done ;;
  *) echo "usage: dotfiles openclaw check | apply [--add-missing] [--roles]" >&2; exit 2 ;;
esac

say() { echo "dotfiles openclaw: $*" >&2; }
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
command -v jq >/dev/null 2>&1 || { say "jq not found"; exit 1; }

STATE_DIR="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-openclaw.XXXXXXXX")" || exit 1
trap 'rm -rf "$TMPD"' EXIT

# ---- the policy folder ---------------------------------------------------------------------------------------

# chezmoi's settings partial; ${OPENCLAW_CHEZMOI_ARGS} is the same seam bin/drift's DRIFT_CHEZMOI_ARGS is.
# shellcheck disable=SC2206
CZ=(chezmoi ${OPENCLAW_CHEZMOI_ARGS:-})
settings_json=""
settings() {
  [ -n "$settings_json" ] || settings_json="$("${CZ[@]}" execute-template '{{ includeTemplate "dotfiles-settings" . }}' 2>"$TMPD/cz.err")" || {
    say "could not read the settings file: $(tail -n 1 "$TMPD/cz.err")"; return 1; }
}

POLICY_DIR="${OPENCLAW_POLICY_DIR:-}"
if [ -z "$POLICY_DIR" ]; then
  command -v chezmoi >/dev/null 2>&1 || { say "chezmoi not found"; exit 1; }
  settings || exit 1
  # One complete document, then one string from it: a parse that fails after printing a value must not select a path.
  POLICY_DIR=""
  if [ "$(jq -s length <<<"$settings_json" 2>/dev/null)" = 1 ]; then POLICY_DIR="$(jq -er '.openclaw.policyDir | strings' <<<"$settings_json" 2>/dev/null)" || POLICY_DIR=""; fi
  # An undecodable answer is not "no folder": the check must say it compared nothing.
  case "$POLICY_DIR" in
    /*) ;;
    *) emit openclaw-probe-failed "policy folder" "the settings did not give an absolute OpenClaw policy folder, so nothing was compared"; exit 1 ;;
  esac
fi
[ -d "$POLICY_DIR" ] || exit 0 # no folder: the feature is off and reports nothing

refuse() { emit openclaw-policy-refused "$1" "edit $POLICY_DIR/policy.json"; }

# One snapshot of the policy: everything below validates and compiles this copy, never the file again.
POLICY="$TMPD/policy.json"
[ -f "$POLICY_DIR/policy.json" ] || { refuse "policy.json is missing"; exit 1; }
cp "$POLICY_DIR/policy.json" "$TMPD/policy.raw" || { refuse "policy.json could not be read"; exit 1; }
[ "$(jq -s length "$TMPD/policy.raw" 2>/dev/null)" = 1 ] || { refuse "policy.json must hold exactly one JSON object"; exit 1; }
jq -c . "$TMPD/policy.raw" > "$POLICY" 2>"$TMPD/jq.err" || { refuse "policy.json is not valid JSON"; exit 1; }
jq -e 'type == "object"' "$POLICY" >/dev/null 2>&1 || { refuse "policy.json is not a JSON object"; exit 1; }

# Shape, then the things that must never be declared. A null would delete a key in a merge patch, and a leaf named
# like a credential, or holding one, belongs in OpenClaw's own secret handling, never in a folder kept in Git.
# env.vars.OPENCLAW_CONFIG_READONLY is refused because OpenClaw ignores it there (it reads the real environment).
# The roster is declared only in the agents table, which apply gates behind --add-missing: config.agents.entries
# and the legacy config.agents.list would write it around that gate. Messages name paths, never values.
# shellcheck disable=SC2016  # jq program
PROBLEMS="$(jq -r '
  def secretkey: ascii_downcase | gsub("tokens"; "") | test("token|password|passwd|secret|apikey|api_key|api-key|credential|privatekey|private_key|authorization|cookie|bearer");
  def secretval: type == "string" and test("://[^/@[:space:]]*:[^/@[:space:]]*@|^(sk-|ghp_|gho_|github_pat_|xox[abprs]-|AIza|ops_)|^(bearer|basic|digest) "; "i");
  def leafpaths: path(..|select(type != "object" or length == 0));
  ((keys_unsorted - ["schemaVersion", "config", "agents"])[] | "unknown key \(. | tojson) (keys: schemaVersion, config, agents)"),
  (if .schemaVersion == 1 then empty else "schemaVersion must be 1" end),
  (if has("config") and (.config | type) != "object" then "config must be an object" else empty end),
  (if has("agents") and (.agents | type) != "object" then "agents must be an object keyed by agent id" else empty end),
  (if has("config") and (.config | type) == "object" and (.config | has("agents")) then
     (if (.config.agents | type) != "object" then "config.agents must be an object"
      elif (.config.agents | has("entries")) or (.config.agents | has("list")) then "declare agents in the agents table, not config.agents.entries or config.agents.list"
      else empty end)
   else empty end),
  (if has("agents") and (.agents | type) == "object" then (.agents | to_entries[] |
     (if (.key | test("^[a-z0-9][a-z0-9_-]*$")) and (.value | type) == "object" then empty
      else "agents.\(.key): the id must be lower-case letters, digits, _ and -, and the entry an object" end)) else empty end),
  (try (if .config.env.vars | has("OPENCLAW_CONFIG_READONLY") then "env.vars.OPENCLAW_CONFIG_READONLY is declared; OpenClaw ignores it there" else empty end) catch empty),
  (. as $root | [leafpaths] | .[] as $p
   | ($root | getpath($p)) as $v
   | ($p | map(tostring) | join(".")) as $d
   | if $v == null then "\($d) is null, which would delete the key"
     elif ($p | map(select(type == "string") | secretkey) | any) then "\($d) looks like a secret"
     elif ($v | secretval) then "\($d) holds what looks like a credential"
     elif ($v | type) == "array" and ($v | map(secretval) | any) then "\($d) holds what looks like a credential"
     else empty end)
' "$POLICY" 2>"$TMPD/jq.err")" || { refuse "policy.json could not be checked: $(head -n 1 "$TMPD/jq.err")"; exit 1; }
if [ -n "$PROBLEMS" ]; then
  while IFS= read -r line; do refuse "$line"; done <<<"$PROBLEMS"
  exit 1
fi

probe_failed() { emit openclaw-probe-failed "$1" "$2"; }

# ---- reaching the CLI ----------------------------------------------------------------------------------------

# A read never starts a stopped box, which distrobox-enter would: inside a running box the CLI runs through the
# container manager's exec, which fails on a stopped one instead of starting it.
BOX="${OPENCLAW_BOX:-}"
CLI=()
MGR=""
if [ -n "${OPENCLAW_CLI:-}" ]; then
  CLI=("$OPENCLAW_CLI")
elif [ -z "$BOX" ] && [ -e "${DOTFILES_CONTAINER_MARKER:-/run/.containerenv}" ]; then
  CLI=("$HOME/.openclaw/bin/openclaw")
else
  if [ -z "$BOX" ]; then
    # Where the app lives decides how to reach it; if that cannot be read, the host CLI is a guess, not a default.
    target_failed() { probe_failed "install target" "could not read where OpenClaw is installed ($1), so nothing was compared"; exit 1; }
    command -v chezmoi >/dev/null 2>&1 || target_failed "chezmoi not found"
    # Absent installTarget is the one default (host); a present value must be a string, so false or null never means host.
    data_json="$("${CZ[@]}" data --format json 2>"$TMPD/cz.err")" || data_json=""
    target=""
    if [ "$(jq -s length <<<"$data_json" 2>/dev/null)" = 1 ]; then
      target="$(jq -er 'if type == "object" then (if has("installTarget") then .installTarget else "host" end) | strings else empty end' <<<"$data_json" 2>/dev/null)" || target=""
    fi
    case "$target" in
      host) ;;
      distrobox) BOX="${CONTAINER_ID:-ubuntu-dev}" ;;
      *) target_failed "${target:-no answer}: $(tail -n 1 "$TMPD/cz.err")" ;;
    esac
  fi
  if [ -n "$BOX" ]; then
    for MGR in "${DISTROBOX_CONTAINER_MANAGER:-}" podman docker; do
      [ -n "$MGR" ] && command -v "$MGR" >/dev/null 2>&1 && break
      MGR=""
    done
    CLI=("${MGR:-podman}" exec --user "$(id -un)" -e "HOME=$HOME" -w "$HOME" "$BOX" "$HOME/.openclaw/bin/openclaw")
  else CLI=("$HOME/.openclaw/bin/openclaw"); fi
fi
oc() { if command -v timeout >/dev/null 2>&1; then timeout 120 "${CLI[@]}" "$@"; else "${CLI[@]}" "$@"; fi; }
box_running() { [ -n "$MGR" ] && [ "$("$MGR" container inspect -f '{{.State.Running}}' "$BOX" 2>/dev/null)" = true ]; }

if [ -n "$BOX" ] && ! box_running; then
  probe_failed "box $BOX" "the box is not running, so nothing was compared; start it (open a terminal in it), then run again"
  exit 1
fi

# ---- reading the declared sections ---------------------------------------------------------------------------

# Declared = config with the agents table laid over agents.entries.
DECLARED="$TMPD/declared.json"
jq '(.config // {}) as $c
    | if has("agents") then $c * {agents: {entries: .agents}} else $c end' "$POLICY" > "$DECLARED" \
  || { probe_failed "policy" "could not compile the declared policy"; exit 1; }

single_doc() { [ "$(jq -s 'length' <<<"$1" 2>/dev/null)" = 1 ]; }

# <section> : VAL = its JSON. Returns 0 read, 1 this section failed (row printed), 2 the CLI or box failed (row
# printed; reading stops, so one transport failure is one row). One JSON document is the only acceptable answer:
# false and null are values, and empty or several documents are failures. The one failure that is data is the
# pinned CLI's JSON envelope saying the path is unset and the runtime default applies.
get_section() {
  local out rc msg
  out="$(oc config get "$1" --json 2>"$TMPD/err")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    if single_doc "$out" && jq -e '.ok == false and ((.error.message? // "") | type == "string")' <<<"$out" >/dev/null 2>&1; then
      msg="$(jq -r '.error.message' <<<"$out")"
      if grep -qi 'runtime default applies' <<<"$msg"; then VAL=null; return 0; fi
      probe_failed "openclaw config get $1" "OpenClaw refused: $(head -c 160 <<<"$msg" | tr '\n\t' '  ')"
      return 1
    fi
    probe_failed "openclaw config get $1" "exit $rc: $(head -c 200 "$TMPD/err" | tr '\n\t' '  '); is the box up and the CLI installed (dotfiles apps install openclaw)?"
    return 2
  fi
  single_doc "$out" || { probe_failed "openclaw config get $1" "did not answer exactly one JSON document"; return 1; }
  VAL="$out"
}

# Fill ACTUAL with every declared section. 0 on success; 1 when any read failed (rows printed).
read_actual() {
  local section rc=0 r sections
  echo '{}' > "$ACTUAL" || { probe_failed "openclaw config get" "could not prepare the snapshot"; return 1; }
  sections="$(jq -r 'keys_unsorted[]' "$DECLARED")" || { probe_failed "policy" "could not list the declared sections"; return 1; }
  while IFS= read -r section; do
    [ -n "$section" ] || continue
    get_section "$section"; r=$?
    if [ "$r" -ne 0 ]; then rc=1; [ "$r" -ne 2 ] || return 1; continue; fi
    if jq --arg s "$section" --argjson v "$VAL" '. + {($s): $v}' "$ACTUAL" > "$ACTUAL.new" && mv "$ACTUAL.new" "$ACTUAL"; then :
    else probe_failed "openclaw config get $section" "could not stage the answer"; rc=1; fi
  done <<<"$sections"
  return "$rc"
}
ACTUAL="$TMPD/actual.json"

# ---- comparing -----------------------------------------------------------------------------------------------

# DIFFS: one JSON line per finding, {t: "leaf"|"conflict"|"missing"|"extra", ...}. Objects are walked once down to their
# scalar and array leaves (an array is one value, compared whole); a declared empty object declares nothing, so
# undeclared members are never reported or touched, and a declared value over an existing object is a conflict that
# names the path only (printing or replacing the object would expose or drop its undeclared members). Leaves under a missing agent are not listed: the agent is one
# finding. An agent present but undeclared is reported only when the policy has an agents table.
compare() {
  # shellcheck disable=SC2016  # jq program
  DIFFS="$(jq -c -n --slurpfile d "$DECLARED" --slurpfile a "$ACTUAL" --slurpfile pol "$POLICY" '
    def leaves: if type == "object" then (if length == 0 then empty else to_entries[] | .key as $k | (.value | leaves) | {p: ([$k] + .p), v: .v} end) else {p: [], v: .} end;
    $d[0] as $d | $a[0] as $a | $pol[0] as $pol
    | ((($a.agents // {}).entries // {}) | if type == "object" then keys else [] end) as $have
    | (if $pol | has("agents") then ($pol.agents | keys) else [] end) as $declared
    | ($declared - $have) as $missing
    | ( ($d | leaves | select((.p | length) > 0) | . as $l
         | select((($l.p | length) >= 3 and $l.p[0] == "agents" and $l.p[1] == "entries" and ($missing | index($l.p[2])) != null) | not)
         | {p: $l.p, want: $l.v, have: ($a | try getpath($l.p) catch null)}
         | select(.want != .have)
         | if (.have | type) == "object" then {t: "conflict", p: .p} else {t: "leaf"} + . end),
        ($missing[] | {t: "missing", id: .}),
        (if ($pol | has("agents")) then ($have - $declared)[] | {t: "extra", id: .} else empty end) )
  ' 2>"$TMPD/jq.err")" || { probe_failed "openclaw config get" "could not compare: $(head -n 1 "$TMPD/jq.err")"; return 1; }
}

dotted() { jq -r 'map(tostring | if test("^[A-Za-z_][A-Za-z0-9_-]*$") then "." + . else "[\(tojson)]" end) | join("") | ltrimstr(".")' <<<"$1"; }
short() { local s; s="$(jq -c . <<<"$1")"; [ "${#s}" -le 80 ] && printf '%s' "$s" || printf '%s…' "${s:0:79}"; }

# A declared leaf apply will not write, and why. OpenClaw's reload planner (docs.openclaw.ai/gateway/configuration/hot-reload)
# restarts the gateway for any path that matches no hot-apply rule, and apply never restarts it, so only paths documented
# as applying without a restart are written. Held even though they look like hot paths: tools.gatewayPolicy (restart-only)
# and gateway.reload (re-enabling reload can schedule a restart for deferred changes); plugins are held as a whole,
# because a plugin's own policy can require a restart. An auth mode change is held for a second reason: the pinned CLI
# can drop a saved password or token when the mode changes, and saved credentials are not this tool's to remove.
RESTART_WHY="a change here can restart the gateway, which apply never does"
held_reason() { # <dotted path>
  case "$1" in
    auth.mode|*.auth.mode) echo "changing an auth mode can remove a saved credential, which is not managed here" ;;
    tools.gatewayPolicy|tools.gatewayPolicy.*|gateway.reload|gateway.reload.*) echo "$RESTART_WHY" ;;
    agents|agents.*|models|models.*|auth.order|auth.order.*|auth.profiles|auth.profiles.*|broadcast|broadcast.*|session|session.*|\
    messages|messages.*|tools|tools.*|skills|skills.*|hooks|hooks.*|cron|cron.*|ui|ui.*|logging|logging.*|identity|identity.*|\
    bindings|bindings.*|surfaces|surfaces.*|gateway.remote.*|gateway.publicOrigin|gateway.tools.*|\
    gateway.terminal.*|gateway.http.endpoints.*) ;;
    *) echo "$RESTART_WHY" ;;
  esac
}

# ---- role briefs ---------------------------------------------------------------------------------------------

# An agent's effective workspace in the roster that exists now, as OpenClaw resolves it: its own workspace; else, for
# the only agent there is, agents.defaults.workspace or <state dir>/workspace; else <agents.defaults.workspace>/<id>,
# else <state dir>/workspace-<id>. Apply reads it again after the write, so a moved workspace is followed.
workspace_of() { # <id>
  local ws
  ws="$(jq -r --arg id "$1" --arg state "$STATE_DIR" '
    (.agents.entries // {}) as $e
    | ($e[$id].workspace
       // (if ($e | length) == 1 and ($e | has($id)) then (.agents.defaults.workspace // "\($state)/workspace") else empty end)
       // ((.agents.defaults.workspace) | if . then "\(.)/\($id)" else empty end)
       // "\($state)/workspace-\($id)")' "$ACTUAL" 2>/dev/null)"
  # shellcheck disable=SC2088  # a literal ~/ the config may hold
  case "$ws" in "~/"*) ws="$HOME/${ws#??}" ;; esac
  realpath -m "$ws" 2>/dev/null || printf '%s\n' "$ws"
}

ROLE_IDS=() ROLE_WS=() ROLE_BLOCKED=()
# The roles/<id>.md files of declared agents that exist in the roster now (a missing agent has no workspace to
# brief), each with its workspace resolved once: checking and publishing both use that one answer. Two agents
# resolving to one destination are blocked.
collect_roles() {
  local f id w i j
  ROLE_IDS=() ROLE_WS=() ROLE_BLOCKED=()
  [ -d "$POLICY_DIR/roles" ] || return 0
  for f in "$POLICY_DIR"/roles/*.md; do
    [ -f "$f" ] || continue
    id="$(basename "$f" .md)"
    jq -e --arg id "$id" '(.agents // {}) | has($id)' "$POLICY" >/dev/null 2>&1 || continue
    jq -e --arg id "$id" '(.agents.entries // {}) | has($id)' "$ACTUAL" >/dev/null 2>&1 || continue
    ROLE_IDS+=("$id"); ROLE_WS+=("$(workspace_of "$id")")
  done
  for i in "${!ROLE_IDS[@]}"; do
    for j in "${!ROLE_IDS[@]}"; do
      if [ "$i" != "$j" ] && [ "${ROLE_WS[$i]}" = "${ROLE_WS[$j]}" ]; then ROLE_BLOCKED+=("${ROLE_IDS[$i]}"); break; fi
    done
  done
}
blocked() { local b; for b in "${ROLE_BLOCKED[@]+"${ROLE_BLOCKED[@]}"}"; do [ "$b" = "$1" ] && return 0; done; return 1; }

# From outside the box, OpenClaw's files are reached through the host. Only the home folder is known to be the same
# folder in both views, so any other workspace is neither read nor written.
shared_view() { # <absolute path>
  local home
  [ -z "$BOX" ] && return 0
  home="$(realpath -m "$HOME" 2>/dev/null)" || return 1
  case "$1" in "$home"/*) return 0 ;; *) return 1 ;; esac
}

role_state() { # <id> <workspace> : same | missing | differs | unshared | unresolved (a link or a folder where the brief belongs counts as differing)
  local w="$2" dest
  case "$w" in /*) ;; *) echo unresolved; return ;; esac
  shared_view "$w" || { echo unshared; return; }
  dest="$w/AGENTS.md"
  if [ -L "$dest" ]; then echo differs
  elif [ ! -e "$dest" ]; then echo missing
  elif [ -f "$dest" ] && cmp -s "$POLICY_DIR/roles/$1.md" "$dest"; then echo same
  else echo differs; fi
}

# The destination itself is the only thing the publishing calls touch: perl's link(2) fails if anything is there,
# and rename(2) replaces a file or link but fails on a folder, so neither can place the brief inside a folder.
publish() { # <create|replace> <temp> <dest>
  perl -e 'my ($m, $t, $d) = @ARGV; exit(($m eq "create" ? link($t, $d) : rename($t, $d)) ? 0 : 1)' "$1" "$2" "$3"
}

# <id> <workspace, already verified by role_state> <yes|no: may replace an existing brief> : a temp file in the workspace,
# then publish. A link or other non-file already at the destination is refused up front. A link that appears after
# that check makes create-only fail, and under --roles is replaced by the rename itself (the entry is replaced, the
# link is never followed). An existing brief keeps its permissions; if they cannot be read nothing is written.
write_role() {
  local w="$2" dest tmp mode
  dest="$w/AGENTS.md"
  command -v perl >/dev/null 2>&1 || { say "perl not found; not writing $dest"; return 1; }
  if [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -f "$dest" ]; }; then say "$dest is not a regular file; not writing it"; return 1; fi
  mkdir -p "$w" || { say "could not create $w"; return 1; }
  if [ -f "$dest" ]; then
    mode="$(stat -c %a "$dest" 2>/dev/null || stat -f %Lp "$dest" 2>/dev/null)"
    [ -n "$mode" ] || { say "could not read the permissions of $dest; not replacing it"; return 1; }
  else mode="$(printf '%o' $((0666 & ~$(umask))))"; fi
  tmp="$(mktemp "$w/.AGENTS.md.XXXXXXXX")" || { say "could not write in $w"; return 1; }
  if ! { cp "$POLICY_DIR/roles/$1.md" "$tmp" && chmod "$mode" "$tmp"; }; then rm -f "$tmp"; say "could not write $dest"; return 1; fi
  if [ "$3" = yes ]; then
    publish replace "$tmp" "$dest" || { rm -f "$tmp"; say "could not replace $dest (a folder or something else is there now)"; return 1; }
  else
    publish create "$tmp" "$dest" || { rm -f "$tmp"; say "$dest appeared meanwhile; not overwriting it (--roles replaces)"; return 1; }
    rm -f "$tmp"
  fi
  say "wrote $dest"
}

# ---- check ---------------------------------------------------------------------------------------------------

read_actual || exit 1
compare || exit 1

if [ "$MODE" = check ]; then
  rows=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$(jq -r .t <<<"$line")" in
      leaf)
        dp="$(dotted "$(jq -c .p <<<"$line")")"; why="$(held_reason "$dp")"
        if [ -n "$why" ]; then
          emit openclaw-policy "$dp" "apply leaves this one to you, because $why (have $(short "$(jq -c .have <<<"$line")"), want $(short "$(jq -c .want <<<"$line")"))"
        else
          emit openclaw-policy "$dp" "dotfiles openclaw apply (have $(short "$(jq -c .have <<<"$line")"), want $(short "$(jq -c .want <<<"$line")"))"
        fi ;;
      conflict)
        emit openclaw-policy "$(dotted "$(jq -c .p <<<"$line")")" \
          "OpenClaw holds an object here and the policy declares a single value; declare the object's members instead (apply leaves it alone)" ;;
      missing) emit openclaw-agent "$(jq -r .id <<<"$line") missing" "dotfiles openclaw apply --add-missing" ;;
      extra) emit openclaw-agent "$(jq -r .id <<<"$line") extra" "declare it in $POLICY_DIR/policy.json, or leave it: apply never deletes an agent" ;;
    esac
    rows=$((rows + 1))
  done <<<"$DIFFS"
  collect_roles
  for i in "${!ROLE_IDS[@]}"; do
    id="${ROLE_IDS[$i]}" w="${ROLE_WS[$i]}"
    if blocked "$id"; then
      emit openclaw-role "$id" "shares its workspace with another agent that has a brief; give each its own workspace"
      rows=$((rows + 1)); continue
    fi
    st="$(role_state "$id" "$w")"
    case "$st" in
      same) continue ;;
      unshared) emit openclaw-role "$id" "its workspace $w is not under the home folder the box shares, so it was not compared; manage its brief inside the box" ;;
      unresolved) emit openclaw-role "$id" "its workspace did not resolve to an absolute folder, so it was not compared" ;;
      *) emit openclaw-role "$id" "dotfiles openclaw apply --roles (the workspace brief $( [ "$st" = missing ] && echo 'is missing; plain apply writes it' || echo differs))" ;;
    esac
    rows=$((rows + 1))
  done
  [ "$rows" -eq 0 ] && { say "the declared policy is in sync"; exit 0; }
  exit 1
fi

# The endpoint both gateway calls are bound to (--expect-url). The pinned CLI can resolve a remote gateway, whose own
# hash and path could look identical, and an SSH tunnel to one is a loopback URL too. So only the CLI's own implicit
# local route is accepted (mode local, source "local loopback"), and the calls fail if the endpoint changes.
GWURL=""
gateway_url() {
  local out
  if out="$(oc status --json 2>"$TMPD/err")" && single_doc "$out"; then
    GWURL="$(jq -er '.gateway | select(.mode == "local" and .urlSource == "local loopback") | .url | strings | select(test("^wss?://(127[.]0[.]0[.]1|localhost|\\[::1\\])(:[0-9]+)?/?$"))' <<<"$out" 2>/dev/null)" && return 0
  fi
  GWURL=""
  say "could not confirm the local gateway's endpoint (the write goes only to a loopback gateway); nothing was written"
  return 1
}

# The gateway's own redacted snapshot (`gateway call config.get --json`): its revision hash is HASH, its config is
# SNAPCONF. This is also the check that a gateway answers at all: that call has no local-file fallback. Without
# --json the CLI prints a heading before the result, which is not one document.
get_snapshot() {
  local out
  gateway_url || return 1
  out="$(oc gateway call config.get --params '{}' --expect-url "$GWURL" --admin --json 2>"$TMPD/err")" || { say "no running gateway answered (the write goes only through one): $(head -c 200 "$TMPD/err"); nothing was written"; return 1; }
  if single_doc "$out"; then
    HASH="$(jq -er '(.payload.hash // .hash) | strings | select(length > 0)' <<<"$out" 2>/dev/null)" || HASH=""
    jq -e '(.payload.config // .config) | objects' <<<"$out" >/dev/null 2>&1 && jq -c '(.payload.config // .config)' <<<"$out" > "$SNAPCONF" || HASH=""
  else HASH=""; fi
  SNAPPATH="$(jq -er '(.payload.path // .path) | strings | select(length > 0)' <<<"$out" 2>/dev/null)" || SNAPPATH=""
  [ -n "$HASH" ] || { say "the gateway gave no revision hash with a config snapshot; nothing was written"; return 1; }
}
SNAPCONF="$TMPD/snapshot-config.json"; SNAPPATH=""

# ACTUAL, rebuilt from that snapshot: the declared sections as the gateway holds them at HASH.
actual_from_snapshot() {
  if jq --slurpfile d "$DECLARED" '. as $c | $d[0] | keys_unsorted | map({key: ., value: $c[.]}) | from_entries' "$SNAPCONF" > "$ACTUAL.new" && mv "$ACTUAL.new" "$ACTUAL"; then :
  else say "could not read the declared sections from the gateway's snapshot; nothing was written"; return 1; fi
}

# ---- apply ---------------------------------------------------------------------------------------------------

PATCH="$TMPD/patch.json5"
echo '{}' > "$PATCH" || { say "could not prepare the patch"; exit 1; }
patch_set() { # <path as JSON array> <value as JSON>
  if jq --argjson p "$1" --argjson v "$2" 'setpath($p; $v)' "$PATCH" > "$PATCH.new" && mv "$PATCH.new" "$PATCH"; then :
  else say "could not build the patch"; exit 1; fi
}
REPLACE=() PATHS=() CONFLICTS=0 HELD=0
changes=0 added=()
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case "$(jq -r .t <<<"$line")" in
    leaf)
      dp="$(dotted "$(jq -c .p <<<"$line")")"; why="$(held_reason "$dp")"
      if [ -n "$why" ]; then say "$dp left unapplied: $why; change it yourself if you want it"; HELD=$((HELD + 1)); continue; fi
      patch_set "$(jq -c .p <<<"$line")" "$(jq -c .want <<<"$line")"
      PATHS+=("$dp")
      # an array is replaced whole, not merged element by element
      [ "$(jq -r '.want | type' <<<"$line")" != array ] || REPLACE+=("$dp")
      changes=$((changes + 1)) ;;
    missing)
      id="$(jq -r .id <<<"$line")"
      agent_why=""
      if $ADD_MISSING; then
        # every leaf of the new entry is held to the same rule as a declared leaf
        # the leaf list is taken first so a failed scan cannot pass as "no held leaf"
        if aleaves="$(jq -c --arg id "$id" '["agents","entries",$id] as $b | .agents[$id] | path(..|select(type != "object" or length == 0)) | $b + .' "$POLICY")"; then
          while IFS= read -r ap; do
            [ -n "$ap" ] || continue
            agent_why="$(held_reason "$(dotted "$ap")")"; [ -z "$agent_why" ] || { say "agent $id is declared but left unadded: $(dotted "$ap") $agent_why"; break; }
          done <<<"$aleaves"
        else
          agent_why="could not be inspected"; say "agent $id is declared but left unadded: its settings could not be inspected"
        fi
      fi
      if [ -n "$agent_why" ]; then HELD=$((HELD + 1))
      elif $ADD_MISSING; then
        patch_set "$(jq -cn --arg id "$id" '["agents", "entries", $id]')" "$(jq -c --arg id "$id" '.agents[$id]' "$POLICY")"
        PATHS+=("agents.entries.$id (new agent)"); added+=("$id")
        changes=$((changes + 1))
      else
        say "agent $id is declared but missing; add it with --add-missing"
      fi ;;
    conflict) say "$(dotted "$(jq -c .p <<<"$line")") is an object in OpenClaw but a single value in the policy; not changed, declare its members instead"; CONFLICTS=1 ;;
    extra) say "agent $(jq -r .id <<<"$line") is not declared; apply never deletes an agent" ;;
  esac
done <<<"$DIFFS"

FAILED=0
[ $((CONFLICTS + HELD)) -eq 0 ] || FAILED=1
if [ "$changes" -gt 0 ]; then
  # Paths only: a patch value is never echoed.
  say "patch: $(printf '%s, ' "${PATHS[@]}" | sed 's/, $//')"
  RARGS=(); for r in "${REPLACE[@]+"${REPLACE[@]}"}"; do RARGS+=(--replace-path "$r"); done
  dry="$(oc config patch --file "$PATCH" --dry-run --json "${RARGS[@]+"${RARGS[@]}"}" 2>"$TMPD/err")"; rc=$?
  if [ "$rc" -ne 0 ] || ! single_doc "$dry" || ! jq -e 'type == "object" and .ok == true and ((.errors // []) | length == 0)' <<<"$dry" >/dev/null 2>&1; then
    say "the dry run did not pass, so nothing was written (exit $rc):"
    { jq -r '.errors[]? | "  \(.kind): \(.message)"' <<<"$dry" 2>/dev/null; head -c 400 "$TMPD/err"; } >&2
    exit 1
  fi
  # The write goes to the gateway itself (`gateway call config.patch`, which has no local-file fallback) and carries the
  # revision hash of the snapshot it was compared against. The patch was built from the CLI's reads, so the gateway's
  # snapshot must give the same findings: a different owner or profile, or a change since, writes nothing.
  get_snapshot || exit 1
  before="$DIFFS"; cp "$ACTUAL" "$ACTUAL.cli" || { say "could not keep the CLI's reading; nothing was written"; exit 1; }
  actual_from_snapshot && compare || exit 1
  # Equal findings are not enough: a different gateway, or a limited view that omits a declared section, can show the
  # same drift. Every declared section must read the same through both routes (a comparison that errors refuses too),
  # and the gateway must name the very config file the CLI dry-ran.
  dryfile="$(jq -r '.configPath | strings' <<<"$dry" 2>/dev/null)" || dryfile=""
  if [ "$DIFFS" != "$before" ] || ! jq -en --slurpfile a "$ACTUAL.cli" --slurpfile b "$ACTUAL" '$a[0] == $b[0]' >/dev/null 2>&1; then
    say "the gateway's settings differ from the ones the patch was built from (a changed setting, or a different gateway than the CLI reads); nothing was written. Run again"
    exit 1
  fi
  if [ -z "$dryfile" ] || [ "$dryfile" != "$SNAPPATH" ]; then
    say "the gateway's config file is not the one the CLI dry-ran; nothing was written"
    exit 1
  fi
  params="$(jq -cn --rawfile raw "$PATCH" --arg h "$HASH" --args '{raw: $raw, baseHash: $h, replacePaths: $ARGS.positional, response: "summary", note: "dotfiles openclaw apply"}' "${REPLACE[@]+"${REPLACE[@]}"}")" \
    || { say "could not build the gateway request; nothing was written"; exit 1; }
  out="$(oc gateway call config.patch --params "$params" --expect-url "$GWURL" --admin --json 2>"$TMPD/err")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    # A refused write after the gateway saved it is possible (saved, not applied); only its receipt says so.
    if jq -e '(.error.details // .details // .payload.details // {}) | .persistedConfig' <<<"$out" >/dev/null 2>&1; then
      say "the gateway saved the change but could not apply it (exit $rc); check with 'dotfiles openclaw check', and restart the gateway yourself if needed: $(head -c 300 "$TMPD/err")"
    else
      say "the gateway did not confirm the write (exit $rc), so it may or may not have been saved; run 'dotfiles openclaw check' before running again: $(head -c 300 "$TMPD/err") $(head -c 300 <<<"$out")"
    fi
    exit 1
  fi
  # Only a receipt that says ok:true confirms the write; any other JSON is not one.
  if ! single_doc "$out" || ! jq -e '(.payload // .) | type == "object" and .ok == true' <<<"$out" >/dev/null 2>&1; then
    say "the gateway answered the write without a success receipt, so it is unconfirmed; run 'dotfiles openclaw check'"
    exit 1
  fi
  if jq -e '(.payload // .) | .restartPending == true' <<<"$out" >/dev/null 2>&1; then
    say "saved $changes declared change(s), but the gateway has a restart pending before they are active; I never restart it"
  elif jq -e '(.payload // .) | .sentinel.payload.stats.requiresRestart == true' <<<"$out" >/dev/null 2>&1; then
    say "saved $changes declared change(s); the gateway says they need a restart to become active, which you do yourself"
  else
    say "saved $changes declared change(s); the gateway acknowledged the write ('dotfiles openclaw check' reads the saved settings, not whether they are active)"
  fi
  jq -r '(.payload // .) | .billingRouteWarnings[]? | "OpenClaw warns: \(.)"' <<<"$out" >&2 2>/dev/null
else
  if [ $((CONFLICTS + HELD)) -eq 0 ]; then say "no declared config differs"; else say "no config changes were applied; the findings above were left unapplied"; fi
fi

# Role briefs: written when the workspace has none; overwritten only with --roles. They follow the roster as the write
# left it, so an agent the gateway did not confirm gets no brief.
if [ "$changes" -gt 0 ]; then
  read_actual && compare || exit 1
  for id in "${added[@]+"${added[@]}"}"; do
    jq -e --arg id "$id" '(.agents.entries // {}) | has($id)' "$ACTUAL" >/dev/null 2>&1 || { say "agent $id is not in the roster after the write; no brief written for it"; FAILED=1; }
  done
fi
collect_roles
for i in "${!ROLE_IDS[@]}"; do
  id="${ROLE_IDS[$i]}" w="${ROLE_WS[$i]}"
  if blocked "$id"; then say "agent $id shares its workspace with another agent that has a brief; not writing it"; FAILED=1; continue; fi
  case "$(role_state "$id" "$w")" in
    same) ;;
    unshared) say "$w is not under the home folder the box shares; not writing agent $id's brief from outside the box"; FAILED=1 ;;
    unresolved) say "agent $id's workspace did not resolve to an absolute folder; not writing its brief"; FAILED=1 ;;
    missing) write_role "$id" "$w" no || FAILED=1 ;;
    differs)
      if $ROLES; then write_role "$id" "$w" yes || FAILED=1
      else say "$w/AGENTS.md differs from roles/$id.md; replace it with --roles"; fi ;;
  esac
done
exit "$FAILED"
