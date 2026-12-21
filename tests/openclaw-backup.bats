#!/usr/bin/env bats
# dotfiles openclaw backup | restore-drill and their two drift rows (lib/openclaw-backup.sh, docs/openclaw-backup.md).
# A stand-in openclaw CLI and a stand-in bwrap run in a throwaway HOME, so nothing real is archived, restored or
# booted. The stand-in `backup create` writes a real tarball shaped like OpenClaw's archive (a root folder with
# manifest.json and payload/, an agent database inside); the stand-in gateway answers /readyz on loopback.
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"
HOUR=3600
DAY=86400

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  unset XDG_CONFIG_HOME XDG_STATE_HOME OPENCLAW_STATE_DIR OPENCLAW_CONFIG_PATH OPENCLAW_POLICY_FILE OPENCLAW_DRILL_PORT \
    OPENCLAW_BACKUP_NOW OPENCLAW_CONFIG_READONLY OPENCLAW_SKIP_CHANNELS OPENCLAW_SKIP_CRON OPENCLAW_NO_AUTO_UPDATE \
    CONTAINER_ID
  mkdir -p "$HOME/.openclaw/bin" "$TMP/stub"
  export OPENCLAW_BACKUP_CLI="$HOME/.openclaw/bin/openclaw"
  export OPENCLAW_BACKUP_BWRAP="$TMP/stub/bwrap"
  export OPENCLAW_BACKUP_CONTAINER_MARKER="$TMP/not-a-container"
  export OPENCLAW_BACKUP_TARGET=host
  export OPENCLAW_DRILL_READY_TIMEOUT=6
  STUB_LOG="$TMP/calls.log"
  : > "$STUB_LOG"
  STATE="$HOME/.local/state/openclaw-backup"
  echo '{}' > "$HOME/.openclaw/openclaw.json"

  # A live-looking agent database next to the config: the scripts must leave it alone.
  mkdir -p "$HOME/.openclaw/agents/main"
  printf 'live database bytes' > "$HOME/.openclaw/agents/main/openclaw-agent.sqlite"
  printf 'live wal bytes' > "$HOME/.openclaw/agents/main/openclaw-agent.sqlite-wal"
  printf 'live shm bytes' > "$HOME/.openclaw/agents/main/openclaw-agent.sqlite-shm"
  LIVE_SUM="$(cd "$HOME/.openclaw/agents/main" && sha256sum -- * | sort)"

  cat > "$HOME/.openclaw/bin/openclaw" <<'STUB'
#!/usr/bin/env bash
# Stand-in for OpenClaw's CLI. The drill runs it with a cleaned environment, so its log and switches are files
# beside the throwaway HOME: calls.log, flag-<name> and agents.json.
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
STUB_LOG="$ROOT/calls.log"
flag() { [ -e "$ROOT/flag-$1" ]; }
log() { printf '%s\n' "$*" >> "$STUB_LOG"; }
case "$*" in
  "--version") echo "OpenClaw ${STUB_VERSION:-2026.12.10} (stub)"; exit 0 ;;
esac
case "$1 $2" in
  "backup create")
    log "create $*"
    out=""; while [ "$#" -gt 0 ]; do [ "$1" != --output ] || out="$2"; shift; done
    [ -n "$out" ] || exit 2
    n="$(( $(find "$out" -name '*.tar.gz' | wc -l) + 1 ))$RANDOM"
    if flag create-fail; then : > "$out/partial-$n-openclaw-backup.tar.gz"; echo "verify failed" >&2; exit 1; fi
    root="$(mktemp -d)"
    mkdir -p "$root/ocb/payload/state/agents/main" "$root/ocb/payload/state/agents/lore"
    echo '{"assets":[{"kind":"state","archivePath":"payload/state"},{"kind":"config","archivePath":"payload/state/openclaw.json"}]}' > "$root/ocb/manifest.json"
    echo '{"agents":{}}' > "$root/ocb/payload/state/openclaw.json"
    flag no-db || python3 -I - "$root/ocb/payload/state/agents" "$(cat "$ROOT/sessions" 2>/dev/null || echo 3)" <<'PY'
import sqlite3, sys
base, total = sys.argv[1], int(sys.argv[2])
for name, n in (("main", total - 1), ("lore", 1)):
    c = sqlite3.connect(base + "/" + name + "/openclaw-agent.sqlite")
    c.execute("CREATE TABLE session_nodes (key TEXT)")
    c.executemany("INSERT INTO session_nodes VALUES (?)", [("s%d" % i,) for i in range(n)])
    c.commit(); c.close()
