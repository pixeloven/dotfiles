#!/usr/bin/env bats
# dotfiles openclaw backup | restore-drill and their two drift rows (lib/openclaw-backup.sh, docs/openclaw-backup.md).
# A stand-in openclaw CLI and a stand-in bwrap run in a throwaway HOME, so nothing real is archived, restored or
# booted. The stand-in `backup create` writes a real tarball shaped like OpenClaw 2026.12.10's archive: a root folder
# with manifest.json (assets whose archivePath already begins with that root, and a sqliteSnapshots inventory) and
# payload/, agent databases inside, and an unrelated workspace file with an agent database's name. The stand-in
# gateway answers /readyz on loopback. Linux only: the scripts use GNU date, find, stat and tar, and the app is not
# managed on macOS.
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"
HOUR=3600
DAY=86400

setup() {
  [ "$(uname -s)" = Linux ] || skip "OpenClaw's backup tooling is Linux-only"
  # the fixtures need python3 and flock; a runner without them skips by name rather than failing every test for an
  # unrelated reason. Only the tests that run the stand-in sandbox need namespaces (needs_ns).
  for tool in python3 flock jq tar timeout; do
    command -v "$tool" >/dev/null 2>&1 || skip "the fixtures need $tool on this runner"
  done
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  # Nothing of the ambient environment may point a fixture at a real install, backup store or policy.
  while IFS= read -r v; do unset "$v"; done < <(env | sed -n 's/^\(OPENCLAW_[A-Za-z_]*\)=.*/\1/p')
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME CONTAINER_ID DRIFT_CHEZMOI_ARGS
  mkdir -p "$HOME/.openclaw/bin" "$TMP/stub"
  export OPENCLAW_BACKUP_CLI="$HOME/.openclaw/bin/openclaw"
  export OPENCLAW_BACKUP_BWRAP="$TMP/stub/bwrap"
  export OPENCLAW_BACKUP_CONTAINER_MARKER="$TMP/not-a-container"
  export OPENCLAW_BACKUP_TARGET=host
  export OPENCLAW_BACKUP_STATE="$HOME/.local/state/openclaw-backup"
  export OPENCLAW_STATE_DIR="$HOME/.openclaw"
  export OPENCLAW_POLICY_DIR="$TMP/policy"
  export OPENCLAW_DRILL_READY_TIMEOUT=6
  # Each test gets its own free loopback port, so a listener left by another test or run cannot answer this one's readyz.
  PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  export OPENCLAW_DRILL_PORT="$PORT"
  STUB_LOG="$TMP/calls.log"
  : > "$STUB_LOG"
  STATE="$OPENCLAW_BACKUP_STATE"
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
# beside the throwaway HOME: calls.log, flag-<name>, sessions and agents.json.
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
STUB_LOG="$ROOT/calls.log"
flag() { [ -e "$ROOT/flag-$1" ]; }
log() { printf '%s\n' "$*" >> "$STUB_LOG"; }
case "$*" in
  "--version") log version; ! flag version-fails || exit 1
    if flag version-two; then echo "OpenClaw 2026.12.10 (stub)"; echo "runtime 2026.12.11"; else echo "OpenClaw 2026.12.10 (stub)"; fi
    exit 0 ;;
esac
case "$1 $2" in
  "backup create")
    log "create $*"
    out=""; while [ "$#" -gt 0 ]; do [ "$1" != --output ] || out="$2"; shift; done
    [ -n "$out" ] || exit 2
    n="$(( $(find "$out" -name '*.tar.gz' | wc -l) + 1 ))$RANDOM"
    if flag create-fail; then : > "$out/partial-$n-openclaw-backup.tar.gz"; echo "verify failed" >&2; exit 1; fi
    root="$(mktemp -d)"
    live=/var/lib/fixture/.openclaw
    mkdir -p "$root/ocb/payload/state/agents/main" "$root/ocb/payload/state/agents/lore" "$root/ocb/payload/state/workspace"
    cat > "$root/ocb/manifest.json" <<JSON
{"archiveRoot":"ocb",
 "paths":{"stateDir":"$live","configPath":"$live/openclaw.json",
          "agentRoots":[{"agentId":"main","sourcePath":"$live/agents/main"},{"agentId":"lore","sourcePath":"$live/agents/lore"}]},
 "assets":[{"kind":"state","sourcePath":"$live","archivePath":"ocb/payload/state"}],
 "sqliteSnapshots":[{"role":"global","sourcePath":"$live/state.sqlite"},
                    {"role":"agent","agentId":"main","sourcePath":"$live/agents/main/openclaw-agent.sqlite"},
                    {"role":"agent","agentId":"lore","sourcePath":"$live/agents/lore/openclaw-agent.sqlite"}]}
JSON
    # the config sits inside the state asset: the real CLI lists no separate config asset for it
    if flag bad-config-path; then jq '.paths.configPath = "/elsewhere/openclaw.json"' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag unmapped-snapshot; then jq '.sqliteSnapshots += [{"role":"agent","agentId":"x","sourcePath":"/somewhere/else/openclaw-agent.sqlite"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-no-path; then jq '.paths.agentRoots += [{"agentId":"x"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-dup; then jq '.paths.agentRoots += [.paths.agentRoots[0]]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-dotdot; then jq '.paths.agentRoots += [{"agentId":"d","sourcePath":"/var/lib/fixture/.openclaw/agents/../../x"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-not-array; then jq '.paths.agentRoots = {"main":"/x"}' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-nested; then jq '.paths.agentRoots += [{"agentId":"n","sourcePath":"/var/lib/fixture/.openclaw/agents/main/inner"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-slash; then jq '.paths.agentRoots[0].sourcePath += "/"' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag manifest-two-docs; then { cat "$root/ocb/manifest.json"; echo '{}'; } > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-false; then jq '.paths.agentRoots = false' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-empty-object; then jq '.paths.agentRoots = {}' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag root-in-runtime; then jq --arg r "$HOME/.openclaw/tools/x" '.paths.agentRoots += [{"agentId":"rt","sourcePath":$r}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    if flag missing-agent-root; then jq '.paths.agentRoots += [{"agentId":"ghost","sourcePath":"/var/lib/fixture/.openclaw/agents/ghost"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    # the state folder named elsewhere in the manifest (every spelling of the live path is replaced)
    if [ -e "$ROOT/flag-state-at" ]; then jq --arg l "$live" --arg n "$(cat "$ROOT/flag-state-at")" 'walk(if type == "string" then (if startswith($l) then $n + .[($l | length):] else . end) else . end)' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    # an asset that maps one agent root to a restored folder other than the one the state asset holds it in
    if flag root-remapped; then jq '.assets += [{"kind":"extra","sourcePath":"/var/lib/fixture/.openclaw/agents/lore","archivePath":"ocb/payload/state/workspace"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    # a more specific asset that maps one agent database to another restored file than the state asset holds it in
    if flag snapshot-remapped; then jq '.assets += [{"kind":"extra","sourcePath":"/var/lib/fixture/.openclaw/agents/main/openclaw-agent.sqlite","archivePath":"ocb/payload/state/workspace/openclaw-agent.sqlite"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    # an agent root that is the folder holding the state
    if flag root-around-state; then jq '.paths.agentRoots = [{"agentId":"p","sourcePath":"/var/lib/fixture"}] | .assets += [{"kind":"extra","sourcePath":"/var/lib/fixture","archivePath":"ocb/payload"}]' "$root/ocb/manifest.json" > "$root/m" && mv "$root/m" "$root/ocb/manifest.json"; fi
    echo '{"agents":{}}' > "$root/ocb/payload/state/openclaw.json"
    if flag zero-agents; then
      printf '{"paths":{"stateDir":"%s","configPath":"%s/openclaw.json","agentRoots":[]},"assets":[{"kind":"state","sourcePath":"%s","archivePath":"ocb/payload/state"}],"sqliteSnapshots":[]}\n' "$live" "$live" "$live" > "$root/ocb/manifest.json"
    fi
    flag no-db || flag zero-agents || python3 -I - "$root/ocb/payload/state" "$(cat "$ROOT/sessions" 2>/dev/null || echo 3)" <<'PY'
import sqlite3, sys
base, total = sys.argv[1], int(sys.argv[2])
# the two manifest-listed snapshots hold the sessions; the workspace file only has the same name
for rel, n in (("agents/main", total - 1), ("agents/lore", 1), ("workspace", 40)):
    c = sqlite3.connect(base + "/" + rel + "/openclaw-agent.sqlite")
    c.execute("CREATE TABLE session_nodes (key TEXT)")
    c.executemany("INSERT INTO session_nodes VALUES (?)", [("s%d" % i,) for i in range(n)])
    c.commit(); c.close()
PY
    archive="$out/2026-12-20T0$n-openclaw-backup.tar.gz"
    tar -czf "$archive" -C "$root" ocb
    rm -rf "$root"
    if flag reply-outside; then mkdir -p "$out/../elsewhere" && cp "$archive" "$out/../elsewhere/" && printf '{"archivePath":"%s/../elsewhere/%s","verified":true}\n' "$out" "$(basename "$archive")"
    elif flag reply-two; then printf '{"archivePath":"%s","verified":true}\n{"archivePath":"%s","verified":true}\n' "$archive" "$archive"
    elif flag reply-no-path; then printf '{"verified":true}\n'
    elif flag reply-text-verified; then printf '{"archivePath":"%s","verified":"true"}\n' "$archive"
    elif flag unverified; then printf '{"archivePath":"%s","verified":false}\n' "$archive"; else printf '{"archivePath":"%s","verified":true}\n' "$archive"; fi ;;
  "backup record") log "record $*"; ! flag record-fail ;;
  "backup restore")
    log "restore $*"
    log "restore-env STATE=$OPENCLAW_STATE_DIR CONFIG=$OPENCLAW_CONFIG_PATH HOME=$HOME"
    ! flag restore-fail || { echo "restore failed" >&2; exit 1; }
    ! flag slow-restore || exec sleep 60
    archive="$3"; target=""; while [ "$#" -gt 0 ]; do [ "$1" != --target ] || target="$2"; shift; done
    [ ! -e "$target" ] || { echo "target exists" >&2; exit 1; }
    mkdir -p "$target"; tar -xzf "$archive" -C "$target"
    # a linked parent made at restore time: one agent folder becomes a link to a sibling folder holding the same files
    if flag snapshot-linked-parent; then st="$target/ocb/payload/state"; mv "$st/agents/lore" "$st/lore-real" && ln -s ../lore-real "$st/agents/lore"; fi
    if flag restore-drops-sessions; then python3 -I -c 'import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("DELETE FROM session_nodes WHERE rowid = 1"); c.commit()' "$target/ocb/payload/state/agents/lore/openclaw-agent.sqlite"; fi ;;
  "config validate") log "validate"; ! flag validate-fail ;;
  "agents list")
    if flag agents-fail-empty; then echo '[]'; exit 1; fi
    if [ -f "$ROOT/agents.json" ]; then cat "$ROOT/agents.json"; else echo '[{"id":"vesper"},{"id":"lore"}]'; fi ;;
  "gateway run")
    ! flag gateway-probes || printf 'probe gateway-run canary denied\nprobe gateway-run outer-listener denied\ntoken=secret-value\nprobe gateway-run odd with extra\nPROBE gateway-run x y\nprobe gateway-run extra denied\nprobe gateway-run canary DENIEDX\n'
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
  # Stand-in bwrap: log the sandbox arguments, apply --clearenv and --setenv, run the command that follows them.
  cat > "$TMP/stub/bwrap" <<'STUB'
