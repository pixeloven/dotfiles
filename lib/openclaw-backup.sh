#!/usr/bin/env bash
# DEPRECATED: gone in core v2.0.0 (docs/workstation-apps.md#openclaw-is-deprecated); an extension carries it instead.
# OpenClaw's verified archive and isolated restore drill (docs/openclaw-backup.md). Generic: for any machine with the
# OpenClaw app, and it schedules nothing; a timer, cron job or backup pre-step calls it.
#
# Usage: openclaw-backup.sh backup
#        openclaw-backup.sh restore-drill [--from <archive>]
#        openclaw-backup.sh check            drift lines for bin/drift (read-only, offline, exits 0)
#   backup         `openclaw backup create --verify --output <private staging>` inside the app's box, then publish the
#                  one verified archive into <archives>, keep the newest 3, write the receipt and tell OpenClaw the
#                  outcome (`openclaw backup record`). The archive is OpenClaw's own: the live .sqlite, -wal and -shm
#                  files are never copied, only the snapshots OpenClaw takes through SQLite's online backup.
#   restore-drill  restore the newest archive (or --from) into a fresh scratch folder under its own OPENCLAW_STATE_DIR
#                  and OPENCLAW_CONFIG_PATH, never in place, inside bwrap with no network and none of your home; boot a
#                  throwaway gateway in another bwrap (scratch HOME, loopback only, a port other than 18789); pass on
#                  readyz, `config validate`, the declared agents and the session count; delete the scratch folder;
#                  write the drill receipt. No bwrap, or one that cannot sandbox here, fails the drill.
# Files, in ${XDG_STATE_HOME:-~/.local/state}/openclaw-backup (mode 700): archives/, backup-receipt.json,
# drill-receipt.json, scratch/ (empty between runs) and last-*.log (OpenClaw's own output, no secrets).
# Exit 0 on success, 1 on a failed backup or drill, 2 on a usage error.
# Test seams: OPENCLAW_BACKUP_STATE (the folder above), OPENCLAW_BACKUP_CLI, OPENCLAW_BACKUP_BWRAP,
# OPENCLAW_BACKUP_CONTAINER_MARKER, OPENCLAW_BACKUP_NOW (epoch seconds), OPENCLAW_BACKUP_TARGET (installTarget),
# OPENCLAW_POLICY_DIR, OPENCLAW_CHEZMOI_ARGS, OPENCLAW_DRILL_PORT, OPENCLAW_DRILL_READY_TIMEOUT and
# OPENCLAW_DRILL_RESTORE_TIMEOUT (seconds). OPENCLAW_STATE_DIR and OPENCLAW_CONFIG_PATH locate the live install.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
KEEP=3
BACKUP_MAX_AGE=$((36 * 3600))
DRILL_MAX_AGE=$((35 * 24 * 3600))
RECORD_TARGET=dotfiles-archive
ARCHIVE_GLOB='*-openclaw-backup.tar.gz' # OpenClaw's own archive names; nothing else in the folder is ever pruned