PY
    tar -czf "$out/2026-12-20T0$n-openclaw-backup.tar.gz" -C "$root" ocb
    rm -rf "$root"
    echo "verified" ;;
  "backup record") log "record $*"; ! flag record-fail ;;
  "backup restore")
    log "restore $*"
    log "restore-env STATE=$OPENCLAW_STATE_DIR CONFIG=$OPENCLAW_CONFIG_PATH HOME=$HOME"
    ! flag restore-fail || { echo "restore failed" >&2; exit 1; }
    archive="$3"; target=""; while [ "$#" -gt 0 ]; do [ "$1" != --target ] || target="$2"; shift; done
    [ ! -e "$target" ] || { echo "target exists" >&2; exit 1; }
    mkdir -p "$target"; tar -xzf "$archive" -C "$target" ;;
  "config validate") log "validate"; ! flag validate-fail ;;
  "agents list")
    if [ -f "$ROOT/agents.json" ]; then cat "$ROOT/agents.json"; else echo '[{"id":"vesper"},{"id":"lore"}]'; fi ;;
  "gateway run")
    log "gateway $*"
    log "gateway-env $(env | grep -E '^OPENCLAW_(CONFIG_READONLY|SKIP_CHANNELS|SKIP_CRON|NO_AUTO_UPDATE|STATE_DIR)' | sort | tr '\n' ' ') HOME=$HOME"
    ! flag no-ready || exec sleep 30
    port="$4"
    exec python3 -I -c '
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if self.path == "/readyz" else 404); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()' "$port" ;;
  *) echo "stub openclaw: unexpected: $*" >&2; exit 2 ;;
esac
STUB
  # Stand-in bwrap: apply --clearenv and --setenv, log the sandbox arguments, run the command that follows them.
  cat > "$TMP/stub/bwrap" <<'STUB'
#!/usr/bin/env bash
STUB_LOG="$(dirname "$0")/../calls.log"
printf 'bwrap %s\n' "$*" >> "$STUB_LOG"
printf 'bwrap-host-env %s\n' "$(env | grep -E '^OPENCLAW_(CONFIG_READONLY|SKIP_CHANNELS|SKIP_CRON|NO_AUTO_UPDATE)' | sort | tr '\n' ' ')" >> "$STUB_LOG"
clear=""; sets=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --clearenv) clear=1; shift ;;
    --setenv) sets+=("$2=$3"); shift 3 ;;
    --ro-bind|--ro-bind-try|--bind|--bind-try) shift 3 ;;
    --dev|--proc|--tmpfs) shift 2 ;;
    --*) shift ;;
    *) break ;;
  esac
done
if [ -n "$clear" ]; then exec env -i "${sets[@]}" "$@"; else exec env "${sets[@]}" "$@"; fi
STUB
  chmod +x "$HOME/.openclaw/bin/openclaw" "$TMP/stub/bwrap"
}

teardown() {
  pkill -f "$TMP" 2>/dev/null || true
  rm -rf "$TMP"
}

archives() { find "$STATE/archives" -maxdepth 1 -name '*.tar.gz' | sort; }
receipt() { jq -r "$1" "$STATE/backup-receipt.json"; }
drill() { jq -r "$1" "$STATE/drill-receipt.json"; }

# ---- backup ------------------------------------------------------------------------------------------------------

@test "backup creates a verified archive into a mode-700 folder outside ~/.openclaw and records it" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$STATE/archives")" = 700 ]
  [ "$(archives | wc -l)" -eq 1 ]
  grep -q "^create backup create --verify --output $STATE/archives\$" "$STUB_LOG"
  grep -q "^record backup record --status ok --target dotfiles-archive --bytes $(stat -c %s "$(archives)")\$" "$STUB_LOG"
}

@test "the receipt has the time, version, archive, size, verify result and the session count read from the archive" {
  OPENCLAW_BACKUP_NOW=1766278800 run "$LIB" backup # 2025-12-21T01:00:00Z
  [ "$status" -eq 0 ]
  [ "$(receipt .last.time)" = 2025-12-21T01:00:00Z ]
  [ "$(receipt .last.version)" = "OpenClaw 2026.12.10 (stub)" ]
  [ "$(receipt .last.archive)" = "$(basename "$(archives)")" ]
  [ "$(receipt .last.bytes)" -eq "$(stat -c %s "$(archives)")" ]
  [ "$(receipt .last.verify)" = ok ]
  [ "$(receipt .last.status)" = ok ]
  [ "$(receipt .last.sessions)" -eq 3 ]
  [ "$(receipt .lastOk.archive)" = "$(basename "$(archives)")" ]
}