#!/usr/bin/env bash
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ ! -e "$ROOT/flag-bwrap-broken" ] || { echo "bwrap: no permitted to create a namespace" >&2; exit 1; }
printf 'bwrap %s\n' "$*" >> "$ROOT/calls.log"
printf 'bwrap-host-env %s\n' "$(env | grep -E '^OPENCLAW_(CONFIG_READONLY|SKIP_CHANNELS|SKIP_CRON|NO_AUTO_UPDATE)' | sort | tr '\n' ' ')" >> "$ROOT/calls.log"
clear=""; sets=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --clearenv) clear=1; shift ;;
    --setenv) sets+=("$2=$3"); shift 3 ;;
    --ro-bind|--ro-bind-try|--bind|--bind-try|--symlink) shift 3 ;;
    --dev|--proc|--tmpfs) shift 2 ;;
    --*) shift ;;
    *) break ;;
  esac
done
# A stalled count: it announces itself (the start handshake) and records the stop signal it is given, so a count that
# is merely orphaned or killed another way is told apart from one the drill stopped.
for ph in archive restored; do
  if [ -e "$ROOT/flag-slow-count-$ph" ] && [[ "$*" == *" _count-$ph "* ]]; then
    sleep 60 & sl=$!
    trap 'echo term > "$ROOT/count-term.'"$ph"'"; kill "$sl" 2>/dev/null; exit 143' TERM
    echo $$ > "$ROOT/count-start.$ph"
    wait "$sl"; exit 0
  fi
done
if [ -e "$ROOT/flag-drop-done" ] && [[ "$*" == *inner.sh* ]]; then
  # a sandbox that was cut off after its checks started: the result file never reaches its last line
  unshare -Urn bash -c 'ip link set lo up; exec "$@"' _ env -i "${sets[@]}" "$@"; rc=$?; sed -i '/^done$/d' "${@: -1}/result"; exit "$rc"
fi
if [ -e "$ROOT/flag-sandbox-exit" ] && [[ "$*" == *inner.sh* ]]; then
  unshare -Urn bash -c 'ip link set lo up; exec "$@"' _ env -i "${sets[@]}" "$@"; exit 3
fi
# --unshare-all gives the real sandbox its own network namespace; the stand-in does the same, with loopback up, so its
# gateway owns its port and can neither meet nor be answered by a listener of another run.
if [ -n "$clear" ]; then exec unshare -Urn bash -c 'ip link set lo up; exec "$@"' _ env -i "${sets[@]}" "$@"
else exec unshare -Urn bash -c 'ip link set lo up; exec "$@"' _ env "${sets[@]}" "$@"; fi
STUB
  chmod +x "$HOME/.openclaw/bin/openclaw" "$TMP/stub/bwrap"
}

teardown() {
  [ -z "${TMP:-}" ] || { pkill -f "$TMP" 2>/dev/null || true; rm -rf "$TMP"; }
}

archives() { find "$STATE/archives" -maxdepth 1 -name '*.tar.gz' | sort; }
receipt() { jq -r "$1" "$STATE/backup-receipt.json"; }
drill() { jq -r "$1" "$STATE/drill-receipt.json"; }
flag() { touch "$TMP/flag-$1"; }
# A negated command in the middle of a test never fails it; this does, and only for the command's "no match" status 1: a
# match (0) or an error such as an unreadable or missing log (2) fails the test.
absent() { local rc=0; "$@" || rc=$?; [ "$rc" -eq 1 ]; }
needs_ns() { # the stand-in sandbox gives each drill a private loopback, which needs unprivileged namespaces and ip
  command -v unshare >/dev/null 2>&1 && command -v ip >/dev/null 2>&1 && unshare -Urn ip link set lo up >/dev/null 2>&1 ||
    skip "this test needs unshare, ip and unprivileged user and network namespaces on this runner"
}
# A receipt that cannot be written although its path passed the staging checks: the temp file for it cannot be made.
no_write() {
  mkdir -p "$TMP/shim"
  printf '#!/bin/sh\ncase "$*" in *%s.*) exit 1 ;; esac\nexec %s "$@"\n' "$1" "$(command -v mktemp)" > "$TMP/shim/mktemp"
  chmod +x "$TMP/shim/mktemp"
  PATH="$TMP/shim:$PATH"
}
policy() { mkdir -p "$TMP/policy"; printf '%s\n' "$1" > "$TMP/policy/policy.json"; }

# ---- backup ------------------------------------------------------------------------------------------------------

