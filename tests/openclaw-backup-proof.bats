#!/usr/bin/env bats
# Disposable proof for dotfiles openclaw backup / restore-drill on the pinned OpenClaw runtime and real bubblewrap.
# Out of the CI gate (machine tag) and out of every default run. It runs only with OPENCLAW_PROOF=1, and then every
# missing prerequisite is a failure, never a skip that could read as a pass.
#
# Required, all explicit (nothing defaults to the workstation install, credentials or home):
#   OPENCLAW_PROOF_CLI      the disposable runtime's launcher, laid out as <runtime>/bin/openclaw and <runtime>/tools
#   OPENCLAW_PROOF_VERSION  the exact release it must report (the pinned 2026.12.10 unless told otherwise)
#   OPENCLAW_PROOF_ROOT     an absolute, empty-or-absent folder NOT under /tmp, /run or /var/tmp (the product refuses
#                           manifest agent-root mounts there); the profile, backup folder and scratch live inside it
#   OPENCLAW_PROOF_OUT      where the exact-head receipts are kept
# Every step that runs the vendor CLI runs with a cleaned environment (no inherited credentials, sockets or home); the
# profile setup runs inside the product's own sandbox. Probes use files and listeners this test makes itself.
#
# Scenarios registered for the real runtime (the stand-in scenarios in openclaw-backup.bats do not cover them):
#   1. real archive creation, restore into the sandbox, boot, readiness, roster and session count, cleanup
#   2. the product sandbox denies a synthetic canary file and a synthetic host listener, with positive controls
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"

need() { [ -n "${!1:-}" ] || { echo "OPENCLAW_PROOF=1 but $1 is not set: $2" >&2; return 1; }; }