@test "backup keeps the newest 3 archives" {
  kept=()
  for i in 1 2 3 4 5; do
    run "$LIB" backup
    [ "$status" -eq 0 ]
    name="$(receipt .last.archive)"
    touch -d "2026-12-0$i 00:00:00" "$STATE/archives/$name"
    kept+=("$name")
  done
  [ "$(archives | wc -l)" -eq 3 ]
  [ "$(archives | xargs -n1 basename | sort)" = "$(printf '%s\n' "${kept[@]:2}" | sort)" ]
}

@test "a failed backup leaves no partial archive, keeps the good ones and records the failure" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  good="$(archives)"
  touch "$TMP/flag-create-fail"; run "$LIB" backup
  [ "$status" -eq 1 ]
  [ "$(archives)" = "$good" ]
  [ "$(receipt .last.status)" = failed ]
  [ "$(receipt .last.verify)" = failed ]
  [ "$(receipt .lastOk.archive)" = "$(basename "$good")" ]
  grep -q '^record backup record --status failed --target dotfiles-archive --error ' "$STUB_LOG"
}

@test "backup fails when the session count cannot be read from the archive" {
  touch "$TMP/flag-no-db"; run "$LIB" backup
  [ "$status" -eq 1 ]
  [ "$(receipt .last.status)" = failed ]
  [[ "$(receipt .last.error)" == *"session count"* ]]
  grep -q '^record backup record --status failed' "$STUB_LOG"
}

@test "backup refuses a staging folder inside ~/.openclaw" {
  OPENCLAW_BACKUP_STATE="$HOME/.openclaw/backup" run "$LIB" backup
  [ "$status" -eq 1 ]
  [[ "$output" == *"inside $HOME/.openclaw"* ]]
  ! grep -q '^create' "$STUB_LOG"
}

@test "backup and drill never copy the live database, its wal or its shm" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(cd "$HOME/.openclaw/agents/main" && sha256sum -- * | sort)" = "$LIVE_SUM" ]
  [ -z "$(find "$STATE" -name '*.sqlite' -o -name '*-wal' -o -name '*-shm')" ]
  [ -z "$(find "$STATE/archives" -type f ! -name '*.tar.gz')" ]
}

# ---- restore drill -----------------------------------------------------------------------------------------------

@test "the drill restores the newest archive under its own state and config, never in place, and passes" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  restore="$(grep '^restore backup restore ' "$STUB_LOG")"
  [[ "$restore" == "restore backup restore $(archives) --target $STATE/scratch/drill-"*"/restored" ]]
  env_line="$(grep '^restore-env' "$STUB_LOG")"
  [[ "$env_line" == *"STATE=$STATE/scratch/drill-"*"/own-state CONFIG=$STATE/scratch/drill-"*"/own-state/openclaw.json HOME=$STATE/scratch/drill-"*"/home" ]]
  [[ "$env_line" != *"STATE=$HOME/.openclaw "* ]]
  [ "$(drill .last.status)" = pass ]
  [ "$(drill '[.last.checks[] | select(.result == "fail")] | length')" -eq 0 ]
  [ "$(drill '[.last.checks[].name] | join(",")')" = "restore,sessions,readyz,config-validate,agents,cleanup" ]
  [ "$(drill .last.sessions)" -eq 3 ]
}

@test "the drill's gateway runs in a loopback-only sandbox with a scratch HOME, a port other than 18789 and the four switches" {
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  sandbox="$(grep '^bwrap --' "$STUB_LOG")"
  [[ "$sandbox" == *"--unshare-all"* ]]
  [[ "$sandbox" == *"--clearenv"* ]]
  [[ "$sandbox" == *"--tmpfs $HOME"* ]]
  [[ "$sandbox" == *"--setenv HOME $STATE/scratch/drill-"*"/home"* ]]
  grep -q '^bwrap-host-env OPENCLAW_CONFIG_READONLY=1 OPENCLAW_NO_AUTO_UPDATE=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1' "$STUB_LOG"
  gw="$(grep '^gateway gateway run' "$STUB_LOG")"
  [[ "$gw" == "gateway gateway run --port 28789 --bind loopback" ]]
  gwenv="$(grep '^gateway-env' "$STUB_LOG")"
  for kv in OPENCLAW_CONFIG_READONLY=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1 OPENCLAW_NO_AUTO_UPDATE=1; do [[ "$gwenv" == *"$kv"* ]]; done
  [[ "$gwenv" == *"OPENCLAW_STATE_DIR=$STATE/scratch/drill-"*"/restored/ocb/payload/state"* ]]
  [[ "$gwenv" != *"OPENCLAW_STATE_DIR=$HOME/.openclaw "* ]]
}