@test "backup creates a verified archive in private staging, publishes it into a mode-700 folder outside ~/.openclaw and records it" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$STATE/archives")" = 700 ]
  [ "$(archives | wc -l)" -eq 1 ]
  grep -q "^create backup create --verify --output $STATE/scratch/backup-[0-9-]*-[A-Za-z0-9]* --json\$" "$STUB_LOG"
  grep -q "^record backup record --status ok --target dotfiles-archive --bytes $(stat -c %s "$(archives)")\$" "$STUB_LOG"
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "the receipt has the time, version, archive, size, verify result and the session count of the manifest's agent snapshots" {
  OPENCLAW_BACKUP_NOW=1766278800 run "$LIB" backup # 2025-12-21T01:00:00Z
  [ "$status" -eq 0 ]
  [ "$(receipt .last.time)" = 2025-12-21T01:00:00Z ]
  [ "$(receipt .last.version)" = "OpenClaw 2026.12.10 (stub)" ]
  [ "$(receipt .last.archive)" = "$(basename "$(archives)")" ]
  [ "$(receipt .last.bytes)" -eq "$(stat -c %s "$(archives)")" ]
  [ "$(receipt .last.verify)" = ok ]
  [ "$(receipt .last.status)" = ok ]
  # 3 sessions in the two listed snapshots; the 40 rows of the workspace file with the same name are not sessions
  [ "$(receipt .last.sessions)" -eq 3 ]
  [ "$(receipt .lastOk.archive)" = "$(basename "$(archives)")" ]
}

@test "backup keeps the newest 3 archives and leaves other files in the folder alone" {
  kept=()
  : > "$STATE/archives/notes.txt" 2>/dev/null || { mkdir -p "$STATE/archives"; : > "$STATE/archives/notes.txt"; }
  for i in 1 2 3 4 5; do
    run "$LIB" backup
    [ "$status" -eq 0 ]
    name="$(receipt .last.archive)"
    touch -d "2026-12-0$i 00:00:00" "$STATE/archives/$name"
    kept+=("$name")
  done
  [ "$(archives | wc -l)" -eq 3 ]
  [ "$(archives | xargs -n1 basename | sort)" = "$(printf '%s\n' "${kept[@]:2}" | sort)" ]
  [ -e "$STATE/archives/notes.txt" ]
}

@test "a failed backup leaves no archive behind, keeps the good ones and records the failure" {
  run "$LIB" backup
  [ "$status" -eq 0 ]
  good="$(archives)"
  flag create-fail
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ "$(archives)" = "$good" ]
  [ -z "$(ls -A "$STATE/scratch")" ]
  [ "$(receipt .last.status)" = failed ]
  [ "$(receipt .last.verify)" = failed ]
  [ "$(receipt .lastOk.archive)" = "$(basename "$good")" ]
  grep -q '^record backup record --status failed --target dotfiles-archive --error ' "$STUB_LOG"
}

@test "an archive the CLI does not report as verified is never published" {
  flag unverified
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(archives)" ]
  [ "$(receipt .last.status)" = failed ]
}

@test "backup fails, publishing nothing, when the session count cannot be read from the archive" {
  flag no-db
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(archives)" ]
  [ "$(receipt .last.status)" = failed ]
  [[ "$(receipt .last.error)" == *"session count"* ]]
  grep -q '^record backup record --status failed' "$STUB_LOG"
}

@test "backup that cannot write its receipt fails and trims nothing" {
  mkdir -p "$STATE/archives"
  for i in 1 2 3; do : > "$STATE/archives/2026-11-0$i-openclaw-backup.tar.gz"; touch -d "2026-11-0$i" "$STATE/archives/2026-11-0$i-openclaw-backup.tar.gz"; done
  no_write backup-receipt.json
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ "$(archives | wc -l)" -eq 4 ]
  grep -q '^record backup record --status failed' "$STUB_LOG"
}

@test "backup refuses a staging folder inside ~/.openclaw, or one reached through a link, before writing anything" {
  OPENCLAW_BACKUP_STATE="$HOME/.openclaw/backup" run "$LIB" backup
  [ "$status" -eq 1 ]
  [[ "$output" == *"is inside $HOME/.openclaw"* ]]
  [ ! -e "$HOME/.openclaw/backup" ]
  mkdir "$TMP/elsewhere"
  ln -s "$TMP/elsewhere" "$TMP/linked-state"
  OPENCLAW_BACKUP_STATE="$TMP/linked-state" run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$TMP/elsewhere")" ]
  mkdir -p "$STATE"
  ln -s "$TMP/elsewhere" "$STATE/archives"
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$TMP/elsewhere")" ]
  absent grep -q '^create' "$STUB_LOG"
}

@test "a second backup or drill waits for nothing: it fails while the lock is held, before selecting or writing" {
  needs_ns
  run "$LIB" backup
  [ "$status" -eq 0 ]
  good="$(archives)"
  flock "$STATE/lock" sleep 20 &
  holder=$!
  sleep 1
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [[ "$output" == *"another backup or drill is running"* ]]
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$output" == *"another backup or drill is running"* ]]
  kill "$holder"; wait "$holder" 2>/dev/null || true
  [ "$(archives)" = "$good" ]
  [ "$(grep -c '^create' "$STUB_LOG")" -eq 1 ]
  absent grep -q '^restore' "$STUB_LOG"
}

@test "backup and drill never copy the live database, its wal or its shm" {
  needs_ns
  run "$LIB" backup
  [ "$status" -eq 0 ]
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(cd "$HOME/.openclaw/agents/main" && sha256sum -- * | sort)" = "$LIVE_SUM" ]
  [ -z "$(find "$STATE" -name '*.sqlite' -o -name '*-wal' -o -name '*-shm')" ]
  [ -z "$(find "$STATE/archives" -type f ! -name '*.tar.gz')" ]
}

# ---- restore drill -----------------------------------------------------------------------------------------------

@test "the drill restores the newest archive in a sandbox under its own state and config, never in place, and passes" {
  needs_ns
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

@test "the restore runs offline in an allowlisted sandbox, the way the gateway does" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  sb="$(grep '^bwrap .* backup restore ' "$STUB_LOG")"
  [[ "$sb" == *"--unshare-all"* ]]
  [[ "$sb" == *"--clearenv"* ]]
  [[ "$sb" == *"--ro-bind $(archives) $(archives)"* ]]
  [[ "$sb" == *"--bind $STATE/scratch/drill-"* ]]
  [[ "$sb" != *"--ro-bind / /"* ]]
  [[ "$sb" != *"--bind-try /run"* && "$sb" != *"/run/user"* ]]
  [[ "$sb" != *"$HOME/.openclaw/openclaw.json"* ]]
}

@test "the drill's gateway runs in a loopback-only sandbox with a scratch HOME, a port other than 18789 and the four switches" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  sandbox="$(grep "^bwrap .*/inner.sh" "$STUB_LOG")"
  [[ "$sandbox" == *"--unshare-all"* ]]
  [[ "$sandbox" == *"--clearenv"* ]]
  [[ "$sandbox" != *"--ro-bind / /"* ]]
  [[ "$sandbox" == *"--setenv HOME $STATE/scratch/drill-"*"/home"* ]]
  grep -q '^bwrap-host-env OPENCLAW_CONFIG_READONLY=1 OPENCLAW_NO_AUTO_UPDATE=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1' "$STUB_LOG"
  gw="$(grep '^gateway gateway run' "$STUB_LOG")"
  [ "$gw" = "gateway gateway run --port $PORT --bind loopback" ]
  gwenv="$(grep '^gateway-env' "$STUB_LOG")"
  for kv in OPENCLAW_CONFIG_READONLY=1 OPENCLAW_SKIP_CHANNELS=1 OPENCLAW_SKIP_CRON=1 OPENCLAW_NO_AUTO_UPDATE=1; do [[ "$gwenv" == *"$kv"* ]]; done
  # the restored state is mounted at its original path, so the state folder and the agent roots are one path to the vendor
  [[ "$gwenv" == *"OPENCLAW_STATE_DIR=/var/lib/fixture/.openclaw"* ]]
  [[ "$sandbox" == *"--bind $STATE/scratch/drill-"*"/restored/ocb/payload/state /var/lib/fixture/.openclaw "* ]]
  [[ "$gwenv" != *"OPENCLAW_STATE_DIR=$HOME/.openclaw "* ]]
}