xdg_state() { case "${XDG_STATE_HOME:-}" in /*) printf '%s\n' "$XDG_STATE_HOME" ;; *) printf '%s\n' "$HOME/.local/state" ;; esac; }
STATE_RAW="${OPENCLAW_BACKUP_STATE:-$(xdg_state)/openclaw-backup}"
# Every path below is the resolved one (Bazzite's /home is a link), so a containment test and a bind mount agree.
STATE="$(realpath -m -- "$STATE_RAW")"
ARCHIVES="$STATE/archives"
SCRATCH_ROOT="$STATE/scratch"
BACKUP_RECEIPT="$STATE/backup-receipt.json"
DRILL_RECEIPT="$STATE/drill-receipt.json"
CLI="${OPENCLAW_BACKUP_CLI:-$HOME/.openclaw/bin/openclaw}"
LIVE_STATE="$(realpath -m -- "${OPENCLAW_STATE_DIR:-$HOME/.openclaw}")"
LIVE_CONFIG="${OPENCLAW_CONFIG_PATH:-$LIVE_STATE/openclaw.json}"
BWRAP="${OPENCLAW_BACKUP_BWRAP:-bwrap}"
MARKER="${OPENCLAW_BACKUP_CONTAINER_MARKER:-/run/.containerenv}"

die() { echo "openclaw-backup: $*" >&2; exit 1; }
usage() { echo "openclaw-backup: $*" >&2; exit 2; }
warn() { echo "openclaw-backup: $*" >&2; }
now() { printf '%s\n' "${OPENCLAW_BACKUP_NOW:-$(date +%s)}"; }
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# ---- the box ---------------------------------------------------------------------------------------------------

install_target() {
  local t="${OPENCLAW_BACKUP_TARGET:-}" config="${XDG_CONFIG_HOME:-$HOME/.config}/chezmoi/chezmoi.toml"
  if [ -z "$t" ] && [ -f "$config" ]; then
    t="$("$REPO/lib/toml-set.sh" --get "$config" data installTarget 2>/dev/null | sed -E 's/[[:space:]]*#.*$//; s/[[:space:]]+$//')"
    t="${t//\"/}"
  fi
  printf '%s\n' "$t"
}
in_box_or_host_app() { # true where the CLI may run: in the box, or on a machine whose app is not in a box
  [ -e "$MARKER" ] || [ "$(install_target)" != distrobox ]
}

# On Bazzite the CLI's runtime, tar, sqlite and bwrap are the box's, and the gateway runs there: from the host, run
# the same command inside the box.
enter_box() {
  in_box_or_host_app && return 0
  command -v distrobox >/dev/null 2>&1 || die "installTarget is distrobox but distrobox is not installed"
  exec distrobox enter -n "${CONTAINER_ID:-ubuntu-dev}" -- "$0" "$@"
}

# ---- OpenClaw ----------------------------------------------------------------------------------------------------

oc() { # the CLI with the owner-only temp folders the gateway's autostart entry uses, where the app made them
  local tmp="$LIVE_STATE/tmp"
  if [ -d "$tmp" ]; then env TMPDIR="$tmp" OPENCLAW_INTERNAL_WORKER_TMPDIR="$tmp/openclaw" "$CLI" "$@"; else "$CLI" "$@"; fi
}
# A version is read only when the answer holds exactly one distinct version string; two different ones (or none) are
# an unreadable version, never the first or the last of them.
norm_version() {
  local v
  v="$(grep -oE '[0-9]{4}\.[0-9]+\.[0-9]+([-.][0-9A-Za-z]+)*' | sort -u)"
  [ -n "$v" ] && [ "$(grep -c . <<<"$v")" -eq 1 ] && printf '%s\n' "$v"
}
oc_version() { # the CLI's own first line, bounded; a failed run or an answer without one clear version is unreadable
  local out
  out="$(timeout 15 "$CLI" --version 2>/dev/null)" || return 0
  out="${out:0:4096}"
  norm_version <<<"$out" >/dev/null || return 0
  head -n 1 <<<"$out" | sed -E 's/[[:space:]]+$//'
}
# The version drift compares: the CLI's own answer where it may run, else the package.json the launcher points at,
# read without starting anything (a host outside the box must not start the box to ask).
current_version() {
  local entry pj
  if in_box_or_host_app; then oc_version | norm_version; return 0; fi
  # Only a launcher's exec line names what it runs (a comment or an earlier mention does not), and the target must exist
  # and sit in a package named openclaw; anything else is unreadable, never a guess.
  # The entry is the exec line's operand right after its interpreter, so a path that only appears in a comment, an
  # argument or a second exec line is never taken; two different operands are unreadable.
  entry="$(sed -nE 's/^[[:space:]]*exec[[:space:]]+[^[:space:]]+[[:space:]]+"?([^[:space:]"#]*\/node_modules\/openclaw\/dist\/entry\.js)"?([[:space:]].*)?$/\1/p' "$CLI" 2>/dev/null | sort -u)"
  [ -n "$entry" ] && [ "$(grep -c . <<<"$entry")" -eq 1 ] && [ -f "$entry" ] || return 0
  pj="$(dirname "$(dirname "$entry")")/package.json"
  # one package document that is an object named openclaw with a string version
  [ -f "$pj" ] && jq -e -s 'length == 1 and (.[0] | type) == "object" and .[0].name == "openclaw" and (.[0].version | type) == "string"' "$pj" >/dev/null 2>&1 || return 0
  jq -r '.version' "$pj" | norm_version
}

# Sessions are rows of session_nodes in each agent's SQLite snapshot. Which files those are comes from the archive's own
# manifest (sqliteSnapshots with role agent, located through the asset that holds their source path), so an unrelated
# file named openclaw-agent.sqlite in a workspace is never counted. Archives and restored trees hold OpenClaw's
# snapshots, so reading them never touches a live database.
agent_snapshot_members() { # <manifest.json> : archive-relative paths of the agent database snapshots, one per line
  local out
  # One manifest document; a listed snapshot no asset covers is an error, never a smaller count.
  jq -e -s 'length == 1 and (.[0] | type) == "object"' "$1" >/dev/null 2>&1 || return 1
  out="$(jq -r '. as $m | ($m.sqliteSnapshots // [])[] | select(.role == "agent") | .sourcePath as $s
    | [$m.assets[]? | select(.sourcePath as $a | $s == $a or ($s | startswith($a + "/")))]
    | sort_by(.sourcePath | length) | last
    | if . == null then error("no asset covers " + $s) else (.archivePath + $s[(.sourcePath | length):]) end' "$1" 2>/dev/null)" || return 1
  [ -n "$out" ] || return 0
  awk '/^\// || /(^|\/)\.\.(\/|$)/ { bad = 1 } { print } END { exit bad }' <<<"$out"
}
sqlite_count() { # <db> <table>
  if command -v sqlite3 >/dev/null 2>&1; then
    sqlite3 -readonly "$1" "SELECT count(*) FROM $2" 2>/dev/null
  else
    python3 -I -c 'import sqlite3, sys
c = sqlite3.connect("file:" + sys.argv[1] + "?mode=ro", uri=True)
print(c.execute("SELECT count(*) FROM " + sys.argv[2]).fetchone()[0])' "$1" "$2" 2>/dev/null
  fi
}
count_sessions_from() { # <folder holding the archive's members> <manifest.json> : the sum over the manifest's agent snapshots
  local member n total=0 found=0
  while IFS= read -r member; do
    [ -f "$1/$member" ] && [ ! -L "$1/$member" ] || return 1
    # no linked folder on the way may lead out of the folder being counted
    case "$(realpath -e -- "$1/$member" 2>/dev/null)" in "$(realpath -e -- "$1")"/*) ;; *) return 1 ;; esac
    n="$(sqlite_count "$1/$member" session_nodes)" || return 1
    total=$((total + n)); found=$((found + 1))
  done < <(agent_snapshot_members "$2" || echo /bad)
  # An inventory that lists no agent snapshot is a valid empty archive; a manifest without one is unreadable.
  [ "$found" -gt 0 ] || jq -e '(.sqliteSnapshots | type) == "array"' "$2" >/dev/null 2>&1 || return 1
  printf '%s\n' "$total"
}
archive_manifest_member() { # <archive> : the root manifest's path in it (exactly <root>/manifest.json)
  local m
  m="$(tar -tzf "$1" 2>/dev/null | grep -E '^[^/]+/manifest\.json$')"
  [ "$(grep -c . <<<"$m")" -eq 1 ] && printf '%s\n' "$m"
}
count_sessions_in_dir() { # <archive> <empty work folder> : extracts only the manifest and the listed snapshots there
  local dir="$2" manifest members n="" list=()
  if manifest="$(archive_manifest_member "$1")" && tar --no-same-owner -xzf "$1" -C "$dir" -- "$manifest" 2>/dev/null &&
     members="$(agent_snapshot_members "$dir/$manifest")"; then
    if [ -z "$members" ]; then n="$(count_sessions_from "$dir" "$dir/$manifest")" || n=""
    else
      mapfile -t list <<<"$members"
      if tar --no-same-owner -xzf "$1" -C "$dir" -- "${list[@]}" 2>/dev/null; then n="$(count_sessions_from "$dir" "$dir/$manifest")" || n=""; fi
    fi
  fi
  [ -n "$n" ] && printf '%s\n' "$n"
}
count_sessions_in_archive() { # <archive> : the same count, in a scratch folder of its own (backup's own archive)
  local dir n
  dir="$(mk_scratch count)" || return 1
  n="$(count_sessions_in_dir "$1" "$dir")"
  rm_scratch "$dir" || return 1
  [ -n "$n" ] && printf '%s\n' "$n"
}

# ---- staging and scratch folders ----------------------------------------------------------------------------------

# Check before any write: the staging folder is not inside the live state, none of its folders is a link or someone
# else's, then create what is missing with mode 700.
mk_state() {
  local d
  [ ! -L "$STATE_RAW" ] || die "$STATE_RAW is a link"
  case "$STATE/" in "$LIVE_STATE"/*) die "$STATE is inside $LIVE_STATE; OpenClaw refuses archives inside its own state" ;; esac
  # Every existing path is checked before anything is created or changed.
  for d in "$BACKUP_RECEIPT" "$DRILL_RECEIPT" "$STATE/lock" "$STATE/last-backup.log" "$STATE/last-drill.log"; do
    [ ! -e "$d" ] && [ ! -L "$d" ] && continue
    # opening a link, a fifo, someone else's file or a hard link to another file could block or change that other file
    [ -f "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && [ "$(stat -c %h -- "$d")" = 1 ] || die "$d is not a plain file of yours with one link"
  done
  for d in "$STATE" "$ARCHIVES" "$SCRATCH_ROOT"; do
    [ ! -L "$d" ] || die "$d is a link"
    [ ! -e "$d" ] || { [ -d "$d" ] && [ -O "$d" ] || die "$d is not a folder of yours"; }
  done
  for d in "$STATE" "$ARCHIVES" "$SCRATCH_ROOT"; do
    [ -e "$d" ] || (umask 077; mkdir -p -- "$d") || die "could not create $d"
    chmod 700 -- "$d" || die "could not restrict $d"
  done
}
take_lock() { # one backup or drill at a time, before anything is selected or written
  command -v flock >/dev/null 2>&1 || die "flock not found; it keeps a backup and a drill from overlapping"
  exec 9> "$STATE/lock" || die "could not open $STATE/lock"
  flock -n 9 || die "another backup or drill is running"
}
mk_scratch() { # <kind: backup|drill|count> : a fresh owner-only folder under the scratch root, marked as ours
  local dir
  dir="$(mktemp -d "$SCRATCH_ROOT/$1-$(date -u +%Y%m%d-%H%M%S)-XXXXXX")" || return 1
  : > "$dir/.dotfiles-openclaw-scratch"
  printf '%s\n' "$dir"
}
# The only rm -rf of a scratch folder. It deletes a path only when the path is, as literal text, a folder this script
# made directly under the scratch root: no glob, variable or .. is expanded from the caller's string, and a link, a
# folder without our marker, another owner's folder, or a scratch root reached through a link is refused.
rm_scratch() { # <path>
  local p="$1" name
  case "$SCRATCH_ROOT" in /?*) ;; *) warn "scratch root is not an absolute path; nothing deleted"; return 1 ;; esac
  case "$p" in
    "$SCRATCH_ROOT"/*) name="${p#"$SCRATCH_ROOT"/}" ;;
    *) warn "refusing to delete $p: not under $SCRATCH_ROOT"; return 1 ;;
  esac
  case "$name" in
    drill-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-??????) ;;
    count-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-??????) ;;
    backup-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-??????) ;;
    *) warn "refusing to delete $p: not a scratch folder name"; return 1 ;;
  esac
  [ -e "$p" ] || [ -L "$p" ] || return 0 # already gone
  [ ! -L "$SCRATCH_ROOT" ] && [ "$(realpath -- "$SCRATCH_ROOT" 2>/dev/null)" = "$SCRATCH_ROOT" ] ||
    { warn "refusing to delete $p: $SCRATCH_ROOT is not a plain folder"; return 1; }
  [ -d "$p" ] && [ ! -L "$p" ] || { warn "refusing to delete $p: not a plain folder"; return 1; }
  [ -f "$p/.dotfiles-openclaw-scratch" ] && [ -O "$p" ] || { warn "refusing to delete $p: not marked as this script's"; return 1; }
  rm -rf --one-file-system -- "$p"
}

# ---- receipts ----------------------------------------------------------------------------------------------------

write_json() { # <file> <json text> : the text must parse, and replaces the file in one move
  local tmp
  jq -e . <<<"$2" >/dev/null 2>&1 || return 1
  tmp="$(mktemp "$1.XXXXXX")" || return 1
  if printf '%s\n' "$2" > "$tmp" && chmod 600 "$tmp" && mv -fT "$tmp" "$1"; then return 0; fi
  rm -f "$tmp"
  return 1
}
receipt_get() { # <file> <jq filter> : empty when the receipt is missing or unreadable
  [ -f "$1" ] || return 0
  jq -r "$2 // empty" "$1" 2>/dev/null || true
}
old_receipt() { jq -c . "$1" 2>/dev/null || echo '{}'; }

# ---- backup ------------------------------------------------------------------------------------------------------

archive_list() { # the staged archives, newest first
  find "$ARCHIVES" -maxdepth 1 -type f -name "$ARCHIVE_GLOB" -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-
}

cmd_backup() {
  local t version stage real archive="" bytes="" sessions="" verify=failed status=failed error="" f n=0 final=""
  [ "$#" -eq 0 ] || usage "backup takes no arguments"
  [ -x "$CLI" ] || die "$CLI not found; install the OpenClaw CLI first (docs/workstation-apps.md, OpenClaw)"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  mk_state
  take_lock

  t="$(now)"
  version="$(oc_version)"
  stage="$(mk_scratch backup)" || die "could not create a staging folder under $SCRATCH_ROOT"
  BACKUP_STAGE="$stage"
  trap 'rm_scratch "$BACKUP_STAGE"' EXIT
  # The archive is made in private staging and moved into archives/ only once it verified and was counted, so the
  # folder a backup job copies never holds a partial or unverified archive.
  if oc backup create --verify --output "$stage" --json > "$stage/create.json" 2> "$STATE/last-backup.log"; then
    # one complete reply: a single JSON object that says verified true and names the archive as a string
    archive="$(jq -er -s 'if length == 1 and (.[0] | type) == "object" and .[0].verified == true and (.[0].archivePath | type) == "string"
      then .[0].archivePath else error("incomplete reply") end' "$stage/create.json" 2>/dev/null)" || archive=""
    # the named file, resolved, is a regular archive directly inside this attempt's private staging folder
    if [ -n "$archive" ] && [ -f "$archive" ] && [ ! -L "$archive" ]; then
      real="$(realpath -e -- "$archive" 2>/dev/null)"
      [ "$(dirname -- "$real")" = "$(realpath -e -- "$stage")" ] && case "$real" in *-openclaw-backup.tar.gz) verify=ok archive="$real" ;; esac
    fi
    [ "$verify" = ok ] || error="openclaw backup create did not report one verified archive in the staging folder"
  else
    error="openclaw backup create --verify exited $?"
  fi
  if [ "$verify" = ok ]; then
    bytes="$(stat -c %s -- "$archive")"
    if sessions="$(count_sessions_in_archive "$archive")"; then status=ok; else error="could not read the session count from $(basename "$archive")"; fi
  fi
  if [ "$status" = ok ]; then
    final="$ARCHIVES/$(basename "$archive")"
    if [ -e "$final" ] || ! mv -n -- "$archive" "$final"; then status=failed; error="could not publish $(basename "$archive") into $ARCHIVES"; fi
  fi

  if ! write_backup_receipt "$t" "$version" "${final:+$(basename "$final")}" "$bytes" "$verify" "$sessions" "$status" "$error"; then
    warn "could not write $BACKUP_RECEIPT"
    [ "$status" != ok ] || { status=failed; error="could not write the receipt"; }
  fi
  if [ "$status" = ok ]; then
    while IFS= read -r f; do
      n=$((n + 1))
      [ "$n" -le "$KEEP" ] || { [ ! -L "$f" ] && rm -f -- "$f"; }
    done < <(archive_list)
    oc backup record --status ok --target "$RECORD_TARGET" --bytes "$bytes" >> "$STATE/last-backup.log" 2>&1 || warn "openclaw backup record failed; the receipt is written"
    echo "openclaw-backup: $(basename "$final") verified, $bytes bytes, $sessions sessions"
    return 0
  fi
  oc backup record --status failed --target "$RECORD_TARGET" --error "$error" >> "$STATE/last-backup.log" 2>&1 || warn "openclaw backup record failed"
  warn "backup failed: $error (see $STATE/last-backup.log)"
  return 1
}

write_backup_receipt() { # <epoch> <version> <archive> <bytes> <verify> <sessions> <status> <error>
  local entry old json
  entry="$(jq -n --argjson epoch "$1" --arg time "$(iso "$1")" --arg version "$2" --arg archive "$3" --arg bytes "$4" \
    --arg verify "$5" --arg sessions "$6" --arg status "$7" --arg error "$8" '{
      epoch: $epoch, time: $time, version: $version, archive: $archive, verify: $verify, status: $status,
      bytes: (if $bytes == "" then null else ($bytes | tonumber) end),
      sessions: (if $sessions == "" then null else ($sessions | tonumber) end),
      error: (if $error == "" then null else $error end)}')" || return 1
  old="$(old_receipt "$BACKUP_RECEIPT")"
  json="$(jq -n --argjson last "$entry" --argjson old "$old" '
    {schema: 1, last: $last, lastOk: (if $last.status == "ok" then $last else ($old.lastOk // null) end)}')" || return 1
  write_json "$BACKUP_RECEIPT" "$json"
}

# ---- restore drill -----------------------------------------------------------------------------------------------

DRILL_CHECKS='[]'
CHILD=""
SCRATCH_NOW=""
drill_check() { # <name> <pass|fail|skip> <detail>
  DRILL_CHECKS="$(jq -c --arg n "$1" --arg r "$2" --arg d "$3" '. + [{name: $n, result: $r, detail: $d}]' <<<"$DRILL_CHECKS")"
  echo "openclaw-backup: drill $1: $2${3:+ ($3)}"
}

# The declared policy is the one dotfiles openclaw check reads (lib/openclaw.sh): <policyDir>/policy.json, whose agents
# object is keyed by agent id. policyDir is the settings key openclaw.policyDir, which the settings partial always fills
# in (default <XDG config>/dotfiles/openclaw) and must be one complete document holding an absolute string. Sets
# POLICY_DIR. A settings read that fails or does not give such a folder is an error, never a fallback to a default
# folder, which could skip a declared policy.
policy_dir() {
  local d="${OPENCLAW_POLICY_DIR:-}" cz doc
  if [ -z "$d" ]; then
    command -v chezmoi >/dev/null 2>&1 || return 1
    # shellcheck disable=SC2206
    cz=(chezmoi ${OPENCLAW_CHEZMOI_ARGS:-})
    doc="$("${cz[@]}" execute-template '{{ includeTemplate "dotfiles-settings" . }}' 2>/dev/null)" || return 1
    [ "$(jq -s length <<<"$doc" 2>/dev/null)" = 1 ] || return 1
    d="$(jq -er '.openclaw.policyDir | strings' <<<"$doc" 2>/dev/null)" || return 1
  fi
  case "$d" in /*) ;; *) return 1 ;; esac
  POLICY_DIR="$d"
}
# Sets POLICY_STATUS (none, ok, nodeclared, invalid), POLICY_NOTE and POLICY_AGENTS (the sorted ids as one compact JSON array, so an id is never split or merged by its characters).
read_policy() {
  local dir f doc
  POLICY_STATUS=none POLICY_NOTE="" POLICY_AGENTS=""
  policy_dir || { POLICY_STATUS=invalid POLICY_NOTE="the openclaw.policyDir setting could not be read"; return 0; }
  dir="$POLICY_DIR"
  [ -d "$dir" ] || return 0
  f="$dir/policy.json"
  [ -f "$f" ] || { POLICY_STATUS=invalid POLICY_NOTE="$f is missing"; return 0; }
  doc="$(cat -- "$f" 2>/dev/null)" || { POLICY_STATUS=invalid POLICY_NOTE="$f is unreadable"; return 0; }
  # exactly one JSON document: an empty, whitespace-only or multi-document file is not a policy
  jq -e -s 'length == 1' <<<"$doc" >/dev/null 2>&1 || { POLICY_STATUS=invalid POLICY_NOTE="$f must hold exactly one JSON document"; return 0; }
  POLICY_NOTE="$(jq -r '
    if type != "object" then "policy.json is not a JSON object"
    elif ((keys_unsorted - ["schemaVersion", "config", "agents"]) | length) > 0 then "policy.json has a key other than schemaVersion, config and agents"
    elif .schemaVersion != 1 then "schemaVersion must be 1"
    elif has("config") and (.config | type) != "object" then "config must be an object"
    elif has("config") and (.config | has("agents")) and ((.config.agents | type) != "object" or (.config.agents | has("entries")) or (.config.agents | has("list")))
      then "declare agents in the agents table, not config.agents.entries or config.agents.list"
    elif has("agents") | not then empty
    elif (.agents | type) != "object" then "agents must be an object keyed by agent id"
    elif [.agents | to_entries[] | select((.key | test("^[a-z0-9][a-z0-9_-]*$") | not) or (.value | type) != "object")] | length > 0
      then "an agent id must be lower-case letters, digits, _ and -, and its entry an object"
    else empty end' <<<"$doc" 2>&1 | head -n 1)"
  if [ -n "$POLICY_NOTE" ]; then POLICY_STATUS=invalid; return 0; fi
  # An absent agents key declares no roster; an explicit (even empty) object declares one the drill must match.
  if jq -e 'has("agents")' <<<"$doc" >/dev/null 2>&1; then
    POLICY_AGENTS="$(jq -c '.agents | keys' <<<"$doc")"
    POLICY_STATUS=ok
  else
    POLICY_STATUS=nodeclared
  fi
}

# A wait is a positive whole number of seconds of at most 7 digits: a zero (in any spelling) would disable the bound of
# timeout(1), anything with a non-digit is not a number, and a longer one could overflow the shell's arithmetic.
check_seconds() { # <name> <value>
  case "$2" in ''|*[!0-9]*|0*) usage "$1 must be a positive whole number of seconds" ;; esac
  [ "${#2}" -le 7 ] || usage "$1 must be at most 9999999 seconds"
}
check_port() { # <port> : a number other than the live gateway's; this runs in the caller's shell so usage exits the script
  case "$1" in ''|*[!0-9]*|0*) usage "OPENCLAW_DRILL_PORT must be a port number from 1 to 65535" ;; esac
  [ "${#1}" -le 5 ] && [ "$1" -le 65535 ] || usage "OPENCLAW_DRILL_PORT must be a port number from 1 to 65535"
  [ "$1" -ne 18789 ] || usage "the drill never uses the live gateway's port 18789"
}

# The sandbox: no network (--unshare-all), none of your home, no /run (so no user bus or other sockets), nothing but a
# read-only allowlist of the system and the CLI's own runtime, and the scratch folder read-write. Both phases of the
# drill use it, so a restore cannot reach a database server or a live credential either.
sandbox_base() { # <cli root> ; fills BW
  BW=("$BWRAP" --unshare-all --die-with-parent --new-session --clearenv
    --dev /dev --proc /proc --tmpfs /tmp)
  local p
  for p in /usr /bin /sbin /lib /lib64 /etc/passwd /etc/group /etc/nsswitch.conf /etc/ld.so.cache /etc/ld.so.conf /etc/ld.so.conf.d \
      /etc/ssl /etc/pki /etc/localtime /etc/alternatives; do BW+=(--ro-bind-try "$p" "$p"); done
  BW+=(--ro-bind-try "$1/bin" "$1/bin" --ro-bind-try "$1/tools" "$1/tools")
}
SANDBOX_PATH=/usr/local/bin:/usr/bin:/bin

# Runs a command in the background so an interrupt can stop it; bounded by timeout, with a kill after a grace period.
run_bounded() { # <seconds> <log> <cmd>...
  timeout --kill-after=15 "$1" "${@:3}" > "$2" 2>&1 &
  CHILD=$!
  wait "$CHILD"
  local rc=$?
  CHILD=""
  return "$rc"
}
# Proof only (OPENCLAW_DRILL_KEEP_PROBES=1): the gateway's log goes with the scratch folder, so the isolation probe lines a
# disposable proof puts in front of the vendor's launcher are copied, and only those, into the drill log, which is kept.
# A line is kept only when it is one of the fixed probe names with one of the fixed results, from at most the first
# 64 KiB of the log and at most 20 lines; nothing else of the gateway's output, and nothing of the restored data, leaves
# the scratch folder. The drill's own checks never read them.
keep_probe_lines() { # <gateway log>
  [ "${OPENCLAW_DRILL_KEEP_PROBES:-}" = 1 ] || return 0
  # The sandbox owns this file and has exited: open it only as a regular file (a link or a pipe could block the read or
  # point out of the scratch folder) that resolves inside the scratch folder, and never wait on it for more than 5 s.
  local real root
  [ -f "$1" ] && [ ! -L "$1" ] || return 0
  real="$(realpath -e -- "$1" 2>/dev/null)" && root="$(realpath -e -- "$SCRATCH_NOW" 2>/dev/null)" || return 0
  case "$real" in "$root"/*) ;; *) return 0 ;; esac
  timeout 5 head -c 65536 "$real" 2>/dev/null |
    grep -E '^probe gateway-run (read-system|write-state|own-loopback|canary|outer-listener|restored-sessions) (allowed|denied|listed|DENIED|VISIBLE|REACHABLE|MISMATCH)$' |
    head -n 20 >> "$STATE/last-drill.log" || true
}
drill_abort() { # INT, TERM or HUP during the drill: stop the sandbox, delete the scratch folder, leave the old receipts
  [ -z "$CHILD" ] || { kill -TERM "$CHILD" 2>/dev/null; wait "$CHILD" 2>/dev/null; }
  if [ -z "$SCRATCH_NOW" ]; then warn "drill interrupted; no scratch folder was left"
  elif rm_scratch "$SCRATCH_NOW"; then warn "drill interrupted; scratch folder deleted"
  else warn "drill interrupted; the scratch folder $SCRATCH_NOW could NOT be deleted"; fi
  exit 130
}

# What runs inside the gateway sandbox: start the gateway on loopback, wait for /readyz, validate the config, list the
# agents, stop. Every wait is bounded.
write_inner() { # <file> <port> <ready seconds>
  cat > "$1" <<INNER
#!/usr/bin/env bash
set -u
out="\$1"
ready() { timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$2 && printf "GET /readyz HTTP/1.0\\r\\nHost: 127.0.0.1\\r\\n\\r\\n" >&3 && IFS= read -r line <&3 && case "\$line" in *" 200"*) exit 0 ;; *) exit 1 ;; esac' 2>/dev/null; }
stop() { kill "\$gw" 2>/dev/null; for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "\$gw" 2>/dev/null || return 0; sleep 1; done; kill -9 "\$gw" 2>/dev/null; }
"\$OPENCLAW_DRILL_CLI" gateway run --port $2 --bind loopback > "\$out/gateway.log" 2>&1 &
gw=\$!
trap stop EXIT
state=fail
for _ in \$(seq 1 $3); do
  if ready; then state=pass; break; fi
  kill -0 "\$gw" 2>/dev/null || break
  sleep 1
done
echo "readyz \$state" > "\$out/result"
if timeout 60 "\$OPENCLAW_DRILL_CLI" config validate > "\$out/validate.log" 2>&1; then echo "validate pass" >> "\$out/result"; else echo "validate fail" >> "\$out/result"; fi
timeout 60 "\$OPENCLAW_DRILL_CLI" agents list --json > "\$out/agents.json" 2> "\$out/agents.err" || echo "agents fail" >> "\$out/result"
echo done >> "\$out/result"
INNER
}

cmd_restore_drill() {
  local from="" archive="" scratch="" version t port timeout cli_root
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --from) [ "$#" -ge 2 ] || usage "--from needs an archive"; from="$2"; shift 2 ;;
      *) usage "unknown argument: $1" ;;
    esac
  done
  [ -x "$CLI" ] || die "$CLI not found; install the OpenClaw CLI first (docs/workstation-apps.md, OpenClaw)"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  command -v "$BWRAP" >/dev/null 2>&1 || die "bwrap not found; the drill's restore and gateway run in a bubblewrap sandbox"
  port="${OPENCLAW_DRILL_PORT:-28789}"
  check_port "$port"
  timeout="${OPENCLAW_DRILL_READY_TIMEOUT:-120}"
  check_seconds OPENCLAW_DRILL_READY_TIMEOUT "$timeout"
  check_seconds OPENCLAW_DRILL_RESTORE_TIMEOUT "${OPENCLAW_DRILL_RESTORE_TIMEOUT:-1800}"
  mk_state
  take_lock
  if [ -n "$from" ]; then
    [ -f "$from" ] && [ ! -L "$from" ] || die "$from is not an archive file"
    archive="$(realpath -- "$from")"
  else
    archive="$(archive_list | head -n 1)"
    [ -n "$archive" ] || die "no staged archive in $ARCHIVES; run dotfiles openclaw backup first"
  fi
  cli_root="$(dirname "$(dirname "$CLI")")"
  # Fail closed: a sandbox that cannot start here means no restore and no gateway.
  sandbox_base "$cli_root"
  "${BW[@]}" --setenv PATH "$SANDBOX_PATH" true >/dev/null 2>&1 || die "bwrap cannot start a sandbox here (are user namespaces disabled?); the drill needs one"

  t="$(now)"
  version="$(oc_version)"
  scratch="$(mk_scratch drill)" || die "could not create a scratch folder under $SCRATCH_ROOT"
  SCRATCH_NOW="$scratch"
  trap drill_abort INT TERM HUP
  DRILL_SESSIONS=""
  drill_body "$scratch" "$archive" "$port" "$timeout" "$cli_root"
  # The scratch folder goes whatever the checks said; a deletion that is refused fails the drill.
  if rm_scratch "$scratch"; then drill_check cleanup pass "scratch folder deleted"; else drill_check cleanup fail "could not delete $scratch"; fi
  SCRATCH_NOW=""
  trap - INT TERM HUP
  if jq -e 'all(.[]; .result != "fail")' <<<"$DRILL_CHECKS" >/dev/null; then DRILL_STATUS=pass; else DRILL_STATUS=fail; fi
  finish_drill "$t" "$version" "$archive" "$DRILL_SESSIONS" "$port" "$DRILL_STATUS" || DRILL_STATUS=fail
  [ "$DRILL_STATUS" = pass ]
}

# The archive-relative path of a source path: the longest asset that covers it, plus the rest. Assets' archivePath
# already begins with the archive root. Fails when no asset covers it or the result could leave the archive.
map_source() { # <manifest.json> <absolute source path>
  jq -er --arg s "$2" '[.assets[]? | select(.sourcePath as $a | $s == $a or ($s | startswith($a + "/")))]
    | sort_by(.sourcePath | length) | last | select(. != null) | (.archivePath + $s[(.sourcePath | length):])' "$1" 2>/dev/null
}
# Where the sandbox may place a restored folder at its original path, so an absolute path in the restored config
# resolves to archived data and never to a live one. The system mounts of the sandbox are not overlaid.
bindable_dest() {
  case "$1" in
    /usr|/usr/*|/bin|/bin/*|/sbin|/sbin/*|/lib|/lib/*|/lib64|/lib64/*|/etc|/etc/*|/dev|/dev/*|/proc|/proc/*|/tmp|/tmp/*|/sys|/sys/*|/run|/run/*) return 1 ;;
    /?*) return 0 ;;
    *) return 1 ;;
  esac
}

# Where something the archive names ends up in the restored tree, as a path that must stay inside it.
restored_path() { # <target> <archive-relative path> : prints the resolved path, fails when it escapes or is absent
  local p
  case "$2" in ''|/*|*..*) return 1 ;; esac
  p="$(realpath -e -- "$1/$2" 2>/dev/null)" || return 1
  case "$p" in "$1"/*) printf '%s\n' "$p" ;; *) return 1 ;; esac
}

# The counter's own tools (jq, and sqlite3 when present) can live outside the sandbox's system allowlist, as on a
# machine whose tools come from Homebrew. Only those files, and the shared libraries and interpreter they load, are
# bound read-only; no package prefix is exposed. A file is bound at the path it really is and a link is recreated in the
# sandbox pointing at it, so a library's own layout is kept. Each must be a regular file that only its owner can write,
# and a library the loader cannot resolve, or a listing that fails, is an error, never a smaller set. Fills DEPS and
# COUNTER_PATH, which holds no empty entry (an empty PATH entry means the current directory).
counter_deps() {
  local t p real l out dirs=""
  DEPS=() COUNTER_PATH="$SANDBOX_PATH"
  for t in jq sqlite3; do
    p="$(command -v "$t" 2>/dev/null)" || { [ "$t" = sqlite3 ] && continue; return 1; }
    real="$(realpath -e -- "$p")" || return 1
    # A tool named by a system path is already in the sandbox, so only its folder may need adding to the path; one reached
    # through another folder or name keeps that name here, as a link to its real file, so the command resolves in the
    # sandbox. A system name cannot be re-bound inside the read-only system folders.
    case "$p:$real" in
      /usr/*:/usr/*|/bin/*:/usr/*|/bin/*:/bin/*|/sbin/*:/usr/*)
        case ":$SANDBOX_PATH:$dirs:" in *":$(dirname "$p"):"*) ;; *) dirs="$dirs${dirs:+:}$(dirname "$p")" ;; esac
        continue ;;
      /usr/*:*|/bin/*:*|/sbin/*:*|/lib/*:*|/lib64/*:*) return 1 ;;
    esac
    dep_bind "$p" || return 1
    out="$(ldd "$real" 2>&1)" || case "$out" in *"not a dynamic executable"*) out="" ;; *) return 1 ;; esac
    case "$out" in *"not found"*) return 1 ;; esac
    while IFS= read -r l; do
      case "$l" in /usr/*|/lib/*|/lib64/*|/bin/*|/sbin/*) continue ;; esac
      dep_bind "$l" || return 1
    done < <(sed -nE 's/^[[:space:]]*(\/[^ ]+) =>.*$/\1/p; s/^.*=> (\/[^ ]+) \(.*$/\1/p' <<<"$out" | sort -u)
    case ":$dirs:" in *":$(dirname "$p"):"*) ;; *) dirs="$dirs${dirs:+:}$(dirname "$p")" ;; esac
  done
  COUNTER_PATH="${dirs:+$dirs:}$SANDBOX_PATH"
}
dep_bind() { # <path> : makes the sandbox hold the file the path resolves to, at that path
  local real
  real="$(realpath -e -- "$1")" && [ -f "$real" ] && [ -z "$(find "$real" -maxdepth 0 -perm /022)" ] || return 1
  case "$real" in /usr/*|/lib/*|/lib64/*|/bin/*|/sbin/*) ;; *) DEPS+=(--ro-bind "$real" "$real") ;; esac
  [ "$real" = "$1" ] || DEPS+=(--symlink "$real" "$1")
}

# <scratch> <cli root> <_count-archive|_count-restored> <args>: this script's own counter run in the drill's sandbox
# (no network, none of the home), the answer read from a file in the scratch tree. Returns 2 when the counter's own tools
# could not be made available, which is not a statement about the sessions.
sandboxed_count() {
  local scratch="$1" cli_root="$2" mode="$3" a="$4" b="$5" self res
  self="$(realpath -- "${BASH_SOURCE[0]}")"
  res="$scratch/count-result"
  rm -f -- "$res"
  [ "$mode" != _count-archive ] || mkdir -m 700 "$b" || return 1
  sandbox_base "$cli_root"
  counter_deps || return 2
  BW+=(--ro-bind "$self" "$self" --bind "$scratch" "$scratch" "${DEPS[@]}")
  [ "$mode" != _count-archive ] || BW+=(--ro-bind "$a" "$a")
  run_bounded "${OPENCLAW_DRILL_RESTORE_TIMEOUT:-1800}" "$scratch/count.log" "${BW[@]}" \
    --setenv PATH "$COUNTER_PATH" --setenv HOME "$scratch/home" --setenv TMPDIR "$scratch/tmp" \
    --setenv OPENCLAW_BACKUP_STATE "$scratch/count-state" bash "$self" "$mode" "$a" "$b" "$res" || return 1
  [ -f "$res" ] || return 1
  COUNT_OUT="$(cat -- "$res")"
}

drill_body() { # <scratch> <archive> <port> <timeout> <cli root> : the restore and the checks; each outcome is a drill_check
  local scratch="$1" archive="$2" port="$3" timeout="$4" cli_root="$5" rc=0 own_state own_config target manifest
  local snap_src counted seen_by_gateway link_walk part parts i MNT_SRC MNT_DIR state_in config_in state_src config_src root_src root_dir roots rt other what state_dir config expect expect_src ids inner out
  own_state="$scratch/own-state"
  own_config="$own_state/openclaw.json"
  target="$scratch/restored"
  out="$scratch/out"
  chmod 700 "$scratch"
  mkdir -m 700 "$scratch/home" "$scratch/tmp" "$out" "$own_state"

  # 1. restore inside the sandbox, under its own state and config paths, into a folder that does not exist yet.
  sandbox_base "$cli_root"
  BW+=(--ro-bind "$archive" "$archive" --bind "$scratch" "$scratch")
  if run_bounded "${OPENCLAW_DRILL_RESTORE_TIMEOUT:-1800}" "$STATE/last-drill.log" "${BW[@]}" \
      --setenv PATH "$SANDBOX_PATH" --setenv HOME "$scratch/home" --setenv TMPDIR "$scratch/tmp" \
      --setenv OPENCLAW_INTERNAL_WORKER_TMPDIR "$scratch/tmp/openclaw" \
      --setenv OPENCLAW_STATE_DIR "$own_state" --setenv OPENCLAW_CONFIG_PATH "$own_config" \
      "$CLI" backup restore "$archive" --target "$target"; then
    drill_check restore pass "$(basename "$archive")"
  else
    drill_check restore fail "openclaw backup restore failed or timed out (see $STATE/last-drill.log)"
    return 0
  fi

  # Where the restored state, the active config and each agent root sit comes from the archive's own manifest
  # (paths.*), mapped through the asset that covers each source path, so a config inside the state asset is found
  # without a separate config asset. Nothing falls back to a guessed location.
  manifest="$(find "$target" -maxdepth 2 -name manifest.json -type f)"
  if [ "$(grep -c . <<<"$manifest")" -ne 1 ]; then drill_check restore fail "expected one manifest.json in the restored archive"; return 0; fi
  jq -e -s 'length == 1 and (.[0] | type) == "object"' "$manifest" >/dev/null 2>&1 || { drill_check restore fail "the restored manifest is not one JSON document"; return 0; }
  target="$(realpath -- "$target")"
  state_src="$(jq -r '.paths.stateDir // ([.assets[]? | select(.kind == "state") | .sourcePath][0]) // empty' "$manifest" 2>/dev/null)"
  config_src="$(jq -r '.paths.configSourcePath // .paths.configPath // ([.assets[]? | select(.kind == "config") | .sourcePath][0]) // empty' "$manifest" 2>/dev/null)"
  [ -n "$state_src" ] && [ -n "$config_src" ] || { drill_check restore fail "the manifest names no state folder or active config"; return 0; }
  state_dir="$(restored_path "$target" "$(map_source "$manifest" "$state_src")")" && [ -d "$state_dir" ] ||
    { drill_check restore fail "the state folder $state_src is not inside the restored archive"; return 0; }
  config="$(restored_path "$target" "$(map_source "$manifest" "$config_src")")" && [ -f "$config" ] ||
    { drill_check restore fail "the active config $config_src is not inside the restored archive"; return 0; }
  # The restored state is mounted at its original path and the gateway is pointed there, so the state folder and the
  # config's absolute agent roots are one path: the vendor refuses a database it reaches by two paths ("already belongs
  # to another worker backend"), which a state folder at the restored path plus agent roots at their original paths is.
  # The destination is held to the same rules as an agent root: one normalized absolute path, bindable, and neither
  # inside nor around the scratch or staging folder; it may not sit inside the runtime, but it may contain it (the
  # documented install keeps the runtime under the state), in which case the runtime is mounted again after it.
  for rt in "$scratch" "$STATE"; do
    case "$rt/" in "$state_src"/*) drill_check restore fail "the state folder $state_src contains the scratch or staging folder"; return 0 ;; esac
    case "$state_src/" in "$rt"/*) drill_check restore fail "the state folder $state_src lies inside the scratch or staging folder"; return 0 ;; esac
  done
  for rt in "$cli_root/bin" "$cli_root/tools"; do
    case "$state_src/" in "$rt"/*) drill_check restore fail "the state folder $state_src lies inside the CLI runtime"; return 0 ;; esac
  done
  if ! [[ "$state_src" =~ ^/[^[:cntrl:]]+$ ]] || [[ "$state_src" =~ (^|/)\.\.?(/|$)|//|/$ ]] || ! bindable_dest "$state_src"; then
    drill_check restore fail "the state folder $state_src cannot be mapped into the sandbox"; return 0
  fi
  state_in="$state_src"; BIND=(--bind "$state_dir" "$state_src"); MNT_SRC=("$state_src"); MNT_DIR=("$state_dir")
  config_in="$config"
  case "$config" in "$state_dir"/*) config_in="$state_src${config#"$state_dir"}" ;; esac
  # The inventory is read once: an absent key is no roots, anything present must be one array of objects, each an agent
  # id and an absolute source path with no dot segments, each path once. The paths checked are the paths mounted below;
  # a failed read is never a smaller set of mounts.
  roots="$(jq -r 'if has("paths") | not then [] elif (.paths | type) != "object" then error("paths")
      elif (.paths | has("agentRoots")) then .paths.agentRoots else [] end
    | if type == "array" and all(.[]; type == "object" and (.agentId | type) == "string" and (.agentId | length) > 0
        and (.sourcePath | type) == "string" and (.sourcePath | test("^/[^[:cntrl:]]+$")) and (.sourcePath | test("(^|/)\\.\\.?(/|$)|//|/$") | not))
        and (map(.sourcePath) | length) == (map(.sourcePath) | unique | length) then .[].sourcePath else error("roots") end' "$manifest" 2>/dev/null)" ||
    { drill_check restore fail "the manifest's agent roots are unreadable"; return 0; }
  # One normalized list, checked once: no root inside or equal to another (an alias would bind one folder twice), and
  # none overlapping the scratch mount, the staging folder or the runtime, whichever is the outer one.
  while IFS= read -r root_src; do
    [ -n "$root_src" ] || continue
    for rt in "$scratch" "$STATE" "$cli_root/bin" "$cli_root/tools"; do
      case "$rt" in "$cli_root"/*) what="the CLI runtime" ;; *) what="the scratch or staging folder" ;; esac
      case "$root_src/" in "$rt"/*) drill_check restore fail "the agent root $root_src lies inside $what"; return 0 ;; esac
      case "$rt/" in "$root_src"/*) drill_check restore fail "the agent root $root_src contains $what"; return 0 ;; esac
    done
    while IFS= read -r other; do
      [ -n "$other" ] && [ "$other" != "$root_src" ] || continue
      case "$other/" in "$root_src"/*) drill_check restore fail "the agent roots $root_src and $other overlap"; return 0 ;; esac
    done <<<"$roots"
  done <<<"$roots"
  while IFS= read -r root_src; do
    [ -n "$root_src" ] || continue
    # never over the CLI's own runtime (bin and tools), which the sandbox mounts read-only from its original place
    for rt in "$cli_root/bin" "$cli_root/tools"; do
      case "$root_src/" in "$rt"/*) drill_check restore fail "the agent root $root_src lies inside the CLI runtime"; return 0 ;; esac
      case "$rt/" in "$root_src"/*) drill_check restore fail "the agent root $root_src contains the CLI runtime"; return 0 ;; esac
    done
    root_dir="$(restored_path "$target" "$(map_source "$manifest" "$root_src")")" && [ -d "$root_dir" ] ||
      { drill_check restore fail "the agent root $root_src is not inside the restored archive"; return 0; }
    MNT_SRC+=("$root_src"); MNT_DIR+=("$root_dir")
    if [[ "$root_src/" == "$state_src"/* ]]; then
      # Already visible through the state mount: it must be the same restored folder the counters read.
      [ "$root_dir" = "$(realpath -e -- "$state_dir${root_src#"$state_src"}" 2>/dev/null)" ] ||
        { drill_check restore fail "the agent root $root_src maps to a different restored folder than the state folder holds"; return 0; }
    elif [[ "$state_src/" == "$root_src"/* ]]; then drill_check restore fail "the agent root $root_src contains the state folder"; return 0
    elif bindable_dest "$root_src"; then BIND+=(--bind "$root_dir" "$root_src"); else drill_check restore fail "the agent root $root_src cannot be mapped into the sandbox"; return 0; fi
  done <<<"$roots"

  # Each agent database the counters read must be the very file the gateway will open at that path: its source path is
  # looked up in the mounts above and the counted file must resolve to the same place, so a link inside the restored tree
  # or a more specific asset cannot make the count and the gateway read different files.
  while IFS= read -r snap_src; do
    [ -n "$snap_src" ] || continue
    counted="$(restored_path "$target" "$(map_source "$manifest" "$snap_src")")" || { drill_check restore fail "the agent database $snap_src is not inside the restored archive"; return 0; }
    seen_by_gateway=""
    for i in "${!MNT_SRC[@]}"; do
      [[ "$snap_src" == "${MNT_SRC[$i]}"/* ]] || continue
      seen_by_gateway="$(realpath -e -- "${MNT_DIR[$i]}${snap_src#"${MNT_SRC[$i]}"}" 2>/dev/null)" || seen_by_gateway=""
      # A link between the mount and the file resolves against the mounted tree in the gateway and the extraction tree
      # here, which can differ, so a path through one is refused rather than judged.
      link_walk="${MNT_DIR[$i]}"
      IFS=/ read -r -a parts <<<"${snap_src#"${MNT_SRC[$i]}"/}"
      for part in "${parts[@]}"; do
        link_walk="$link_walk/$part"
        [ ! -L "$link_walk" ] || { seen_by_gateway=""; break; }
      done
      break
    done
    [ -n "$seen_by_gateway" ] && [ "$counted" = "$seen_by_gateway" ] ||
      { drill_check restore fail "the agent database $snap_src is not the file the gateway would read at that path"; return 0; }
  done < <(jq -r '(.sqliteSnapshots // [])[] | select(.role == "agent") | .sourcePath' "$manifest" 2>/dev/null)

  # 2. the session count, read before the gateway can touch the restored databases. The expectation is always counted
  # from the archive that was restored: a receipt names an archive by name and size only, which is not its identity.
  # Both reads run in the same sandbox as the restore, bounded and inside the scratch tree, so a stalled or hostile
  # archive cannot hold the lock or outlive the cleanup.
  expect_src=archive
  # Called in this shell, never in a command substitution, so the interrupt handler can see and stop the counter's child.
  expect=""
  sandboxed_count "$scratch" "$cli_root" _count-archive "$archive" "$scratch/count-work"; rc=$?
  [ "$rc" -ne 0 ] || expect="$COUNT_OUT"
  if [ "$rc" -eq 2 ]; then drill_check sessions fail "the session counter's tools (jq, sqlite3) could not be made available in the sandbox"; return 0; fi
  sandboxed_count "$scratch" "$cli_root" _count-restored "$target" "$manifest"; rc=$?
  if [ "$rc" -eq 2 ]; then drill_check sessions fail "the session counter's tools (jq, sqlite3) could not be made available in the sandbox"; return 0; fi
  if [ "$rc" -eq 0 ]; then
    DRILL_SESSIONS="$COUNT_OUT"
    if [ -n "$expect" ] && [ "$DRILL_SESSIONS" = "$expect" ]; then drill_check sessions pass "$DRILL_SESSIONS, as the $expect_src says"
    else drill_check sessions fail "restored $DRILL_SESSIONS, the $expect_src says ${expect:-nothing readable}"; fi
  else
    DRILL_SESSIONS=""; drill_check sessions fail "no readable agent database among the manifest's snapshots"
  fi

  # 3. the throwaway gateway: scratch HOME, no network but loopback, nothing of the real home but the CLI itself.
  rc=0
  inner="$scratch/inner.sh"
  write_inner "$inner" "$port" "$timeout"
  sandbox_base "$cli_root"
  # The runtime is mounted again after the restored state, which can cover the folder it lives in.
  BW+=(--bind "$scratch" "$scratch" "${BIND[@]}" --ro-bind-try "$cli_root/bin" "$cli_root/bin" --ro-bind-try "$cli_root/tools" "$cli_root/tools")
  # The four switches are in the host environment bwrap starts with, and again inside, since --clearenv drops the rest.
  run_bounded $((timeout + 240)) "$scratch/bwrap.log" env OPENCLAW_CONFIG_READONLY=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1 OPENCLAW_NO_AUTO_UPDATE=1 \
    "${BW[@]}" \
      --setenv PATH "$SANDBOX_PATH" --setenv HOME "$scratch/home" --setenv TMPDIR "$scratch/tmp" \
      --setenv OPENCLAW_INTERNAL_WORKER_TMPDIR "$scratch/tmp/openclaw" \
      --setenv OPENCLAW_STATE_DIR "$state_in" --setenv OPENCLAW_CONFIG_PATH "$config_in" \
      --setenv OPENCLAW_CONFIG_READONLY 1 --setenv OPENCLAW_SKIP_CHANNELS 1 --setenv OPENCLAW_SKIP_CRON 1 --setenv OPENCLAW_NO_AUTO_UPDATE 1 \
      --setenv OPENCLAW_DRILL_CLI "$CLI" \
      bash "$inner" "$out" || rc=$?
  keep_probe_lines "$out/gateway.log"
  if [ "$rc" -ne 0 ] || ! grep -qx "done" "$out/result" 2>/dev/null; then
    drill_check readyz fail "the sandbox did not finish cleanly (exit $rc: $(head -c 300 "$scratch/bwrap.log" | tr '\n' ' '))"
    return 0
  fi
  if grep -qx 'readyz pass' "$out/result"; then drill_check readyz pass "port $port"; else drill_check readyz fail "no 200 from /readyz on port $port"; fi
  if grep -qx 'validate pass' "$out/result"; then drill_check config-validate pass ""
  else drill_check config-validate fail "$(head -c 300 "$out/validate.log" 2>/dev/null | tr '\n' ' ')"; fi
  read_policy
  case "$POLICY_STATUS" in
    none) drill_check agents skip "no declared policy" ;;
    nodeclared) drill_check agents skip "the policy declares no agents" ;;
    invalid) drill_check agents fail "the declared policy is unreadable: $POLICY_NOTE" ;;
    ok)
      if grep -qx 'agents fail' "$out/result"; then drill_check agents fail "openclaw agents list failed in the sandbox"; return 0; fi
      # exactly one typed roster: one document that is a list, or an object holding the list as .agents, of objects with
      # a non-empty string id; an empty list is a roster only when it is that shape
      if ids="$(jq -c -s 'if length != 1 then error("documents") else .[0] | (if type == "array" then . elif type == "object" and (.agents | type) == "array" then .agents else error("shape") end)
          | map(if type == "object" and (.id | type) == "string" and (.id | length) > 0 then .id else error("id") end) | sort end' "$out/agents.json" 2>/dev/null)"; then
        if [ "$ids" = "$POLICY_AGENTS" ]; then drill_check agents pass "$(jq -r 'if length == 0 then "none, as declared" else join(" ") end' <<<"$ids")"
        else drill_check agents fail "restored: $(jq -r 'join(" ")' <<<"$ids"); declared: $(jq -r 'join(" ")' <<<"$POLICY_AGENTS")"; fi
      else drill_check agents fail "the restored agent list is unreadable"; fi ;;
  esac
  return 0
}

finish_drill() { # <epoch> <version> <archive> <sessions> <port> <status>
  local entry old json
  entry="$(jq -n --argjson epoch "$1" --arg time "$(iso "$1")" --arg version "$2" --arg archive "$(basename "$3")" --arg sessions "$4" \
    --argjson port "$5" --arg status "$6" --argjson checks "$DRILL_CHECKS" '{
      epoch: $epoch, time: $time, version: $version, archive: $archive, status: $status, port: $port, checks: $checks,
      sessions: (if $sessions == "" then null else ($sessions | tonumber) end)}')" || { warn "could not build the drill receipt"; return 1; }
  old="$(old_receipt "$DRILL_RECEIPT")"
  json="$(jq -n --argjson last "$entry" --argjson old "$old" '
    {schema: 1, last: $last, lastPass: (if $last.status == "pass" then $last else ($old.lastPass // null) end)}')" || { warn "could not build the drill receipt"; return 1; }
  write_json "$DRILL_RECEIPT" "$json" || { warn "could not write $DRILL_RECEIPT"; return 1; }
  echo "openclaw-backup: restore drill $6"
}

# ---- drift -------------------------------------------------------------------------------------------------------

cmd_check() {
  local nowt age last_status ok_epoch pass_epoch version drill_version
  [ -x "$CLI" ] && [ -f "$LIVE_CONFIG" ] || return 0 # no OpenClaw set up here: nothing to back up
  command -v jq >/dev/null 2>&1 || return 0
  nowt="$(now)"
  ok_epoch="$(receipt_get "$BACKUP_RECEIPT" '.lastOk.epoch')"
  last_status="$(receipt_get "$BACKUP_RECEIPT" '.last.status')"
  if [ "$last_status" = failed ]; then
    printf 'openclaw-backup\t%s\t%s\n' "last archive failed: $(receipt_get "$BACKUP_RECEIPT" '.last.error')" "dotfiles openclaw backup (the log is $STATE/last-backup.log)"
  elif [ -z "$ok_epoch" ]; then
    printf 'openclaw-backup\t%s\t%s\n' "no verified archive yet" "dotfiles openclaw backup, then run it on a schedule (docs/openclaw-backup.md)"
  else
    age=$((nowt - ok_epoch))
    [ "$age" -le "$BACKUP_MAX_AGE" ] ||
      printf 'openclaw-backup\t%s\t%s\n' "last verified archive is $((age / 3600)) hours old" "dotfiles openclaw backup, and check that its schedule runs (docs/openclaw-backup.md)"
  fi
  pass_epoch="$(receipt_get "$DRILL_RECEIPT" '.lastPass.epoch')"
  if [ -z "$pass_epoch" ]; then
    printf 'openclaw-restore-drill\t%s\t%s\n' "no passing restore drill yet" "dotfiles openclaw restore-drill"
    return 0
  fi
  age=$((nowt - pass_epoch))
  [ "$age" -le "$DRILL_MAX_AGE" ] ||
    printf 'openclaw-restore-drill\t%s\t%s\n' "last passing drill is $((age / 86400)) days old" "dotfiles openclaw restore-drill"
  version="$(current_version)"
  drill_version="$(receipt_get "$DRILL_RECEIPT" '.lastPass.version' | norm_version)"
  if [ -z "$version" ] || [ -z "$drill_version" ]; then
    # An unreadable version is never taken for an unchanged one.
    printf 'openclaw-restore-drill\t%s\t%s\n' "the OpenClaw version could not be read, so a change since the last drill can't be ruled out" "run dotfiles openclaw restore-drill (in the box on Bazzite)"
  elif [ "$version" != "$drill_version" ]; then
    printf 'openclaw-restore-drill\t%s\t%s\n' "no passing drill since OpenClaw changed from $drill_version to $version" "dotfiles openclaw restore-drill"
  fi
  return 0
}

main() {
  local sub="${1:-}"
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    backup) enter_box backup "$@"; cmd_backup "$@" ;;
    restore-drill) enter_box restore-drill "$@"; cmd_restore_drill "$@" ;;
    check) cmd_check ;;
    # the drill's own counters, run inside its sandbox (sandboxed_count); not for operators
    _count-archive) count_sessions_in_dir "$1" "$2" > "$3" ;;
    _count-restored) count_sessions_from "$1" "$2" > "$3" ;;
    *) usage "usage: openclaw-backup.sh backup | restore-drill [--from <archive>] | check" ;;
  esac
}
if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
