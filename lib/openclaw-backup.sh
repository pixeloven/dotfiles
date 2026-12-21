#!/usr/bin/env bash
# OpenClaw's verified archive and isolated restore drill (docs/openclaw-backup.md). Generic: for any machine with the
# OpenClaw app, and it schedules nothing; a timer, cron job or backup pre-step calls it.
#
# Usage: openclaw-backup.sh backup
#        openclaw-backup.sh restore-drill [--from <archive>]
#        openclaw-backup.sh check            drift lines for bin/drift (read-only, offline, exits 0)
#   backup         `openclaw backup create --verify --output <archives>` inside the app's box, keep the newest 3
#                  archives, write the receipt and tell OpenClaw the outcome (`openclaw backup record`). The archive
#                  is OpenClaw's own: the live .sqlite, -wal and -shm files are never copied, only snapshots OpenClaw
#                  takes through SQLite's online backup.
#   restore-drill  restore the newest archive (or --from) into a fresh scratch folder under its own OPENCLAW_STATE_DIR
#                  and OPENCLAW_CONFIG_PATH, never in place; boot a throwaway gateway in bwrap (scratch HOME,
#                  loopback-only network namespace, another port than 18789); pass on readyz, `config validate`, the
#                  declared agents and the receipt's session count; delete the scratch folder; write the drill receipt.
# Files, in ${XDG_STATE_HOME:-~/.local/state}/openclaw-backup (mode 700): archives/, backup-receipt.json,
# drill-receipt.json, scratch/ (empty between runs) and last-*.log (OpenClaw's own output, no secrets).
# Exit 0 on success, 1 on a failed backup or drill, 2 on a usage error.
# Test seams: OPENCLAW_BACKUP_STATE (the folder above), OPENCLAW_BACKUP_CLI, OPENCLAW_BACKUP_BWRAP,
# OPENCLAW_BACKUP_CONTAINER_MARKER, OPENCLAW_BACKUP_NOW (epoch seconds), OPENCLAW_BACKUP_TARGET (installTarget),
# OPENCLAW_POLICY_FILE, OPENCLAW_DRILL_PORT, OPENCLAW_DRILL_READY_TIMEOUT (seconds).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
KEEP=3
BACKUP_MAX_AGE=$((36 * 3600))
DRILL_MAX_AGE=$((35 * 24 * 3600))
RECORD_TARGET=dotfiles-archive