@test "the drill fails closed when bwrap is missing or cannot start a sandbox, before any restore" {
  needs_ns
  "$LIB" backup
  OPENCLAW_BACKUP_BWRAP="$TMP/stub/no-such-bwrap" run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  flag bwrap-broken
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$output" == *"cannot start a sandbox"* ]]
  absent grep -q '^restore' "$STUB_LOG"
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "the drill never uses the live gateway's port" {
  needs_ns
  "$LIB" backup
  OPENCLAW_DRILL_PORT=18789 run "$LIB" restore-drill
  [ "$status" -eq 2 ]
  absent grep -q '^restore' "$STUB_LOG"
}

@test "the drill deletes its scratch folder after a pass and after a failure" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$STATE/scratch")" ]
  flag validate-fail
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "a gateway that never answers readyz fails the drill within its bound, keeps the last pass and writes the receipt" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  pass_time="$(drill .lastPass.time)"
  flag no-ready
  start=$SECONDS
  OPENCLAW_DRILL_READY_TIMEOUT=2 run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ $((SECONDS - start)) -lt 30 ]
  [ "$(drill .last.status)" = fail ]
  [ "$(drill '.last.checks[] | select(.name == "readyz") | .result')" = fail ]
  [ "$(drill .lastPass.time)" = "$pass_time" ]
}

@test "a restore that runs past its bound fails the drill and the scratch folder is deleted" {
  needs_ns
  "$LIB" backup
  flag slow-restore
  start=$SECONDS
  OPENCLAW_DRILL_RESTORE_TIMEOUT=2 run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ $((SECONDS - start)) -lt 40 ]
  [ "$(drill '.last.checks[0].result')" = fail ]
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "interrupting the drill stops its sandbox, deletes the scratch folder and leaves the old receipts" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  before="$(cat "$STATE/drill-receipt.json")"
  flag no-ready
  : > "$STUB_LOG"
  OPENCLAW_DRILL_READY_TIMEOUT=60 "$LIB" restore-drill > "$TMP/drill.out" 2>&1 &
  pid=$!
  for _ in $(seq 1 100); do grep -q '^gateway gateway run' "$STUB_LOG" && break; sleep 0.1; done
  grep -q '^gateway gateway run' "$STUB_LOG"
  kill -TERM "$pid"
  rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 130 ] || { echo "rc=$rc"; cat "$TMP/drill.out"; false; }
  [ -z "$(ls -A "$STATE/scratch")" ]
  [ -z "$(pgrep -f "$STATE/scratch" || true)" ]
  [ "$(cat "$STATE/drill-receipt.json")" = "$before" ]
}

# A drill cancelled while one of its two counts runs: the count must be given the stop signal by the drill (its own
# record of it, not just its disappearance), the drill must exit 130, delete scratch and leave the old receipts.
cancel_count() { # <archive|restored>
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  before="$(cat "$STATE/drill-receipt.json")"
  flag "slow-count-$1"
  : > "$STUB_LOG"
  "$LIB" restore-drill > "$TMP/drill.out" 2>&1 &
  pid=$!
  for _ in $(seq 1 100); do [ -s "$TMP/count-start.$1" ] && break; sleep 0.1; done
  [ -s "$TMP/count-start.$1" ] || { echo "the $1 count never started"; cat "$TMP/drill.out"; false; }
  kill -TERM "$pid"
  for _ in $(seq 1 100); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then echo "the drill was still running 10 s after the stop signal"; kill -KILL "$pid"; false; fi
  rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 130 ] || { echo "rc=$rc"; cat "$TMP/drill.out"; false; }
  for _ in $(seq 1 50); do [ -e "$TMP/count-term.$1" ] && break; sleep 0.1; done
  [ -e "$TMP/count-term.$1" ] || { echo "the $1 count was never told to stop"; false; }
  for _ in $(seq 1 50); do kill -0 "$(cat "$TMP/count-start.$1")" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$(cat "$TMP/count-start.$1")" 2>/dev/null; then echo "the $1 count is still running"; kill -KILL "$(cat "$TMP/count-start.$1")"; false; fi
  [ -z "$(ls -A "$STATE/scratch")" ]
  [ -z "$(pgrep -f "$STATE/scratch" || true)" ]
  [ "$(cat "$STATE/drill-receipt.json")" = "$before" ]
}

@test "interrupting the archive session count tells it to stop, deletes the scratch folder and leaves the old receipts" {
  cancel_count archive
}

@test "interrupting the restored session count tells it to stop, deletes the scratch folder and leaves the old receipts" {
  cancel_count restored
}

@test "only the gateway's exact probe lines are kept for a proof, only when asked, and nothing else of its output" {
  needs_ns
  "$LIB" backup
  flag gateway-probes
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  run grep -c '^probe gateway-run' "$STATE/last-drill.log"
  [ "$output" = 0 ]
  OPENCLAW_DRILL_KEEP_PROBES=1 run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$STATE/last-drill.log")" -ge 2 ]
  grep -qx 'probe gateway-run canary denied' "$STATE/last-drill.log"
  grep -qx 'probe gateway-run outer-listener denied' "$STATE/last-drill.log"
  run grep -cE 'secret|PROBE|extra|DENIEDX' "$STATE/last-drill.log"
  [ "$output" = 0 ]
}