@test "the drill never uses the live gateway's port" {
  "$LIB" backup
  OPENCLAW_DRILL_PORT=18789 run "$LIB" restore-drill
  [ "$status" -eq 2 ]
  ! grep -q '^restore' "$STUB_LOG"
}

@test "the drill deletes its scratch folder after a pass and after a failure" {
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$STATE/scratch")" ]
  touch "$TMP/flag-validate-fail"; run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "a gateway that never answers readyz fails the drill, keeps the last pass and writes the receipt" {
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  pass_time="$(drill .lastPass.time)"
  touch "$TMP/flag-no-ready"; OPENCLAW_DRILL_READY_TIMEOUT=2 run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill .last.status)" = fail ]
  [ "$(drill '.last.checks[] | select(.name == "readyz") | .result')" = fail ]
  [ "$(drill .lastPass.time)" = "$pass_time" ]
}

@test "a failed config validate fails the drill" {
  "$LIB" backup
  touch "$TMP/flag-validate-fail"; run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "config-validate") | .result')" = fail ]
}

@test "a failed restore fails the drill without booting a gateway" {
  "$LIB" backup
  touch "$TMP/flag-restore-fail"; run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[0].result')" = fail ]
  ! grep -q '^gateway' "$STUB_LOG"
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "the drill fails when the restored session count differs from the receipt" {
  "$LIB" backup
  jq '.lastOk.sessions = 99' "$STATE/backup-receipt.json" > "$TMP/r.json" && mv "$TMP/r.json" "$STATE/backup-receipt.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "sessions") | .result')" = fail ]
}

@test "restore-drill --from restores that archive and compares with the count read from it" {
  echo 5 > "$TMP/sessions"; "$LIB" backup
  first="$(archives)"
  echo 2 > "$TMP/sessions"; "$LIB" backup
  run "$LIB" restore-drill --from "$first"
  [ "$status" -eq 0 ]
  grep -q "^restore backup restore $first --target " "$STUB_LOG"
  [ "$(drill .last.sessions)" -eq 5 ]
  [ "$(drill .last.archive)" = "$(basename "$first")" ]
}

@test "the drill with no staged archive says to run backup first" {
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$output" == *"run dotfiles openclaw backup first"* ]]
}

@test "the drill checks the restored agents against a declared policy, and skips it without one" {
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill '.last.checks[] | select(.name == "agents") | .result')" = skip ]
  export OPENCLAW_POLICY_FILE="$TMP/policy.json"
  echo '{"agents":["lore","vesper"]}' > "$OPENCLAW_POLICY_FILE"
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill '.last.checks[] | select(.name == "agents") | .result')" = pass ]
  echo '{"agents":[{"id":"lore"},{"id":"vesper"},{"id":"prism"}]}' > "$OPENCLAW_POLICY_FILE"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"declared: lore prism vesper"* ]]
}

# ---- the scratch guard -------------------------------------------------------------------------------------------

guard() { # <path> : run rm_scratch on it
  bash -c 'source "$1"; SCRATCH_ROOT="$2"; rm_scratch "$3"' _ "$LIB" "$TMP/root" "$1"
}

@test "the scratch guard deletes only a marked scratch folder made under its root" {
  mkdir -p "$TMP/root"
  good="$TMP/root/drill-20261220-120000-abcdef"
  mkdir "$good"; : > "$good/.dotfiles-openclaw-scratch"; : > "$good/file"
  run guard "$good"
  [ "$status" -eq 0 ]
  [ ! -e "$good" ]
}

@test "the scratch guard refuses other paths, parent references, links, unmarked and oddly named folders" {
  mkdir -p "$TMP/root" "$TMP/victim"
  : > "$TMP/victim/keep"
  mk() { mkdir -p "$1"; : > "$1/.dotfiles-openclaw-scratch"; }
  mk "$TMP/outside-drill-20261220-120000-abcdef"
  run guard "$TMP/outside-drill-20261220-120000-abcdef"; [ "$status" -ne 0 ]
  run guard "$TMP/root/../victim"; [ "$status" -ne 0 ]
  run guard "$TMP/root/drill-20261220-120000-abcdef/../../victim"; [ "$status" -ne 0 ]
  run guard "$TMP/root"; [ "$status" -ne 0 ]
  mk "$TMP/root/mine"
  run guard "$TMP/root/mine"; [ "$status" -ne 0 ]
  mkdir "$TMP/root/drill-20261220-120000-nomark"
  run guard "$TMP/root/drill-20261220-120000-nomark"; [ "$status" -ne 0 ]
  ln -s "$TMP/victim" "$TMP/root/drill-20261220-120000-linked"
  run guard "$TMP/root/drill-20261220-120000-linked"; [ "$status" -ne 0 ]
  run guard '$HOME'; [ "$status" -ne 0 ]
  run guard '/'; [ "$status" -ne 0 ]
  [ -e "$TMP/victim/keep" ]
  [ -d "$TMP/root/drill-20261220-120000-nomark" ] && [ -d "$TMP/root/mine" ]
}