xdg_state() { case "${XDG_STATE_HOME:-}" in /*) printf '%s\n' "$XDG_STATE_HOME" ;; *) printf '%s\n' "$HOME/.local/state" ;; esac; }
STATE="${OPENCLAW_BACKUP_STATE:-$(xdg_state)/openclaw-backup}"
ARCHIVES="$STATE/archives"
SCRATCH_ROOT="$STATE/scratch"
BACKUP_RECEIPT="$STATE/backup-receipt.json"
DRILL_RECEIPT="$STATE/drill-receipt.json"
CLI="${OPENCLAW_BACKUP_CLI:-$HOME/.openclaw/bin/openclaw}"
LIVE_STATE="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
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

# On Bazzite the CLI's runtime, tar, sqlite and bwrap are the box's, and the gateway runs there: from the host, run
# the same command inside the box.
enter_box() {
  [ ! -e "$MARKER" ] || return 0
  [ "$(install_target)" = distrobox ] || return 0
  command -v distrobox >/dev/null 2>&1 || die "installTarget is distrobox but distrobox is not installed"
  exec distrobox enter -n "${CONTAINER_ID:-ubuntu-dev}" -- "$0" "$@"
}

# ---- OpenClaw ----------------------------------------------------------------------------------------------------

oc() { # the CLI with the owner-only temp folders the gateway's autostart entry uses, where the app made them
  local tmp="$LIVE_STATE/tmp"
  if [ -d "$tmp" ]; then env TMPDIR="$tmp" OPENCLAW_INTERNAL_WORKER_TMPDIR="$tmp/openclaw" "$CLI" "$@"; else "$CLI" "$@"; fi
}
oc_version() { oc --version 2>/dev/null | head -n 1 | sed -E 's/[[:space:]]+$//'; }

# Sessions are rows of session_nodes in each agent's SQLite database (OpenClaw's database-schemas docs). Archives and
# restored trees hold OpenClaw's own snapshots of them, so reading them never touches a live database.
count_sessions_in_tree() { # <folder> : the number of session rows in every openclaw-agent.sqlite below it
  local db n total=0 found=0
  while IFS= read -r -d '' db; do
    n="$(sqlite_count "$db" session_nodes)" || return 1
    total=$((total + n)); found=$((found + 1))
  done < <(find "$1" -type f -name openclaw-agent.sqlite -print0)
  [ "$found" -gt 0 ] || return 1
  printf '%s\n' "$total"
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
count_sessions_in_archive() { # <archive>
  local dir n
  dir="$(mk_scratch count)" || return 1
  if tar -xzf "$1" -C "$dir" --wildcards '*openclaw-agent.sqlite' 2>/dev/null; then n="$(count_sessions_in_tree "$dir")" || n=""; else n=""; fi
  rm_scratch "$dir"
  [ -n "$n" ] && printf '%s\n' "$n"
}

# ---- scratch folders ---------------------------------------------------------------------------------------------

mk_state() {
  [ ! -L "$STATE" ] || die "$STATE is a link"
  mkdir -p "$STATE" "$ARCHIVES" "$SCRATCH_ROOT" || die "could not create $STATE"
  chmod 700 "$STATE" "$ARCHIVES" "$SCRATCH_ROOT" || die "could not restrict $STATE"
  [ ! -L "$ARCHIVES" ] || die "$ARCHIVES is a link"
  case "$ARCHIVES/" in "$LIVE_STATE"/*) die "$ARCHIVES is inside $LIVE_STATE; OpenClaw refuses archives inside its own state" ;; esac
}
mk_scratch() { # <kind: drill|count> : a fresh owner-only folder under the scratch root, marked as ours
  local dir
  dir="$(mktemp -d "$SCRATCH_ROOT/$1-$(date -u +%Y%m%d-%H%M%S)-XXXXXX")" || return 1
  : > "$dir/.dotfiles-openclaw-scratch"
  printf '%s\n' "$dir"
}
# The only rm -rf of a scratch folder. It deletes a path only when the path is, as literal text, a folder this script
# made directly under the scratch root: no glob, variable or .. is expanded from the caller's string, and a link, a
# folder without our marker or another owner's folder is refused.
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
    *) warn "refusing to delete $p: not a scratch folder name"; return 1 ;;
  esac
  [ -d "$p" ] && [ ! -L "$p" ] || { warn "refusing to delete $p: not a plain folder"; return 1; }
  [ -f "$p/.dotfiles-openclaw-scratch" ] && [ -O "$p" ] || { warn "refusing to delete $p: not marked as this script's"; return 1; }
  rm -rf --one-file-system -- "$p"
}

# ---- receipts ----------------------------------------------------------------------------------------------------

write_json() { # <file> : stdin to the file, replaced in one move
  local tmp
  tmp="$(mktemp "$1.XXXXXX")" || return 1
  if cat > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$1"; then return 0; fi
  rm -f "$tmp"
  return 1
}
receipt_get() { # <file> <jq filter> : empty when the receipt is missing or unreadable
  [ -f "$1" ] || return 0
  jq -r "$2 // empty" "$1" 2>/dev/null || true
}

# ---- backup ------------------------------------------------------------------------------------------------------

archive_list() { # the staged archives, newest first
  find "$ARCHIVES" -maxdepth 1 -type f -name '*.tar.gz' -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-
}

cmd_backup() {
  local before after new="" rc=0 t version bytes="" sessions="" verify=failed status=failed error="" f n=0
  [ "$#" -eq 0 ] || usage "backup takes no arguments"
  [ -x "$CLI" ] || die "$CLI not found; install the OpenClaw CLI first (docs/workstation-apps.md, OpenClaw)"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  mk_state
  exec 9> "$STATE/lock"
  if command -v flock >/dev/null 2>&1; then flock -n 9 || die "another backup or drill is running"; fi

  t="$(now)"
  version="$(oc_version)"
  before="$(archive_list | sort)"
  if oc backup create --verify --output "$ARCHIVES" > "$STATE/last-backup.log" 2>&1; then verify=ok; else rc=$?; error="openclaw backup create --verify exited $rc"; fi
  after="$(archive_list | sort)"
  new="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after"))"
  if [ "$verify" = ok ]; then
    if [ "$(grep -c . <<<"$new")" -ne 1 ]; then verify=failed; error="expected one new archive in $ARCHIVES, found $(grep -c . <<<"$new")"; fi
  fi
  if [ "$verify" != ok ]; then
    # A failed run leaves no new archive behind and never trims the good ones.
    while IFS= read -r f; do [ -z "$f" ] || { [ ! -L "$f" ] && rm -f -- "$f"; }; done <<<"$new"
    new=""
  else
    bytes="$(stat -c %s -- "$new")"
    if sessions="$(count_sessions_in_archive "$new")"; then status=ok; else
      error="could not read the session count from $(basename "$new")"
    fi
  fi

  write_backup_receipt "$t" "$version" "${new:+$(basename "$new")}" "$bytes" "$verify" "$sessions" "$status" "$error" || warn "could not write $BACKUP_RECEIPT"
  if [ "$status" = ok ]; then
    while IFS= read -r f; do
      n=$((n + 1))
      [ "$n" -le "$KEEP" ] || { [ ! -L "$f" ] && rm -f -- "$f"; }
    done < <(archive_list)
    oc backup record --status ok --target "$RECORD_TARGET" --bytes "$bytes" >> "$STATE/last-backup.log" 2>&1 || warn "openclaw backup record failed; the receipt is written"
    echo "openclaw-backup: $(basename "$new") verified, $bytes bytes, $sessions sessions"
    return 0
  fi
  oc backup record --status failed --target "$RECORD_TARGET" --error "$error" >> "$STATE/last-backup.log" 2>&1 || warn "openclaw backup record failed; the receipt is written"
  warn "backup failed: $error (see $STATE/last-backup.log)"
  return 1
}

write_backup_receipt() { # <epoch> <version> <archive> <bytes> <verify> <sessions> <status> <error>
  local entry
  entry="$(jq -n --argjson epoch "$1" --arg time "$(iso "$1")" --arg version "$2" --arg archive "$3" --arg bytes "$4" \
    --arg verify "$5" --arg sessions "$6" --arg status "$7" --arg error "$8" '{
      epoch: $epoch, time: $time, version: $version, archive: $archive, verify: $verify, status: $status,
      bytes: (if $bytes == "" then null else ($bytes | tonumber) end),
      sessions: (if $sessions == "" then null else ($sessions | tonumber) end),
      error: (if $error == "" then null else $error end)}')" || return 1
  jq -n --argjson last "$entry" --slurpfile old <(cat "$BACKUP_RECEIPT" 2>/dev/null || echo '{}') '
    {schema: 1, last: $last,
     lastOk: (if $last.status == "ok" then $last else ($old[0].lastOk // null) end)}' | write_json "$BACKUP_RECEIPT"
}

# ---- restore drill -----------------------------------------------------------------------------------------------

DRILL_CHECKS='[]'
drill_check() { # <name> <pass|fail|skip> <detail>
  DRILL_CHECKS="$(jq -c --arg n "$1" --arg r "$2" --arg d "$3" '. + [{name: $n, result: $r, detail: $d}]' <<<"$DRILL_CHECKS")"
  echo "openclaw-backup: drill $1: $2${3:+ ($3)}"
}

policy_agents() { # the agent ids a declared policy lists, one per line; nothing without a policy
  local f="${OPENCLAW_POLICY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/openclaw-policy.json}"
  [ -f "$f" ] || return 0
  jq -r '(.agents // [])[] | if type == "object" then .id else . end' "$f" 2>/dev/null
}
policy_exists() { [ -f "${OPENCLAW_POLICY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/openclaw-policy.json}" ]; }

check_port() { # <port> : a number other than the live gateway's; this runs in the caller's shell so usage exits the script
  case "$1" in ''|*[!0-9]*) usage "OPENCLAW_DRILL_PORT must be a port number" ;; esac
  [ "$1" -ne 18789 ] || usage "the drill never uses the live gateway's port 18789"
}

# What runs inside bwrap: start the gateway on loopback, wait for /readyz, validate the config, list the agents, stop.
write_inner() { # <file> <port> <timeout>
  cat > "$1" <<INNER
#!/usr/bin/env bash
set -u
out="\$1"
ready() { # a subshell, so a refused connection ends only the probe
  (
    exec 3<>/dev/tcp/127.0.0.1/$2 || exit 1
    printf 'GET /readyz HTTP/1.0\\r\\nHost: 127.0.0.1\\r\\n\\r\\n' >&3
    IFS= read -r line <&3
    case "\$line" in *" 200"*) exit 0 ;; *) exit 1 ;; esac
  ) 2>/dev/null
}
"\$OPENCLAW_DRILL_CLI" gateway run --port $2 --bind loopback > "\$out/gateway.log" 2>&1 &
gw=\$!
trap 'kill "\$gw" 2>/dev/null; wait "\$gw" 2>/dev/null' EXIT
state=fail
for _ in \$(seq 1 $3); do
  if ready; then state=pass; break; fi
  kill -0 "\$gw" 2>/dev/null || break
  sleep 1
done
echo "readyz \$state" > "\$out/result"
if "\$OPENCLAW_DRILL_CLI" config validate > "\$out/validate.log" 2>&1; then echo "validate pass" >> "\$out/result"; else echo "validate fail" >> "\$out/result"; fi
"\$OPENCLAW_DRILL_CLI" agents list --json > "\$out/agents.json" 2> "\$out/agents.err" || echo "agents fail" >> "\$out/result"
INNER
}

cmd_restore_drill() {
  local from="" archive="" scratch="" version t port timeout
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --from) [ "$#" -ge 2 ] || usage "--from needs an archive"; from="$2"; shift 2 ;;
      *) usage "unknown argument: $1" ;;
    esac
  done
  [ -x "$CLI" ] || die "$CLI not found; install the OpenClaw CLI first (docs/workstation-apps.md, OpenClaw)"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  command -v "$BWRAP" >/dev/null 2>&1 || die "bwrap not found; the drill's throwaway gateway needs bubblewrap"
  port="${OPENCLAW_DRILL_PORT:-28789}"
  check_port "$port"
  timeout="${OPENCLAW_DRILL_READY_TIMEOUT:-120}"
  case "$timeout" in ''|*[!0-9]*) usage "OPENCLAW_DRILL_READY_TIMEOUT must be a number of seconds" ;; esac
  mk_state
  if [ -n "$from" ]; then
    [ -f "$from" ] && [ ! -L "$from" ] || die "$from is not an archive file"
    archive="$(cd "$(dirname "$from")" && pwd)/$(basename "$from")"
  else
    archive="$(archive_list | head -n 1)"
    [ -n "$archive" ] || die "no staged archive in $ARCHIVES; run dotfiles openclaw backup first"
  fi
  exec 9> "$STATE/lock"
  if command -v flock >/dev/null 2>&1; then flock -n 9 || die "another backup or drill is running"; fi

  t="$(now)"
  version="$(oc_version)"
  scratch="$(mk_scratch drill)" || die "could not create a scratch folder under $SCRATCH_ROOT"
  trap 'rm_scratch "$scratch"' INT TERM HUP
  DRILL_SESSIONS=""
  drill_body "$scratch" "$archive" "$port" "$timeout"
  # The scratch folder goes whatever the checks said; a deletion that is refused fails the drill.
  trap - INT TERM HUP
  if rm_scratch "$scratch"; then drill_check cleanup pass "scratch folder deleted"; else drill_check cleanup fail "could not delete $scratch"; fi
  if jq -e 'all(.[]; .result != "fail")' <<<"$DRILL_CHECKS" >/dev/null; then DRILL_STATUS=pass; else DRILL_STATUS=fail; fi
  finish_drill "$t" "$version" "$archive" "$DRILL_SESSIONS" "$port" "$DRILL_STATUS"
  [ "$DRILL_STATUS" = pass ]
}

drill_body() { # <scratch> <archive> <port> <timeout> : the restore and the checks; each outcome is a drill_check
  local scratch="$1" archive="$2" port="$3" timeout="$4" rc=0 own_state own_config target root state_dir config
  local expect expect_src expect_archive out inner cli_root ids want
  own_state="$scratch/own-state"
  own_config="$own_state/openclaw.json"
  target="$scratch/restored"
  out="$scratch/out"
  chmod 700 "$scratch"
  mkdir -m 700 "$scratch/home" "$scratch/tmp" "$out" "$own_state"

  # 1. restore, under its own state and config paths, into a folder that does not exist yet.
  if env -i PATH="$PATH" HOME="$scratch/home" TMPDIR="$scratch/tmp" OPENCLAW_STATE_DIR="$own_state" OPENCLAW_CONFIG_PATH="$own_config" \
      "$CLI" backup restore "$archive" --target "$target" > "$STATE/last-drill.log" 2>&1; then
    drill_check restore pass "$(basename "$archive")"
  else
    drill_check restore fail "openclaw backup restore failed (see $STATE/last-drill.log)"
    return 0
  fi

  # Where the restored state and config sit comes from the archive's own manifest.
  root="$(find "$target" -maxdepth 2 -name manifest.json -type f | head -n 1)"
  root="${root%/manifest.json}"
  if [ -n "$root" ]; then
    state_dir="$(jq -r '[.assets[]? | select(.kind == "state") | .archivePath][0] // empty' "$root/manifest.json" 2>/dev/null)"
    config="$(jq -r '[.assets[]? | select(.kind == "config") | .archivePath][0] // empty' "$root/manifest.json" 2>/dev/null)"
  fi
  state_dir="${root:+$root/}${state_dir:-}"
  [ -n "${root:-}" ] && [ -n "${state_dir#"$root"/}" ] && [ -d "$state_dir" ] || { drill_check restore fail "no state folder in the restored archive's manifest"; return 0; }
  if [ -n "${config:-}" ] && [ -f "$root/$config" ]; then config="$root/$config"; else config="$state_dir/openclaw.json"; fi

  # 2. the session count, read before the gateway can touch the restored databases.
  expect_src=receipt
  expect_archive="$(receipt_get "$BACKUP_RECEIPT" '.lastOk.archive')"
  expect=""
  [ "$expect_archive" != "$(basename "$archive")" ] || expect="$(receipt_get "$BACKUP_RECEIPT" '.lastOk.sessions')"
  if [ -z "$expect" ]; then expect_src=archive; expect="$(count_sessions_in_archive "$archive")" || expect=""; fi
  if DRILL_SESSIONS="$(count_sessions_in_tree "$root")"; then
    if [ -n "$expect" ] && [ "$DRILL_SESSIONS" = "$expect" ]; then drill_check sessions pass "$DRILL_SESSIONS, as the $expect_src says"
    else drill_check sessions fail "restored $DRILL_SESSIONS, the $expect_src says ${expect:-nothing readable}"; fi
  else
    DRILL_SESSIONS=""; drill_check sessions fail "no readable agent database in the restored tree"
  fi

  # 3. the throwaway gateway: scratch HOME, no network but loopback, nothing of the real home but the CLI itself.
  inner="$scratch/inner.sh"
  write_inner "$inner" "$port" "$timeout"
  cli_root="$(dirname "$(dirname "$CLI")")"
  # The four switches are in the host environment bwrap starts with, and again inside, since --clearenv drops the rest.
  env OPENCLAW_CONFIG_READONLY=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1 OPENCLAW_NO_AUTO_UPDATE=1 \
    "$BWRAP" --unshare-all --die-with-parent --new-session --clearenv \
      --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs "$HOME" \
      --ro-bind-try "$cli_root/bin" "$cli_root/bin" --ro-bind-try "$cli_root/tools" "$cli_root/tools" \
      --bind "$scratch" "$scratch" \
      --setenv PATH "$PATH" --setenv HOME "$scratch/home" --setenv TMPDIR "$scratch/tmp" \
      --setenv OPENCLAW_INTERNAL_WORKER_TMPDIR "$scratch/tmp/openclaw" \
      --setenv OPENCLAW_STATE_DIR "$state_dir" --setenv OPENCLAW_CONFIG_PATH "$config" \
      --setenv OPENCLAW_CONFIG_READONLY 1 --setenv OPENCLAW_SKIP_CHANNELS 1 --setenv OPENCLAW_SKIP_CRON 1 --setenv OPENCLAW_NO_AUTO_UPDATE 1 \
      --setenv OPENCLAW_DRILL_CLI "$CLI" \
      bash "$inner" "$out" > "$scratch/bwrap.log" 2>&1 || rc=$?
  if [ ! -f "$out/result" ]; then
    drill_check readyz fail "the sandbox did not run (bwrap exit $rc: $(head -c 300 "$scratch/bwrap.log" | tr '\n' ' '))"
    return 0
  fi
  if grep -qx 'readyz pass' "$out/result"; then drill_check readyz pass "port $port"; else drill_check readyz fail "no 200 from /readyz on port $port"; fi
  if grep -qx 'validate pass' "$out/result"; then drill_check config-validate pass ""
  else drill_check config-validate fail "$(head -c 300 "$out/validate.log" 2>/dev/null | tr '\n' ' ')"; fi
  if policy_exists; then
    ids="$(jq -r '(if type == "array" then . else (.agents // []) end)[] | .id' "$out/agents.json" 2>/dev/null | sort)"
    want="$(policy_agents | sort)"
    if [ -s "$out/agents.json" ] && [ "$ids" = "$want" ]; then drill_check agents pass "$(tr '\n' ' ' <<<"$ids" | sed 's/ $//')"
    else drill_check agents fail "restored: $(tr '\n' ' ' <<<"$ids"); declared: $(tr '\n' ' ' <<<"$want")"; fi
  else
    drill_check agents skip "no declared policy"
  fi
  return 0
}

finish_drill() { # <epoch> <version> <archive> <sessions> <port> [status]
  local status="${6:-fail}" entry
  entry="$(jq -n --argjson epoch "$1" --arg time "$(iso "$1")" --arg version "$2" --arg archive "$(basename "$3")" --arg sessions "$4" \
    --argjson port "$5" --arg status "$status" --argjson checks "$DRILL_CHECKS" '{
      epoch: $epoch, time: $time, version: $version, archive: $archive, status: $status, port: $port, checks: $checks,
      sessions: (if $sessions == "" then null else ($sessions | tonumber) end)}')" || return 1
  jq -n --argjson last "$entry" --slurpfile old <(cat "$DRILL_RECEIPT" 2>/dev/null || echo '{}') '
    {schema: 1, last: $last, lastPass: (if $last.status == "pass" then $last else ($old[0].lastPass // null) end)}' | write_json "$DRILL_RECEIPT" ||
    warn "could not write $DRILL_RECEIPT"
  echo "openclaw-backup: restore drill $status"
}

# ---- drift -------------------------------------------------------------------------------------------------------

cmd_check() {
  local nowt age last_status ok_epoch pass_epoch version drill_version
  [ -x "$CLI" ] && [ -f "$LIVE_STATE/openclaw.json" ] || return 0 # no OpenClaw set up here: nothing to back up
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
  version="$(oc_version)"
  drill_version="$(receipt_get "$DRILL_RECEIPT" '.lastPass.version')"
  if [ -n "$version" ] && [ -n "$drill_version" ] && [ "$version" != "$drill_version" ]; then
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
    *) usage "usage: openclaw-backup.sh backup | restore-drill [--from <archive>] | check" ;;
  esac
}
if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