@test "the session counts are given the counter's own tools and libraries, not a whole package prefix" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  while IFS= read -r line; do
    read -r -a w <<<"$line"
    for i in "${!w[@]}"; do
      [ "${w[$i]}" = --ro-bind ] || [ "${w[$i]}" = --ro-bind-try ] || continue
      # the system allowlist is the only read-only directory the counter may see
      case "${w[$((i + 1))]}" in /usr|/bin|/sbin|/lib|/lib64|/etc/*) continue ;; esac
      [ ! -d "${w[$((i + 1))]}" ] || [[ "${w[$((i + 1))]}" == "$TMP"/* ]] || { echo "directory bound read-only into a count: ${w[$((i + 1))]}"; false; }
    done
  done < <(grep -E '^bwrap .* _count-(archive|restored) ' "$STUB_LOG")
  [ "$(grep -cE '^bwrap .* _count-(archive|restored) ' "$STUB_LOG")" -eq 2 ]
}

# counter_deps run against a PATH of the test's own making: <tool dir>... then the variable names to print
deps_of() { # <PATH> ; prints COUNTER_PATH, then each DEPS word on its own line
  run bash -c 'source "$1"; PATH="$2"; SANDBOX_PATH=/usr/local/bin:/usr/bin:/bin; counter_deps || exit 9; printf "%s\n" "$COUNTER_PATH" "${DEPS[@]}"' _ "$LIB" "$1"
}

@test "a counter tool outside the system folders is bound as a file at its own path, its folder ahead on the path" {
  mkdir -p "$TMP/tools"
  cp "$(command -v python3)" "$TMP/tools/jq"
  deps_of "$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$TMP/tools:/usr/local/bin:/usr/bin:/bin" ]
  [ "${lines[1]}" = --ro-bind ] && [ "${lines[2]}" = "$TMP/tools/jq" ] && [ "${lines[3]}" = "$TMP/tools/jq" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "a counter tool reached through a link is bound where it really is and the link is recreated beside its layout" {
  mkdir -p "$TMP/real" "$TMP/tools"
  cp "$(command -v python3)" "$TMP/real/jq"
  ln -s "$TMP/real/jq" "$TMP/tools/jq"
  deps_of "$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 0 ]
  [ "${lines[1]} ${lines[2]} ${lines[3]}" = "--ro-bind $TMP/real/jq $TMP/real/jq" ]
  [ "${lines[4]} ${lines[5]} ${lines[6]}" = "--symlink $TMP/real/jq $TMP/tools/jq" ]
}

@test "a tool that already has a system name adds no entry to the sandbox path and no bind" {
  run bash -c 'source "$1"; SANDBOX_PATH=/usr/local/bin:/usr/bin:/bin
    command() { if [ "$1" = -v ] && [ "$2" = jq ]; then echo /usr/bin/true; elif [ "$1" = -v ] && [ "$2" = sqlite3 ]; then return 1; else builtin command "$@"; fi; }
    counter_deps || exit 9; printf "%s\n" "$COUNTER_PATH" "${DEPS[@]}"' _ "$LIB"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = /usr/local/bin:/usr/bin:/bin ]
}

@test "a tool whose real file is in the system folders but is reached by another name keeps that name and its folder" {
  mkdir -p "$TMP/tools"
  ln -s /usr/bin/true "$TMP/tools/jq"
  deps_of "$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$TMP/tools:/usr/local/bin:/usr/bin:/bin" ]
  [ "${lines[1]} ${lines[2]} ${lines[3]}" = "--symlink $(realpath /usr/bin/true) $TMP/tools/jq" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "a drill whose counter tools cannot be made available says so, and does not call it unreadable sessions" {
  needs_ns
  "$LIB" backup
  mkdir -p "$TMP/jqdir" "$TMP/shim"
  cp "$(command -v jq)" "$TMP/jqdir/jq"
  printf '#!/bin/sh\necho "\tlibmissing.so.1 => not found"\n' > "$TMP/shim/ldd"; chmod +x "$TMP/shim/ldd"
  PATH="$TMP/shim:$TMP/jqdir:$PATH" run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "sessions") | .detail')" == *"could not be made available"* ]]
  absent grep -q '^gateway ' "$STUB_LOG"
}

@test "a counter dependency that cannot be resolved, or a failed listing, stops the count instead of shrinking it" {
  mkdir -p "$TMP/tools" "$TMP/shim"
  cp "$(command -v python3)" "$TMP/tools/jq"
  printf '#!/bin/sh\necho "\tlibmissing.so.1 => not found"\n' > "$TMP/shim/ldd"; chmod +x "$TMP/shim/ldd"
  deps_of "$TMP/shim:$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 9 ]
  printf '#!/bin/sh\nexit 1\n' > "$TMP/shim/ldd"
  deps_of "$TMP/shim:$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 9 ]
  chmod g+w "$TMP/tools/jq"
  deps_of "$TMP/tools:/usr/bin:/bin"
  [ "$status" -eq 9 ]
}

@test "a restored roster id is compared whole, so one id holding a line break never equals two declared ids" {
  needs_ns
  "$LIB" backup
  printf '[{"id":"lore\\nvesper"}]\n' > "$TMP/agents.json"
  policy '{"schemaVersion":1,"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "agents") | .result')" = fail ]
}

@test "a failed config validate fails the drill" {
  needs_ns
  "$LIB" backup
  flag validate-fail
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "config-validate") | .result')" = fail ]
}

@test "a failed restore fails the drill without booting a gateway" {
  needs_ns
  "$LIB" backup
  flag restore-fail
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[0].result')" = fail ]
  absent grep -q '^gateway' "$STUB_LOG"
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "a drill that cannot write its receipt fails" {
  needs_ns
  "$LIB" backup
  no_write drill-receipt.json
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$STATE/scratch")" ]
}

@test "the drill counts the expected sessions from the archive it restores, so a wrong receipt cannot make it fail or pass" {
  needs_ns
  "$LIB" backup
  jq '.lastOk.sessions = 99' "$STATE/backup-receipt.json" > "$TMP/r.json" && mv "$TMP/r.json" "$STATE/backup-receipt.json"
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill .last.sessions)" -eq 3 ]
}

@test "a valid archive whose manifest lists no agent database is a zero-session archive, not an unreadable one" {
  needs_ns
  flag zero-agents
  run "$LIB" backup
  [ "$status" -eq 0 ]
  [ "$(receipt .last.sessions)" -eq 0 ]
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill .last.sessions)" -eq 0 ]
}

@test "a drill whose sandbox stopped before finishing its checks fails" {
  needs_ns
  "$LIB" backup
  flag drop-done
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
}

@test "backup refuses a receipt or log path that is a link, before writing anything" {
  mkdir -p "$STATE"
  : > "$TMP/target"
  ln -s "$TMP/target" "$STATE/backup-receipt.json"
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ ! -s "$TMP/target" ]
  absent grep -q '^create' "$STUB_LOG"
}

@test "restore-drill --from restores that archive and compares with the count read from it" {
  needs_ns
  echo 5 > "$TMP/sessions"; "$LIB" backup
  first="$(archives)"
  echo 2 > "$TMP/sessions"; "$LIB" backup
  run "$LIB" restore-drill --from "$first"
  [ "$status" -eq 0 ]
  grep -q "^restore backup restore $first --target " "$STUB_LOG"
  absent grep -q "^restore backup restore $(archives | grep -v "$first") " "$STUB_LOG"
  [ "$(drill .last.sessions)" -eq 5 ]
  [ "$(drill .last.archive)" = "$(basename "$first")" ]
}

@test "an archive that shares a name and byte size with the receipt but not its content is counted from itself" {
  needs_ns
  "$LIB" backup # receipt: 3 sessions for this name and size
  name="$(basename "$(archives)")"
  mkdir "$TMP/other"
  echo 7 > "$TMP/sessions"
  "$LIB" backup
  mv "$(archives | grep -v "$name")" "$TMP/other/$name" # a 7-session archive carrying the first one's name
  # the receipt names this archive by the same name and the same byte size, as a detached copy would
  size="$(stat -c %s "$TMP/other/$name")"
  echo '{"schema":1,"last":null,"lastOk":{"archive":"'"$name"'","sessions":3,"bytes":'"$size"',"epoch":1}}' > "$STATE/backup-receipt.json"
  run "$LIB" restore-drill --from "$TMP/other/$name"
  [ "$status" -eq 0 ]
  [ "$(drill .last.sessions)" -eq 7 ]
}

@test "the drill with no staged archive says to run backup first" {
  needs_ns
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$output" == *"run dotfiles openclaw backup first"* ]]
}

@test "the drill compares the restored agents with the agents the declared policy keys, and skips with none" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill '.last.checks[] | select(.name == "agents") | .result')" = skip ]
  policy '{"schemaVersion":1,"agents":{"lore":{},"vesper":{"workspace":"/w"}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  [ "$(drill '.last.checks[] | select(.name == "agents") | .result')" = pass ]
  policy '{"schemaVersion":1,"agents":{"lore":{},"vesper":{},"prism":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"declared: lore prism vesper"* ]]
  echo '[{"id":"vesper"}]' > "$TMP/agents.json"
  policy '{"schemaVersion":1,"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
}

@test "an unreadable declared policy fails the drill instead of skipping the agents check" {
  needs_ns
  "$LIB" backup
  policy '{"schemaVersion":1,"agents":["lore","vesper"]}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"keyed by agent id"* ]]
  printf 'not json' > "$TMP/policy/policy.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  rm "$TMP/policy/policy.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"policy.json is missing"* ]]
}

@test "a policy with a schemaVersion other than 1, or none, fails the drill" {
  needs_ns
  "$LIB" backup
  policy '{"schemaVersion":2,"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"schemaVersion must be 1"* ]]
  policy '{"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
}

@test "a failed openclaw.policyDir settings read fails the drill instead of falling back to the default folder" {
  needs_ns
  "$LIB" backup
  unset OPENCLAW_POLICY_DIR
  mkdir -p "$TMP/bin" "$HOME/.config/dotfiles/openclaw"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/chezmoi"; chmod +x "$TMP/bin/chezmoi"
  # a valid policy at the default folder: with the old fallback this drill would pass
  printf '{"schemaVersion":1,"agents":{"lore":{},"vesper":{}}}\n' > "$HOME/.config/dotfiles/openclaw/policy.json"
  PATH="$TMP/bin:$PATH" run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"policyDir setting could not be read"* ]]
}

@test "a settings answer that is not one document with an absolute openclaw.policyDir fails the drill" {
  needs_ns
  "$LIB" backup
  unset OPENCLAW_POLICY_DIR
  mkdir -p "$TMP/bin" "$HOME/.config/dotfiles/openclaw"
  printf '{"schemaVersion":1,"agents":{"lore":{},"vesper":{}}}\n' > "$HOME/.config/dotfiles/openclaw/policy.json"
  # the merged policy command's contract: a relative folder, no folder, two documents and an empty answer are failures
  for answer in '{"openclaw":{"policyDir":"relative/dir"}}' '{"openclaw":{}}' '{"openclaw":{"policyDir":null}}' \
      '{"openclaw":{"policyDir":"/x"}}{"openclaw":{"policyDir":"/y"}}' ''; do
    printf '#!/bin/sh\nprintf %%s '"'"'%s'"'"'\n' "$answer" > "$TMP/bin/chezmoi"; chmod +x "$TMP/bin/chezmoi"
    PATH="$TMP/bin:$PATH" run "$LIB" restore-drill
    [ "$status" -eq 1 ]
    [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"policyDir setting could not be read"* ]]
  done
  printf '#!/bin/sh\nprintf %%s '"'"'{"openclaw":{"policyDir":"%s"}}'"'"'\n' "$HOME/.config/dotfiles/openclaw" > "$TMP/bin/chezmoi"
  PATH="$TMP/bin:$PATH" run "$LIB" restore-drill
  [ "$status" -eq 0 ]
}

@test "a policy with a key the policy command does not know, or a config that is not an object, fails the drill" {
  needs_ns
  "$LIB" backup
  policy '{"schemaVersion":1,"agent":{"lore":{}},"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"other than schemaVersion, config and agents"* ]]
  policy '{"schemaVersion":1,"config":[],"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"config must be an object"* ]]
}

@test "the active config inside the state asset is found through the manifest, and a config path the archive does not hold fails" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  # the fixture's manifest has no config asset: the config is found inside the state asset
  flag bad-config-path
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "restore") | .detail')" == *"active config /elsewhere/openclaw.json is not inside the restored archive"* ]]
}

@test "the gateway sees the restored state, and so each archived agent root, at its original path and not the live one" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  sandbox="$(grep '^bwrap .*/inner.sh' "$STUB_LOG")"
  [[ "$sandbox" == *"--bind $STATE/scratch/drill-"*"/restored/ocb/payload/state /var/lib/fixture/.openclaw "* ]]
  # a second mount of an agent root under the state would give the vendor two paths to one database
  [[ "$sandbox" != *" /var/lib/fixture/.openclaw/agents/"* ]]
  [[ "$sandbox" != *"--bind $HOME/.openclaw"* ]]
}

