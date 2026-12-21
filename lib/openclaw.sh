#!/usr/bin/env bash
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
#   apply   builds a patch of only the differing declared leaves, runs `openclaw config patch --dry-run --json`, and
#           only when that passes sends the patch (OpenClaw hands it to a running gateway as one config.patch). Never
#           restarts the gateway, never deletes an agent. A missing agent is added only with --add-missing; a role
#           brief is written only when the workspace has none, or with --roles. dotfiles apply never runs it.
# Test seams: OPENCLAW_CLI (the CLI to run, directly), OPENCLAW_POLICY_DIR, OPENCLAW_CHEZMOI_ARGS,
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
  POLICY_DIR="$(jq -r '.openclaw.policyDir' <<<"$settings_json")"
fi
[ -d "$POLICY_DIR" ] || exit 0 # no folder: the feature is off and reports nothing

refuse() { emit openclaw-policy-refused "$1" "edit $POLICY_DIR/policy.json"; }

POLICY="$POLICY_DIR/policy.json"
[ -f "$POLICY" ] || { refuse "policy.json is missing"; exit 1; }
jq -e 'type == "object"' "$POLICY" >/dev/null 2>&1 || { refuse "policy.json is not a JSON object"; exit 1; }

# Shape, then the things that must never be declared. A null would delete a key in a merge patch, and a leaf named
# like a credential, or holding one, belongs in OpenClaw's own secret handling, never in a folder kept in Git.
# env.vars.OPENCLAW_CONFIG_READONLY is refused because OpenClaw ignores it there (it reads the real environment).
# shellcheck disable=SC2016  # jq program
PROBLEMS="$(jq -r '
  def secretkey: ascii_downcase | gsub("tokens"; "") | test("token|password|passwd|secret|apikey|api_key|api-key|credential|privatekey|private_key");
  def secretval: type == "string" and test("://[^/@[:space:]]*:[^/@[:space:]]*@|^(sk-|ghp_|gho_|github_pat_|xox[abprs]-|AIza|ops_)|^Bearer ");
  def leafpaths: path(..|select(type != "object" or length == 0));
  ((keys_unsorted - ["schemaVersion", "config", "agents"])[] | "unknown key \(. | tojson) (keys: schemaVersion, config, agents)"),
  (if .schemaVersion == 1 then empty else "schemaVersion must be 1" end),
  (if (.config // {} | type) == "object" then empty else "config must be an object" end),
  (if (.agents // {} | type) == "object" then empty else "agents must be an object keyed by agent id" end),
  (if (.config // {} | type) == "object" and (.config.agents // {} | type) == "object" and (.config.agents | has("entries"))
   then "declare agents in the agents table, not config.agents.entries" else empty end),
  (if (.agents // {} | type) == "object" then ((.agents // {}) | to_entries[] |
     (if (.key | test("^[a-z0-9][a-z0-9_-]*$")) and (.value | type) == "object" then empty
      else "agents.\(.key): the id must be lower-case letters, digits, _ and -, and the entry an object" end)) else empty end),
  (try (.config.env.vars | has("OPENCLAW_CONFIG_READONLY")) catch false
   | if . then "env.vars.OPENCLAW_CONFIG_READONLY is declared; OpenClaw ignores it there" else empty end),
  (. as $root | [leafpaths] | .[] as $p
   | ($root | getpath($p)) as $v
   | ($p | map(tostring) | join(".")) as $d
   | if $v == null then "\($d) is null, which would delete the key"
     elif ($p | map(select(type == "string") | secretkey) | any) then "\($d) looks like a secret"
     elif ($v | secretval) then "\($d) holds what looks like a credential"
     elif ($v | type) == "array" and ($v | map(secretval) | any) then "\($d) holds what looks like a credential"
     else empty end)
' "$POLICY" 2>"$TMPD/jq.err")" || { refuse "policy.json: $(head -n 1 "$TMPD/jq.err")"; exit 1; }
if [ -n "$PROBLEMS" ]; then
  while IFS= read -r line; do refuse "$line"; done <<<"$PROBLEMS"
  exit 1
fi

# ---- reaching the CLI ----------------------------------------------------------------------------------------

CLI=()
if [ -n "${OPENCLAW_CLI:-}" ]; then
  CLI=("$OPENCLAW_CLI")
elif [ -e "${DOTFILES_CONTAINER_MARKER:-/run/.containerenv}" ]; then
  CLI=("$HOME/.openclaw/bin/openclaw")
else
  target=""
  if command -v chezmoi >/dev/null 2>&1 && settings 2>/dev/null; then
    target="$("${CZ[@]}" data --format json 2>/dev/null | jq -r '.installTarget // empty' 2>/dev/null)"
  fi
  if [ "$target" = distrobox ]; then
    CLI=(distrobox-enter -n "${CONTAINER_ID:-ubuntu-dev}" -- "$HOME/.openclaw/bin/openclaw")
  else
    CLI=("$HOME/.openclaw/bin/openclaw")
  fi
fi
oc() { if command -v timeout >/dev/null 2>&1; then timeout 120 "${CLI[@]}" "$@"; else "${CLI[@]}" "$@"; fi; }

probe_failed() { emit openclaw-probe-failed "$1" "$2"; }

# ---- reading the declared sections ---------------------------------------------------------------------------

# Declared = config with the agents table laid over agents.entries.
DECLARED="$TMPD/declared.json"
jq '(.config // {}) as $c
    | if has("agents") then $c * {agents: {entries: .agents}} else $c end' "$POLICY" > "$DECLARED"

ACTUAL="$TMPD/actual.json"
echo '{}' > "$ACTUAL"
SECTIONS="$(jq -r 'keys_unsorted[]' "$DECLARED")"
read_failed=0
while IFS= read -r section; do
  [ -n "$section" ] || continue
  out="$(oc config get "$section" --json 2>"$TMPD/err")" && rc=0 || rc=$?
  if [ "$rc" -ne 0 ] && ! grep -qiE 'unset|runtime default|not set' <<<"$out"; then
    probe_failed "openclaw config get $section" "$(printf 'exit %s: %s' "$rc" "$(head -c 200 "$TMPD/err" | tr '\n\t' '  ')"); is the box up and the CLI installed (dotfiles apps install openclaw)?"
    read_failed=1
    # one unreachable CLI is one row, not one per section
    [ "$rc" -ne 126 ] && [ "$rc" -ne 127 ] || break
    continue
  fi
  val=null
  if [ -n "$out" ]; then
    if jq -e . >/dev/null 2>&1 <<<"$out"; then val="$out"
    elif [ "$rc" -eq 0 ]; then
      probe_failed "openclaw config get $section" "answered something that is not JSON: $(head -c 80 <<<"$out" | tr '\n\t' '  ')"
      read_failed=1; continue
    fi
  fi
  jq --arg s "$section" --argjson v "$val" '. + {($s): $v}' "$ACTUAL" > "$ACTUAL.new" && mv "$ACTUAL.new" "$ACTUAL"
done <<<"$SECTIONS"
[ "$read_failed" -eq 0 ] || exit 1

# ---- comparing -----------------------------------------------------------------------------------------------

# One JSON line per finding: {t: "leaf"|"missing"|"extra", ...}. Leaves under a missing agent are not listed:
# the agent is one finding. An agent in the actual entries but not declared is only reported when the policy
# has an agents table.
# shellcheck disable=SC2016  # jq program
DIFFS="$(jq -c -n --slurpfile d "$DECLARED" --slurpfile a "$ACTUAL" --slurpfile pol "$POLICY" '
  $d[0] as $d | $a[0] as $a | $pol[0] as $pol
  | ((($a.agents // {}).entries // {}) | if type == "object" then keys else [] end) as $have
  | (if $pol | has("agents") then ($pol.agents | keys) else [] end) as $declared
  | ($declared - $have) as $missing
  | [ ($d | path(..|select(type != "object" or length == 0))) as $p
      | select($p != [])
      | select((($p | length) >= 3 and $p[0] == "agents" and $p[1] == "entries" and ($missing | index($p[2])) != null) | not)
      | {p: $p, want: ($d | getpath($p)), have: ($a | try getpath($p) catch null)}
      | select(.want != .have) | {t: "leaf"} + . ][],
    ($missing[] | {t: "missing", id: .}),
    ($have - $declared | if ($pol | has("agents")) then .[] | {t: "extra", id: .} else empty end)
' 2>"$TMPD/jq.err")" || { probe_failed "openclaw config get" "could not compare: $(head -n 1 "$TMPD/jq.err")"; exit 1; }

dotted() { jq -r 'map(tostring | if test("^[A-Za-z_][A-Za-z0-9_-]*$") then "." + . else "[\(tojson)]" end) | join("") | ltrimstr(".")' <<<"$1"; }
short() { local s; s="$(jq -c . <<<"$1")"; [ "${#s}" -le 80 ] && printf '%s' "$s" || printf '%s…' "${s:0:79}"; }

# The workspace of an agent: its declared or live workspace, else OpenClaw's default for a non-default agent.
workspace_of() { # <id>
  local ws
  ws="$(jq -r --arg id "$1" '(.agents.entries[$id].workspace // empty)' "$ACTUAL" 2>/dev/null)"
  [ -n "$ws" ] || ws="$(jq -r --arg id "$1" '(.agents.entries[$id].workspace // empty)' "$DECLARED" 2>/dev/null)"
  [ -n "$ws" ] || ws="$STATE_DIR/workspace-$1"
  # shellcheck disable=SC2088  # a literal ~/ the config may hold
  case "$ws" in "~/"*) ws="$HOME/${ws#??}" ;; esac
  printf '%s\n' "$ws"
}

ROLE_IDS=()
if [ -d "$POLICY_DIR/roles" ]; then
  for f in "$POLICY_DIR"/roles/*.md; do
    [ -f "$f" ] || continue
    id="$(basename "$f" .md)"
    # a missing agent has no workspace to brief yet: --add-missing adds it, and the next run writes its brief
    jq -e --arg id "$id" '(.agents // {}) | has($id)' "$POLICY" >/dev/null 2>&1 || continue
    jq -e --arg id "$id" 'select(.t == "missing" and .id == $id)' <<<"$DIFFS" >/dev/null 2>&1 && continue
    ROLE_IDS+=("$id")
  done
fi

role_state() { # <id> : same | missing | differs
  local f="$POLICY_DIR/roles/$1.md" w
  w="$(workspace_of "$1")/AGENTS.md"
  if [ ! -f "$w" ]; then echo missing; elif cmp -s "$f" "$w"; then echo same; else echo differs; fi
}

rows=0
if [ "$MODE" = check ]; then
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$(jq -r .t <<<"$line")" in
      leaf)
        emit openclaw-policy "$(dotted "$(jq -c .p <<<"$line")")" \
          "dotfiles openclaw apply (have $(short "$(jq -c .have <<<"$line")"), want $(short "$(jq -c .want <<<"$line")"))" ;;
      missing) emit openclaw-agent "$(jq -r .id <<<"$line") missing" "dotfiles openclaw apply --add-missing" ;;
      extra) emit openclaw-agent "$(jq -r .id <<<"$line") extra" "declare it in $POLICY, or leave it: apply never deletes an agent" ;;
    esac
    rows=$((rows + 1))
  done <<<"$DIFFS"
  for id in "${ROLE_IDS[@]+"${ROLE_IDS[@]}"}"; do
    st="$(role_state "$id")"
    [ "$st" = same ] && continue
    emit openclaw-role "$id" "dotfiles openclaw apply --roles (the workspace brief $( [ "$st" = missing ] && echo 'is missing; plain apply writes it' || echo differs))"
    rows=$((rows + 1))
  done
  [ "$rows" -eq 0 ] && { say "the declared policy is in sync"; exit 0; }
  exit 1
fi

# ---- apply ---------------------------------------------------------------------------------------------------

PATCH="$TMPD/patch.json5"
echo '{}' > "$PATCH"
REPLACE=()
changes=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case "$(jq -r .t <<<"$line")" in
    leaf)
      jq --argjson l "$line" 'setpath($l.p; $l.want)' "$PATCH" > "$PATCH.new" && mv "$PATCH.new" "$PATCH"
      # an array is replaced whole, not merged element by element
      [ "$(jq -r '.want | type' <<<"$line")" != array ] || REPLACE+=(--replace-path "$(dotted "$(jq -c .p <<<"$line")")")
      changes=$((changes + 1)) ;;
    missing)
      if $ADD_MISSING; then
        id="$(jq -r .id <<<"$line")"
        jq --arg id "$id" --slurpfile pol "$POLICY" 'setpath(["agents", "entries", $id]; $pol[0].agents[$id])' "$PATCH" > "$PATCH.new" && mv "$PATCH.new" "$PATCH"
        changes=$((changes + 1))
      else
        say "agent $(jq -r .id <<<"$line") is declared but missing; add it with --add-missing"
      fi ;;
    extra) say "agent $(jq -r .id <<<"$line") is not declared; apply never deletes an agent" ;;
  esac
done <<<"$DIFFS"

if [ "$changes" -gt 0 ]; then
  say "patch: $(jq -c . "$PATCH")"
  dry="$(oc config patch --file "$PATCH" --dry-run --json "${REPLACE[@]+"${REPLACE[@]}"}" 2>"$TMPD/err")" && rc=0 || rc=$?
  if [ "$rc" -ne 0 ] || ! [ "$(jq -r '.ok' <<<"$dry" 2>/dev/null)" = true ]; then
    say "the dry run failed, so nothing was written (exit $rc):"
    { jq -r '.errors[]? | "  \(.kind): \(.message)"' <<<"$dry" 2>/dev/null; head -c 400 "$TMPD/err"; } >&2
    exit 1
  fi
  out="$(oc config patch --file "$PATCH" "${REPLACE[@]+"${REPLACE[@]}"}" 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -ne 0 ]; then
    say "openclaw config patch failed (exit $rc): $(head -c 400 <<<"$out")"
    exit 1
  fi
  say "applied $changes declared change(s)"
  if grep -qi 'restart the gateway' <<<"$out"; then
    say "OpenClaw says the gateway needs a restart to apply them; I never restart it"
  else
    say "OpenClaw did not ask for a restart; I never restart the gateway, so restart it yourself if a change needs one"
  fi
else
  say "no declared config differs"
fi

# Role briefs: written when the workspace has none; overwritten only with --roles.
for id in "${ROLE_IDS[@]+"${ROLE_IDS[@]}"}"; do
  st="$(role_state "$id")"
  w="$(workspace_of "$id")"
  case "$st" in
    same) ;;
    missing) mkdir -p "$w" && cp "$POLICY_DIR/roles/$id.md" "$w/AGENTS.md" && say "wrote $w/AGENTS.md" ;;
    differs)
      if $ROLES; then cp "$POLICY_DIR/roles/$id.md" "$w/AGENTS.md" && say "replaced $w/AGENTS.md"
      else say "$w/AGENTS.md differs from roles/$id.md; replace it with --roles"; fi ;;
  esac
done
exit 0