# ---- drift rows --------------------------------------------------------------------------------------------------

NOW=1766400000 # 2025-12-22T10:40:00Z

write_receipts() { # <backup age seconds or -> <drill age seconds or -> <drill version>
  mkdir -p "$STATE"
  if [ "$1" != - ]; then
    jq -n --argjson e "$((NOW - $1))" '{schema:1, last:{status:"ok",epoch:$e}, lastOk:{status:"ok",epoch:$e}}' > "$STATE/backup-receipt.json"
  fi
  if [ "$2" != - ]; then
    jq -n --argjson e "$((NOW - $2))" --arg v "$3" '{schema:1, last:{status:"pass",epoch:$e,version:$v}, lastPass:{status:"pass",epoch:$e,version:$v}}' > "$STATE/drill-receipt.json"
  fi
}
drift_rows() { OPENCLAW_BACKUP_NOW=$NOW "$LIB" check; }

@test "drift is silent without an OpenClaw config on the machine" {
  rm "$HOME/.openclaw/openclaw.json"
  run drift_rows
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "drift reports openclaw-backup and the drill row when nothing has run" {
  run drift_rows
  [ "$status" -eq 0 ]
  [[ "$output" == "openclaw-backup"$'\t'"no verified archive yet"* ]]
  [[ "$output" == *$'\n'"openclaw-restore-drill"$'\t'"no passing restore drill yet"* ]]
}

@test "drift reports openclaw-backup only after 36 hours without a verified archive" {
  write_receipts $((35 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  run drift_rows
  [ -z "$output" ]
  write_receipts $((37 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  run drift_rows
  [[ "$output" == "openclaw-backup"$'\t'"last verified archive is 37 hours old"* ]]
  [ "$(grep -c . <<<"$output")" -eq 1 ]
}

@test "drift reports openclaw-backup when the last archive failed, even with a recent good one" {
  write_receipts $((2 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  jq '.last = {status:"failed", epoch: 1766399000, error:"verify failed"}' "$STATE/backup-receipt.json" > "$TMP/r" && mv "$TMP/r" "$STATE/backup-receipt.json"
  run drift_rows
  [[ "$output" == "openclaw-backup"$'\t'"last archive failed: verify failed"* ]]
}

@test "drift reports openclaw-restore-drill only after 35 days without a pass" {
  write_receipts $((1 * HOUR)) $((34 * DAY)) "OpenClaw 2026.12.10 (stub)"
  run drift_rows
  [ -z "$output" ]
  write_receipts $((1 * HOUR)) $((36 * DAY)) "OpenClaw 2026.12.10 (stub)"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"last passing drill is 36 days old"* ]]
}

@test "drift reports openclaw-restore-drill when no drill has passed since the OpenClaw version changed" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.11.2 (old)"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"no passing drill since OpenClaw changed from OpenClaw 2026.11.2 (old) to OpenClaw 2026.12.10 (stub)"* ]]
}

@test "a failed drill alone does not clear or raise the drill row while a recent pass stands" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  jq '.last = {status:"fail", epoch: 1766399000}' "$STATE/drill-receipt.json" > "$TMP/r" && mv "$TMP/r" "$STATE/drill-receipt.json"
  run drift_rows
  [ -z "$output" ]
}

# ---- the command -------------------------------------------------------------------------------------------------

@test "dotfiles openclaw runs the core library's commands" {
  mkdir -p "$TMP/core/lib" "$TMP/core/bin"
  cp "$LIB" "$TMP/core/lib/"; cp "$REPO/lib/toml-set.sh" "$TMP/core/lib/"
  DOTFILES_EXT_CORE_DIR="$TMP/core" run "$REPO/home/dot_local/bin/executable_dotfiles" openclaw backup
  [ "$status" -eq 0 ]
  [ "$(archives | wc -l)" -eq 1 ]
  DOTFILES_EXT_CORE_DIR="$TMP/core" run "$REPO/home/dot_local/bin/executable_dotfiles" openclaw nonsense
  [ "$status" -eq 2 ]
}