@test "an agent root the manifest names but the restore does not hold fails the drill before any gateway" {
  needs_ns
  flag missing-agent-root
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "restore") | .detail')" == *"agent root /var/lib/fixture/.openclaw/agents/ghost is not inside"* ]]
  absent grep -q '^gateway ' "$STUB_LOG"
}

@test "a sandbox that exits nonzero fails the drill even when it wrote its checks" {
  needs_ns
  "$LIB" backup
  flag sandbox-exit
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "readyz") | .detail')" == *"exit 3"* ]]
}

@test "an archive reply that is not one complete verified answer is not published" {
  for f in reply-two reply-no-path reply-text-verified; do
    rm -f "$TMP"/flag-reply-*
    flag "$f"
    run "$LIB" backup
    [ "$status" -eq 1 ]
    [ -z "$(archives)" ]
    [ "$(receipt .last.status)" = failed ]
  done
}

@test "an agent-root inventory that is not an array of agents with distinct absolute paths fails the drill before any gateway" {
  needs_ns
  for f in root-no-path root-dup root-dotdot root-not-array root-empty-object root-false; do
    rm -f "$TMP"/flag-root-* "$TMP"/flag-missing*
    rm -f "$STATE"/archives/*
    flag "$f"
    "$LIB" backup
    run "$LIB" restore-drill
    [ "$status" -eq 1 ]
    [[ "$(drill '.last.checks[] | select(.name == "restore") | .detail')" == *"agent roots are unreadable"* ]]
  done
  absent grep -q '^gateway ' "$STUB_LOG"
}

@test "a session count never follows a linked folder out of the restored tree" {
  mkdir -p "$TMP/t/ocb" "$TMP/outside"
  python3 -I -c 'import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("CREATE TABLE session_nodes (key TEXT)"); c.execute("INSERT INTO session_nodes VALUES (1)"); c.commit()' "$TMP/outside/openclaw-agent.sqlite"
  ln -s "$TMP/outside" "$TMP/t/ocb/agent"
  printf '{"assets":[],"sqliteSnapshots":[]}' > "$TMP/t/m.json"
  run bash -c 'source "$1"; agent_snapshot_members() { echo ocb/agent/openclaw-agent.sqlite; }; count_sessions_from "$2" "$3"' _ "$LIB" "$TMP/t" "$TMP/t/m.json"
  [ "$status" -eq 1 ]
}

@test "a timeout or port that is not a plain bounded whole number is refused whatever follows its first digit" {
  "$LIB" backup
  for v in 5x 1e3 007 -5 "5 6" 99999999; do
    OPENCLAW_DRILL_READY_TIMEOUT=$v run "$LIB" restore-drill; [ "$status" -eq 2 ]
    OPENCLAW_DRILL_RESTORE_TIMEOUT=$v run "$LIB" restore-drill; [ "$status" -eq 2 ]
  done
  for v in 0 00 70000 123456 8x; do
    OPENCLAW_DRILL_PORT=$v run "$LIB" restore-drill; [ "$status" -eq 2 ]
  done
  absent grep -q '^restore' "$STUB_LOG"
}

@test "an interrupt before the scratch folder exists does not claim one was deleted" {
  run bash -c 'source "$1"; CHILD=""; SCRATCH_NOW=""; drill_abort' _ "$LIB"
  [ "$status" -eq 130 ]
  [[ "$output" == *"no scratch folder was left"* ]]
  [[ "$output" != *"deleted"* ]]
}

@test "a roster answer of two documents, or a roster declared where the policy command refuses it, fails the drill" {
  needs_ns
  "$LIB" backup
  printf '[{"id":"vesper"},{"id":"lore"}]\n[{"id":"vesper"},{"id":"lore"}]\n' > "$TMP/agents.json"
  policy '{"schemaVersion":1,"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"unreadable"* ]]
  rm "$TMP/agents.json"
  policy '{"schemaVersion":1,"config":{"agents":{"entries":{"lore":{}}}},"agents":{"lore":{},"vesper":{}}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"not config.agents.entries or config.agents.list"* ]]
}

@test "agent roots that alias or nest fail the drill before any gateway" {
  needs_ns
  for f in root-nested root-slash; do
    rm -f "$TMP"/flag-root-* "$TMP"/flag-manifest-*; rm -f "$STATE"/archives/*
    flag "$f"
    "$LIB" backup
    run "$LIB" restore-drill
    [ "$status" -eq 1 ]
    [[ "$(drill '.last.checks[] | select(.name == "restore") | .detail')" =~ "overlap"|"unreadable" ]]
  done
  absent grep -q '^gateway ' "$STUB_LOG"
}

@test "a manifest of two documents is not a countable archive and is not published" {
  flag manifest-two-docs
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(archives)" ]
}

@test "an archive path that leaves the private staging folder is not published" {
  flag reply-outside
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(archives)" ]
}

@test "both session counts run inside the drill's sandbox, not on the host" {
  needs_ns
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  grep -q '^bwrap .* _count-archive ' "$TMP/calls.log"
  grep -q '^bwrap .* _count-restored ' "$TMP/calls.log"
}

@test "a launcher whose entry path only appears in a comment, or a package whose version is not a string, is an unreadable version on a host" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  export OPENCLAW_BACKUP_TARGET=distrobox
  mkdir -p "$TMP/a/node_modules/openclaw/dist"
  echo '{"name":"openclaw","version":"2026.12.10"}' > "$TMP/a/node_modules/openclaw/package.json"
  : > "$TMP/a/node_modules/openclaw/dist/entry.js"
  printf '#!/bin/sh\nexec node /elsewhere/main.js # %s/a/node_modules/openclaw/dist/entry.js\n' "$TMP" > "$OPENCLAW_BACKUP_CLI"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
  printf '#!/bin/sh\nexec node %s/a/node_modules/openclaw/dist/entry.js "$@" # fine\n' "$TMP" > "$OPENCLAW_BACKUP_CLI"
  run drift_rows
  [[ "$output" != *"could not be read"* ]]
  echo '{"name":"openclaw","version":["2026.12.10"]}' > "$TMP/a/node_modules/openclaw/package.json"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
}

@test "a zero restore timeout is refused instead of disabling the bound" {
  needs_ns
  "$LIB" backup
  OPENCLAW_DRILL_RESTORE_TIMEOUT=0 run "$LIB" restore-drill
  [ "$status" -eq 2 ]
  absent grep -q '^restore' "$STUB_LOG"
}

@test "an explicit empty roster is a declared roster, and null agents or an empty policy file are refused" {
  needs_ns
  "$LIB" backup
  policy '{"schemaVersion":1,"agents":{}}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ] # the restored roster is vesper and lore, the policy declares none
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"declared: "* ]]
  echo '[]' > "$TMP/agents.json"
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  policy '{"schemaVersion":1,"agents":null}'
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  : > "$TMP/policy/policy.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"exactly one JSON document"* ]]
}

@test "without OPENCLAW_DRILL_PORT the drill's gateway is on port 28789, never the live 18789" {
  needs_ns
  "$LIB" backup
  flag no-ready # the stand-in then listens on nothing, so this run cannot meet another fixture's listener
  env -u OPENCLAW_DRILL_PORT OPENCLAW_DRILL_READY_TIMEOUT=1 "$LIB" restore-drill || true
  [ "$(grep -c '^gateway gateway run --port 28789 --bind loopback$' "$STUB_LOG")" -eq 1 ]
}

@test "a restored session count that differs from the archive's own count fails the drill" {
  needs_ns
  "$LIB" backup
  flag restore-drops-sessions
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "sessions") | .result')" = fail ]
  [[ "$(drill '.last.checks[] | select(.name == "sessions") | .detail')" == *"restored 2, the archive says 3"* ]]
}

@test "an agent snapshot no asset covers fails the backup and the count instead of shrinking it" {
  flag unmapped-snapshot
  run "$LIB" backup
  [ "$status" -eq 1 ]
  [ -z "$(archives)" ]
  [[ "$(receipt .last.error)" == *"session count"* ]]
}

@test "an agent root inside the CLI runtime is refused, and the state folder is never mounted over it" {
  needs_ns
  flag root-in-runtime
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "restore") | .detail')" == *"lies inside the CLI runtime"* ]]
  rm "$TMP/flag-root-in-runtime"
  "$LIB" backup
  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  sandbox="$(grep '^bwrap .*/inner.sh' "$STUB_LOG")"
  # the state mount comes first and the runtime is mounted again after it, so the state never hides the runtime
  [[ "$sandbox" == *" /var/lib/fixture/.openclaw "*"--ro-bind-try $HOME/.openclaw/bin $HOME/.openclaw/bin"* ]]
  [[ "$sandbox" == *" /var/lib/fixture/.openclaw "*"--ro-bind-try $HOME/.openclaw/tools $HOME/.openclaw/tools"* ]]
}