setup() {
  [ "${OPENCLAW_PROOF:-}" = 1 ] || skip "set OPENCLAW_PROOF=1 to run the disposable proof"
  need OPENCLAW_PROOF_CLI "the disposable runtime's launcher" || return 1
  need OPENCLAW_PROOF_VERSION "the exact release to prove" || return 1
  need OPENCLAW_PROOF_ROOT "an absolute folder outside /tmp" || return 1
  need OPENCLAW_PROOF_OUT "where to keep the receipts" || return 1
  [ "$(uname -s)" = Linux ] || { echo "the proof needs Linux" >&2; return 1; }
  for tool in bwrap jq sqlite3 python3 flock; do command -v "$tool" >/dev/null 2>&1 || { echo "missing $tool" >&2; return 1; }; done
  case "$OPENCLAW_PROOF_ROOT" in /tmp|/tmp/*|/run|/run/*|/var/tmp|/var/tmp/*|/dev/*|/proc/*|/sys/*) echo "OPENCLAW_PROOF_ROOT must not be under /tmp, /run or /var/tmp" >&2; return 1 ;; /?*) ;; *) echo "OPENCLAW_PROOF_ROOT must be absolute" >&2; return 1 ;; esac
  [ ! -e "$OPENCLAW_PROOF_ROOT" ] || [ -z "$(ls -A "$OPENCLAW_PROOF_ROOT")" ] || { echo "$OPENCLAW_PROOF_ROOT is not empty" >&2; return 1; }
  # the runtime must be a separate copy: its launcher may not live under the workstation's own install
  CLI="$(realpath -- "$OPENCLAW_PROOF_CLI")"
  [ -x "$CLI" ] || { echo "$CLI is not executable" >&2; return 1; }
  case "$CLI" in "$HOME"/.openclaw/*) echo "OPENCLAW_PROOF_CLI points into the workstation install" >&2; return 1 ;; esac
  RUNTIME="$(dirname "$(dirname "$CLI")")"
  [ -d "$RUNTIME/tools" ] || { echo "$RUNTIME has no tools folder next to bin" >&2; return 1; }
  got="$(env -i PATH=/usr/bin:/bin HOME=/nonexistent "$CLI" --version 2>&1)"
  [[ "$got" == *"$OPENCLAW_PROOF_VERSION"* ]] || { echo "runtime reports '$got', not $OPENCLAW_PROOF_VERSION" >&2; return 1; }
  mkdir -p "$OPENCLAW_PROOF_ROOT" "$OPENCLAW_PROOF_OUT"
  ROOT="$(realpath -- "$OPENCLAW_PROOF_ROOT")"
  PROOF_HOME="$ROOT/home"; PROOF_STATE="$PROOF_HOME/.openclaw"
  mkdir -p "$PROOF_HOME" "$ROOT/policy"
  HEAD="$(git -C "$REPO" rev-parse HEAD)"
  # a clean environment for every product command: no inherited credentials, sockets, XDG or OPENCLAW_ settings
  PRODUCT_ENV=(env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$PROOF_HOME" OPENCLAW_STATE_DIR="$PROOF_STATE"
    OPENCLAW_CONFIG_PATH="$PROOF_STATE/openclaw.json" OPENCLAW_BACKUP_CLI="$CLI" OPENCLAW_BACKUP_TARGET=host
    OPENCLAW_BACKUP_STATE="$ROOT/backup-state" OPENCLAW_POLICY_DIR="$ROOT/policy" OPENCLAW_DRILL_PORT=38789
    OPENCLAW_DRILL_READY_TIMEOUT=180)
}

teardown() {
  [ -z "${ROOT:-}" ] || { pkill -f "$ROOT" 2>/dev/null || true; rm -rf "$ROOT"; }
}

# Run a command inside the product's own sandbox (the same mounts, offline namespace and cleaned environment the
# drill uses), with the proof root writable.
in_product_sandbox() {
  env -i PATH=/usr/bin:/bin HOME="$PROOF_HOME" OPENCLAW_BACKUP_CLI="$CLI" OPENCLAW_BACKUP_TARGET=host \
    OPENCLAW_BACKUP_STATE="$ROOT/backup-state" ROOT_DIR="${SANDBOX_BIND:-$ROOT}" bash -c '
      source "$1"; shift
      sandbox_base "$(dirname "$(dirname "$CLI")")"
      exec "${BW[@]}" --bind "$ROOT_DIR" "$ROOT_DIR" --setenv PATH "$SANDBOX_PATH" "$@"' _ "$LIB" "$@"
}

# Known valid sessions: fill every NOT NULL column without a default of the real table, so the vendor's own schema
# decides what a valid row is.
seed_sessions() { # <agent db> <n>
  local db="$1" n="$2" cols vals i col type
  cols="" ; vals=""
  while IFS='|' read -r col type; do
    cols="$cols${cols:+,}$col"
    case "$type" in *INT*|*int*) vals="$vals${vals:+,}'\$i'" ;; *) vals="$vals${vals:+,}'s-\$i'" ;; esac
  done < <(sqlite3 "$db" "SELECT name, type FROM pragma_table_info('session_nodes') WHERE \"notnull\" = 1 AND dflt_value IS NULL AND pk = 0")
  [ -n "$cols" ] || { sqlite3 "$db" "SELECT 1 FROM session_nodes LIMIT 1" >/dev/null 2>&1 || return 1; }
  for i in $(seq 1 "$n"); do
    if [ -n "$cols" ]; then sqlite3 "$db" "INSERT INTO session_nodes ($cols) VALUES ($(eval "echo \"$vals\""))" || return 1
    else sqlite3 "$db" "INSERT INTO session_nodes DEFAULT VALUES" || return 1; fi
  done
}

# bats test_tags=machine
@test "real CLI and real bubblewrap: backup, restore and boot a synthetic profile" {
  # setup runs inside the product sandbox: offline, with none of the workstation's home, sockets or credentials
  sbx_env=(--setenv HOME "$PROOF_HOME" --setenv OPENCLAW_STATE_DIR "$PROOF_STATE" --setenv OPENCLAW_CONFIG_PATH "$PROOF_STATE/openclaw.json")
  run in_product_sandbox "${sbx_env[@]}" "$CLI" setup --baseline
  [ "$status" -eq 0 ]
  for a in proofa proofb; do
    run in_product_sandbox "${sbx_env[@]}" "$CLI" agents add "$a" --workspace "$ROOT/ws-$a" --non-interactive
    [ "$status" -eq 0 ]
  done
  db="$(find "$PROOF_STATE/agents/proofa" -name openclaw-agent.sqlite | head -n 1)"
  [ -n "$db" ] || { echo "the vendor created no agent database to seed" >&2; false; }
  seed_sessions "$db" 4
  printf '{"schemaVersion":1,"agents":{"proofa":{},"proofb":{}}}\n' > "$ROOT/policy/policy.json"

  run "${PRODUCT_ENV[@]}" "$LIB" backup
  [ "$status" -eq 0 ]
  b="$ROOT/backup-state/backup-receipt.json"
  [ "$(jq -r .last.verify "$b")" = ok ]
  [ "$(jq -r .last.sessions "$b")" -eq 4 ]
  [ "$(find "$ROOT/backup-state/archives" -name '*-openclaw-backup.tar.gz' | wc -l)" -eq 1 ]

  run "${PRODUCT_ENV[@]}" "$LIB" restore-drill
  d="$ROOT/backup-state/drill-receipt.json"
  cp "$b" "$OPENCLAW_PROOF_OUT/backup-receipt-$HEAD.json"; cp "$d" "$OPENCLAW_PROOF_OUT/drill-receipt-$HEAD.json"
  [ "$status" -eq 0 ]
  [ "$(jq -r .last.status "$d")" = pass ]
  for c in restore sessions readyz config-validate agents cleanup; do
    [ "$(jq -r --arg c "$c" '.last.checks[] | select(.name == $c) | .result' "$d")" = pass ]
  done
  [ "$(jq -r .last.sessions "$d")" -eq 4 ]
  [ -z "$(ls -A "$ROOT/backup-state/scratch")" ]
}

# bats test_tags=machine
@test "the product sandbox denies a synthetic canary file and a synthetic host listener, with positive controls" {
  mkdir -p "$ROOT/bound" "$ROOT/canary" && echo canary > "$ROOT/canary/file"   # a file of the proof's own, outside every bound path
  # a synthetic host listener the test owns
  lport=39871
  python3 -I -c 'import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5)
while True: s.accept()[0].close()' "$lport" &
  listener=$!
  sleep 1
  # control: the same probes succeed outside the sandbox
  [ -e "$ROOT/canary/file" ]
  timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$lport"
  probe="[ -e /usr/bin/env ] && echo started-ok; test -e '$ROOT/canary/file' && echo canary-visible; timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$lport' 2>/dev/null && echo listener-reachable; echo probes-done"
  SANDBOX_BIND="$ROOT/bound" run in_product_sandbox /usr/bin/bash -c "$probe"
  kill "$listener" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [[ "$output" == *started-ok* ]]            # it started and could read an allowed path
  [[ "$output" == *probes-done* ]]           # the probes ran to the end
  [[ "$output" != *canary-visible* ]]
  [[ "$output" != *listener-reachable* ]]
}