# the stand-in's drill reads the diagnostic the drill records for the restore check
refused_restore() { # <message fragment>
  [ "$status" -eq 1 ]
  [[ "$(drill ".last.checks[] | select(.name == \"restore\") | .detail")" == *"$1"* ]] || { drill ".last.checks[]" >&2; false; }
  absent grep -q '^gateway ' "$STUB_LOG"
}

@test "a state folder the sandbox cannot safely mount is refused before any gateway" {
  needs_ns
  for where in "/tmp/fixture-state:cannot be mapped" "/var/lib/fixture/a/../b:cannot be mapped" "$HOME/.openclaw/tools/state:inside the CLI runtime" "$STATE/inner:inside the scratch or staging"; do
    echo "${where%%:*}" > "$TMP/flag-state-at"
    "$LIB" backup
    run "$LIB" restore-drill
    refused_restore "${where#*:}"
  done
}

@test "an agent database the counters read from another file than the gateway would open is refused before any gateway" {
  needs_ns
  flag snapshot-remapped
  "$LIB" backup
  run "$LIB" restore-drill
  refused_restore "is not the file the gateway would read"
}

@test "an agent database reached through a link between the mount and the file is refused before any gateway" {
  needs_ns
  flag snapshot-linked-parent
  "$LIB" backup
  run "$LIB" restore-drill
  refused_restore "is not the file the gateway would read"
}

@test "an agent root that maps to another restored folder than the state holds, or contains the state folder, is refused" {
  needs_ns
  flag root-remapped
  "$LIB" backup
  run "$LIB" restore-drill
  refused_restore "maps to a different restored folder"
  rm "$TMP/flag-root-remapped"; flag root-around-state
  "$LIB" backup
  run "$LIB" restore-drill
  refused_restore "contains the state folder"
}

@test "existing receipt, lock or log paths that are not plain files of ours with one link are refused before anything is opened" {
  mkdir -p "$STATE"
  mkfifo "$STATE/lock"
  run timeout 10 "$LIB" backup
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a plain file of yours with one link"* ]]
  rm "$STATE/lock"
  : > "$TMP/other"; ln "$TMP/other" "$STATE/last-backup.log"
  run timeout 10 "$LIB" backup
  [ "$status" -eq 1 ]
  [ ! -s "$TMP/other" ]
  absent grep -q '^create' "$STUB_LOG"
}

@test "a whitespace-only or multi-document policy, or a failed agent list that printed [], fails the drill" {
  needs_ns
  "$LIB" backup
  mkdir -p "$TMP/policy"
  printf '  \n\n' > "$TMP/policy/policy.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  printf '{"schemaVersion":1}\n{"schemaVersion":1}\n' > "$TMP/policy/policy.json"
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"exactly one JSON document"* ]]
  policy '{"schemaVersion":1,"agents":{}}'
  flag agents-fail-empty
  run "$LIB" restore-drill
  [ "$status" -eq 1 ]
  [[ "$(drill '.last.checks[] | select(.name == "agents") | .detail')" == *"agents list failed"* ]]
}

@test "every spelling of a zero timeout is refused" {
  needs_ns
  "$LIB" backup
  for z in 0 00 000; do
    OPENCLAW_DRILL_RESTORE_TIMEOUT=$z run "$LIB" restore-drill; [ "$status" -eq 2 ]
    OPENCLAW_DRILL_READY_TIMEOUT=$z run "$LIB" restore-drill; [ "$status" -eq 2 ]
  done
  absent grep -q '^restore' "$STUB_LOG"
}

@test "two drills at once cannot answer each other's readiness: each sandbox has its own loopback" {
  needs_ns
  # a listener on the same port in another network namespace, as a second fixture would have
  python3 -I -c 'import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()' "$PORT" &
  other=$!
  # positive control: the competing listener really answers /readyz with 200 outside the drill's sandbox, so a drill that
  # fails readiness is not failing only because the listener never came up
  for _ in $(seq 1 50); do
    timeout 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$1 && printf "GET /readyz HTTP/1.0\r\n\r\n" >&3 && IFS= read -r line <&3 && case "$line" in *" 200"*) exit 0 ;; *) exit 1 ;; esac' _ "$PORT" 2>/dev/null && break
    sleep 0.1
  done
  timeout 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$1 && printf "GET /readyz HTTP/1.0\r\n\r\n" >&3 && IFS= read -r line <&3 && case "$line" in *" 200"*) exit 0 ;; *) exit 1 ;; esac' _ "$PORT"
  "$LIB" backup
  flag no-ready
  OPENCLAW_DRILL_READY_TIMEOUT=2 run "$LIB" restore-drill
  kill "$other"
  [ "$status" -eq 1 ]
  [ "$(drill '.last.checks[] | select(.name == "readyz") | .result')" = fail ]
}

# ---- the scratch guard -------------------------------------------------------------------------------------------

guard() { # <path> : run rm_scratch on it
  bash -c 'source "$1"; SCRATCH_ROOT="$2"; rm_scratch "$3"' _ "$LIB" "${GUARD_ROOT:-$TMP/root}" "$1"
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

@test "the scratch guard refuses a scratch root that is reached through a link" {
  mkdir -p "$TMP/real"
  mkdir "$TMP/real/drill-20261220-120000-abcdef"; : > "$TMP/real/drill-20261220-120000-abcdef/.dotfiles-openclaw-scratch"
  ln -s "$TMP/real" "$TMP/linkroot"
  GUARD_ROOT="$TMP/linkroot" run guard "$TMP/linkroot/drill-20261220-120000-abcdef"
  [ "$status" -ne 0 ]
  [ -d "$TMP/real/drill-20261220-120000-abcdef" ]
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

@test "drift is silent without an OpenClaw config on the machine, and follows OPENCLAW_CONFIG_PATH" {
  rm "$HOME/.openclaw/openclaw.json"
  run drift_rows
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  echo '{}' > "$TMP/elsewhere.json"
  OPENCLAW_CONFIG_PATH="$TMP/elsewhere.json" run drift_rows
  [[ "$output" == "openclaw-backup"$'\t'"no verified archive yet"* ]]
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
  [[ "$output" == "openclaw-restore-drill"$'\t'"no passing drill since OpenClaw changed from 2026.11.2 to 2026.12.10"* ]]
}

@test "drift never takes an unreadable OpenClaw version for an unchanged one" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  flag version-fails
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
}

@test "a version answer with two different versions is an unreadable version" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  flag version-two
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
}

@test "a launcher with two different exec targets is an unreadable version on a host" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  export OPENCLAW_BACKUP_TARGET=distrobox
  for d in a b; do
    mkdir -p "$TMP/$d/node_modules/openclaw/dist"
    echo '{"name":"openclaw","version":"2026.12.10"}' > "$TMP/$d/node_modules/openclaw/package.json"
    : > "$TMP/$d/node_modules/openclaw/dist/entry.js"
  done
  printf '#!/bin/sh\nexec node %s/a/node_modules/openclaw/dist/entry.js "$@"\nexec node %s/b/node_modules/openclaw/dist/entry.js "$@"\n' "$TMP" "$TMP" > "$OPENCLAW_BACKUP_CLI"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
}

@test "drift on a box machine's host reads the version without starting the box or the CLI" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  export OPENCLAW_BACKUP_TARGET=distrobox # and no container marker: this is the host
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
  pkg="$HOME/.openclaw/tools/node-v24/lib/node_modules/openclaw"
  old="$HOME/.openclaw/tools/node-v23/lib/node_modules/openclaw"
  mkdir -p "$pkg/dist" "$old/dist"
  : > "$pkg/dist/entry.js"; : > "$old/dist/entry.js"
  echo '{"name":"openclaw","version":"2025.1.1"}' > "$old/package.json" # a leftover runtime, not the active one
  # an inactive reference (a comment) comes first; only the exec line names what runs
  { echo "# exec node $old/dist/entry.js"; echo "exec node $pkg/dist/entry.js \"\$@\""; } >> "$HOME/.openclaw/bin/openclaw"
  echo '{"name":"openclaw","version":"2026.12.10"}' > "$pkg/package.json"
  run drift_rows
  [ -z "$output" ]
  echo '{"name":"openclaw","version":"2026.12.11"}' > "$pkg/package.json"
  run drift_rows
  [[ "$output" == *"changed from 2026.12.10 to 2026.12.11"* ]]
  echo '{"name":"not-openclaw","version":"2026.12.11"}' > "$pkg/package.json"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
  echo '{"name":"openclaw","version":"2026.12.11"}' > "$pkg/package.json"; rm "$pkg/dist/entry.js"
  run drift_rows
  [[ "$output" == "openclaw-restore-drill"$'\t'"the OpenClaw version could not be read"* ]]
  absent grep -q '^version' "$STUB_LOG"
}

@test "a failed drill alone does not clear or raise the drill row while a recent pass stands" {
  write_receipts $((1 * HOUR)) $((1 * DAY)) "OpenClaw 2026.12.10 (stub)"
  jq '.last = {status:"fail", epoch: 1766399000}' "$STATE/drill-receipt.json" > "$TMP/r" && mv "$TMP/r" "$STATE/drill-receipt.json"
  run drift_rows
  [ -z "$output" ]
}

# ---- the command -------------------------------------------------------------------------------------------------

@test "dotfiles openclaw routes backup and restore-drill here and check and apply to the policy script" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  mkdir -p "$TMP/core/lib" "$TMP/core/bin"
  cp "$LIB" "$TMP/core/lib/"; cp "$REPO/lib/toml-set.sh" "$TMP/core/lib/"
  export DOTFILES_EXT_CORE_DIR="$TMP/core"
  run "$REPO/home/dot_local/bin/executable_dotfiles" openclaw backup
  [ "$status" -eq 0 ]
  [ "$(archives | wc -l)" -eq 1 ]
  run "$REPO/home/dot_local/bin/executable_dotfiles" openclaw check
  [ "$status" -eq 2 ]
  printf '#!/bin/sh\necho "policy script: $*"\n' > "$TMP/core/lib/openclaw.sh"; chmod +x "$TMP/core/lib/openclaw.sh"
  # stdout alone: core's copy also prints its deprecation line on stderr, which tests/dotfiles.bats owns
  run --separate-stderr "$REPO/home/dot_local/bin/executable_dotfiles" openclaw apply --roles
  [ "$status" -eq 0 ]
  [ "$output" = "policy script: apply --roles" ]
  needs_ns # only the drill does, so a runner without namespaces still checks the routes above
  run "$REPO/home/dot_local/bin/executable_dotfiles" openclaw restore-drill --from "$(archives)"
  [ "$status" -eq 0 ]
  [ "$(drill .last.status)" = pass ] # the stand-in policy script exits 0 too, but writes no receipt
}

@test "the no-call assertion passes only on grep's no-match status" {
  printf 'create a\n' > "$TMP/log"
  run absent grep -q '^restore' "$TMP/log"
  [ "$status" -eq 0 ]
  run absent grep -q '^create' "$TMP/log"
  [ "$status" -ne 0 ]
  run absent grep -q '^restore' "$TMP/no-such-log"
  [ "$status" -ne 0 ]
}

# The proof's session listing needs the call and the parse to both succeed (the real proof's listing of the pinned CLI).
sessions_json() { # <exit status> <keys...>
  local rc="$1"; shift
  local items="" k n=0
  for k in "$@"; do items="$items${items:+,}{\"key\":\"agent:proofa:$k\"}"; n=$((n + 1)); done
  printf '#!/usr/bin/env bash\necho '"'"'{"count":%s,"totalCount":%s,"hasMore":false,"sessions":[%s]}'"'"'\nexit %s\n' "$n" "$n" "$items" "$rc" > "$TMP/fake-cli"
  chmod +x "$TMP/fake-cli"
}
list_check() { bash -c 'source "$1"; sessions_listed 4 "$2"' _ "$BATS_TEST_DIRNAME/fixtures/openclaw-session-list.bash" "$TMP/fake-cli"; }

@test "the session listing accepts one successful typed list of exactly the four known sessions" {
  sessions_json 0 proof-session-1 proof-session-2 proof-session-3 proof-session-4
  run list_check
  [ "$status" -eq 0 ]
}

@test "the session listing rejects a well-formed list from a failed call, a duplicate and a missing session" {
  sessions_json 3 proof-session-1 proof-session-2 proof-session-3 proof-session-4
  run list_check
  [ "$status" -ne 0 ]
  sessions_json 0 proof-session-1 proof-session-2 proof-session-3 proof-session-3
  run list_check
  [ "$status" -ne 0 ]
  sessions_json 0 proof-session-1 proof-session-2 proof-session-3
  run list_check
  [ "$status" -ne 0 ]
}

kept_probes() { # <log path> : run keep_probe_lines on it with the scratch folder $TMP/sc
  : > "$STATE/last-drill.log"
  OPENCLAW_DRILL_KEEP_PROBES=1 bash -c 'source "$1"; STATE="$2"; SCRATCH_NOW="$3"; keep_probe_lines "$4"' _ "$LIB" "$STATE" "$TMP/sc" "$1"
}

@test "probe lines are read only from a regular log inside the scratch folder, never from a link or a pipe" {
  mkdir -p "$STATE" "$TMP/sc/out" "$TMP/elsewhere"
  printf 'probe gateway-run canary denied\n' > "$TMP/sc/out/gateway.log"
  printf 'probe gateway-run canary denied\n' > "$TMP/elsewhere/gateway.log"
  kept_probes "$TMP/sc/out/gateway.log"
  [ "$(cat "$STATE/last-drill.log")" = "probe gateway-run canary denied" ]
  kept_probes "$TMP/elsewhere/gateway.log"
  [ ! -s "$STATE/last-drill.log" ]
  ln -s "$TMP/elsewhere/gateway.log" "$TMP/sc/out/link.log"
  kept_probes "$TMP/sc/out/link.log"
  [ ! -s "$STATE/last-drill.log" ]
  mkfifo "$TMP/sc/out/pipe.log"
  start=$SECONDS
  run timeout 20 bash -c 'source "$1"; STATE="$2"; SCRATCH_NOW="$3"; OPENCLAW_DRILL_KEEP_PROBES=1 keep_probe_lines "$4"' _ "$LIB" "$STATE" "$TMP/sc" "$TMP/sc/out/pipe.log"
  [ "$status" -eq 0 ]
  [ $((SECONDS - start)) -lt 3 ]   # a pipe is skipped at once, not read until the 5 s bound
  [ ! -s "$STATE/last-drill.log" ]
}
