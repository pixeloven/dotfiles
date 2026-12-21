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
# No vendor command runs on the host. Every one (version check, profile setup, backup, drill) runs inside an outer
# disposable bubblewrap boundary: cleaned environment, a home inside OPENCLAW_PROOF_ROOT, the system read-only, only the
# proof root writable and no network, except the isolation scenario, whose outer boundary shares the host network so
# that a synthetic host listener is reachable unless the product's own sandbox blocks it. The product's drill then
# nests its own sandbox inside. Nothing here has been run; a nested sandbox that cannot start fails the proof.
#
# Scenarios registered for the real runtime (the stand-in scenarios in openclaw-backup.bats do not cover them):
#   1. real archive creation, restore into the sandbox, boot, readiness, roster and session count, cleanup
#   2. denial of a synthetic canary file and a synthetic host listener, observed from inside the product's real
#      restore and gateway invocations (a probing launcher stands in for the vendor's launcher in the disposable
#      runtime; it checks positive controls first, and refuses to hand over to the vendor if anything is wrong)
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"

need() { [ -n "${!1:-}" ] || { echo "OPENCLAW_PROOF=1 but $1 is not set: $2" >&2; return 1; }; }

SYSTEM_BINDS=(/usr /bin /sbin /lib /lib64 /etc/passwd /etc/group /etc/nsswitch.conf /etc/ld.so.cache /etc/ld.so.conf /etc/ld.so.conf.d /etc/ssl /etc/pki /etc/localtime /etc/alternatives)

# The outer boundary: <net: off|host> then the command. The runtime and this repository are read-only, the proof root is
# the only writable place, and the environment holds only what is passed here.
outer() {
  local net="$1" p; shift
  local bw=(bwrap --unshare-all --die-with-parent --new-session --clearenv --dev /dev --proc /proc --tmpfs /tmp)
  [ "$net" = host ] && bw+=(--share-net)
  for p in "${SYSTEM_BINDS[@]}"; do bw+=(--ro-bind-try "$p" "$p"); done
  bw+=(--ro-bind "$RUNTIME/bin" "$RUNTIME/bin" --ro-bind "$RUNTIME/tools" "$RUNTIME/tools" --ro-bind "$REPO" "$REPO" --bind "$ROOT" "$ROOT"
    --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv HOME "$PROOF_HOME" --setenv OPENCLAW_STATE_DIR "$PROOF_STATE"
    --setenv OPENCLAW_CONFIG_PATH "$PROOF_STATE/openclaw.json" --setenv OPENCLAW_BACKUP_CLI "$CLI" --setenv OPENCLAW_BACKUP_TARGET host
    --setenv OPENCLAW_BACKUP_STATE "$ROOT/backup-state" --setenv OPENCLAW_POLICY_DIR "$ROOT/policy"
    --setenv OPENCLAW_DRILL_PORT 38789 --setenv OPENCLAW_DRILL_READY_TIMEOUT 180)
  "${bw[@]}" "$@"
}

setup() {
  [ "${OPENCLAW_PROOF:-}" = 1 ] || skip "set OPENCLAW_PROOF=1 to run the disposable proof"
  need OPENCLAW_PROOF_CLI "the disposable runtime's launcher" || return 1
  need OPENCLAW_PROOF_VERSION "the exact release to prove" || return 1
  need OPENCLAW_PROOF_ROOT "an absolute folder outside /tmp" || return 1
  need OPENCLAW_PROOF_OUT "where to keep the receipts" || return 1
  [ "$(uname -s)" = Linux ] || { echo "the proof needs Linux" >&2; return 1; }
  for tool in bwrap jq sqlite3 python3 flock git; do command -v "$tool" >/dev/null 2>&1 || { echo "missing $tool" >&2; return 1; }; done
  [[ "$OPENCLAW_PROOF_VERSION" =~ ^[0-9]{4}\.[0-9]+\.[0-9]+$ ]] || { echo "OPENCLAW_PROOF_VERSION must be one release such as 2026.12.10" >&2; return 1; }
  case "$OPENCLAW_PROOF_ROOT" in /tmp|/tmp/*|/run|/run/*|/var/tmp|/var/tmp/*|/dev/*|/proc/*|/sys/*) echo "OPENCLAW_PROOF_ROOT must not be under /tmp, /run or /var/tmp" >&2; return 1 ;; /?*) ;; *) echo "OPENCLAW_PROOF_ROOT must be absolute" >&2; return 1 ;; esac
  [ ! -e "$OPENCLAW_PROOF_ROOT" ] || [ -z "$(ls -A "$OPENCLAW_PROOF_ROOT")" ] || { echo "$OPENCLAW_PROOF_ROOT is not empty" >&2; return 1; }
  # the runtime must be a separate copy: its launcher may not live under the workstation's own install
  CLI="$(realpath -- "$OPENCLAW_PROOF_CLI")"
  [ -x "$CLI" ] || { echo "$CLI is not executable" >&2; return 1; }
  case "$CLI" in "$HOME"/.openclaw/*) echo "OPENCLAW_PROOF_CLI points into the workstation install" >&2; return 1 ;; esac
  RUNTIME="$(dirname "$(dirname "$CLI")")"
  [ "$CLI" = "$RUNTIME/bin/openclaw" ] || { echo "the launcher must be <runtime>/bin/openclaw" >&2; return 1; }
  [ -d "$RUNTIME/tools" ] || { echo "$RUNTIME has no tools folder next to bin" >&2; return 1; }
  mkdir -p "$OPENCLAW_PROOF_ROOT" "$OPENCLAW_PROOF_OUT"
  ROOT="$(realpath -- "$OPENCLAW_PROOF_ROOT")"
  PROOF_HOME="$ROOT/home"; PROOF_STATE="$PROOF_HOME/.openclaw"
  mkdir -p "$PROOF_HOME" "$ROOT/policy"
  REPO="$(realpath -- "$REPO")"; LIB="$REPO/lib/openclaw-backup.sh"
  HEAD="$(git -C "$REPO" rev-parse HEAD)"
  WRAPPED=""; LISTENER=""
  # the exact release, asked of the vendor only inside the boundary; one distinct release string, equal to the pinned one
  got="$(outer off "$CLI" --version 2>&1)" || { echo "the runtime's --version failed: $got" >&2; return 1; }
  seen="$(grep -oE '[0-9]{4}\.[0-9]+\.[0-9]+' <<<"$got" | sort -u)"
  [ "$seen" = "$OPENCLAW_PROOF_VERSION" ] || { echo "runtime reports '$got', not exactly $OPENCLAW_PROOF_VERSION" >&2; return 1; }
}

teardown() {
  [ -z "${LISTENER:-}" ] || kill "$LISTENER" 2>/dev/null || true
  [ -z "${WRAPPED:-}" ] || mv -f "$RUNTIME/bin/openclaw.real" "$RUNTIME/bin/openclaw" 2>/dev/null || true
  [ -z "${ROOT:-}" ] || rm -rf "$ROOT"
}

# Known valid sessions in the vendor's own table: every NOT NULL column without a default gets an explicit value of its
# declared type, so the vendor's schema decides what a valid row is. A table that cannot be populated this way, or
# whose count afterwards is not what was inserted, fails the proof; there is no insert of default values only.
seed_sessions() { # <agent db> <n>
  local db="$1" n="$2" cols="" col type i row got
  local -a types=()
  while IFS='|' read -r col type; do cols="$cols${cols:+,}$col"; types+=("$type"); done \
    < <(sqlite3 "$db" "SELECT name, type FROM pragma_table_info('session_nodes') WHERE \"notnull\" = 1 AND dflt_value IS NULL AND pk = 0")
  [ -n "$cols" ] || { echo "session_nodes has no required column to fill; the fixture cannot make populated rows" >&2; return 1; }
  for i in $(seq 1 "$n"); do
    row=""
    for type in "${types[@]}"; do
      case "$type" in *[Ii][Nn][Tt]*) row="$row${row:+,}$i" ;; *) row="$row${row:+,}'proof-$i'" ;; esac
    done
    sqlite3 "$db" "INSERT INTO session_nodes ($cols) VALUES ($row)" || return 1
  done
  got="$(sqlite3 "$db" "SELECT count(*) FROM session_nodes")"
  [ "$got" -eq "$n" ] || { echo "seeded $n sessions but the table holds $got" >&2; return 1; }
}

make_profile() { # a synthetic two-agent profile with 4 sessions, made by the vendor's own commands inside the boundary
  local a
  run outer off "$CLI" setup --baseline
  [ "$status" -eq 0 ]
  for a in proofa proofb; do
    run outer off "$CLI" agents add "$a" --workspace "$ROOT/ws-$a" --non-interactive
    [ "$status" -eq 0 ]
  done
  db="$(find "$PROOF_STATE/agents/proofa" -name openclaw-agent.sqlite | head -n 1)"
  [ -n "$db" ] || { echo "the vendor created no agent database to seed" >&2; false; }
  seed_sessions "$db" 4
  printf '{"schemaVersion":1,"agents":{"proofa":{},"proofb":{}}}\n' > "$ROOT/policy/policy.json"
}

assert_drill_passed() {
  d="$ROOT/backup-state/drill-receipt.json"
  cp "$ROOT/backup-state/backup-receipt.json" "$OPENCLAW_PROOF_OUT/backup-receipt-$HEAD.json"; cp "$d" "$OPENCLAW_PROOF_OUT/drill-receipt-$HEAD.json"
  [ "$(jq -r .last.status "$d")" = pass ]
  for c in restore sessions readyz config-validate agents cleanup; do
    [ "$(jq -r --arg c "$c" '.last.checks[] | select(.name == $c) | .result' "$d")" = pass ]
  done
  [ "$(jq -r .last.sessions "$d")" -eq 4 ]
  [ -z "$(ls -A "$ROOT/backup-state/scratch")" ]
}

# bats test_tags=machine
@test "pinned disposable runtime: backup, restore and boot a synthetic profile, round trip" {
  make_profile
  run outer off "$LIB" backup
  [ "$status" -eq 0 ]
  b="$ROOT/backup-state/backup-receipt.json"
  [ "$(jq -r .last.verify "$b")" = ok ]
  [ "$(jq -r .last.sessions "$b")" -eq 4 ]
  [ "$(find "$ROOT/backup-state/archives" -name '*-openclaw-backup.tar.gz' | wc -l)" -eq 1 ]
  run outer off "$LIB" restore-drill
  [ "$status" -eq 0 ]
  assert_drill_passed
}

# bats test_tags=machine
@test "the real restore and gateway invocations deny a synthetic canary file and host listener, with positive controls" {
  make_profile
  run outer off "$LIB" backup
  [ "$status" -eq 0 ]
  mkdir -p "$ROOT/canary" && echo canary > "$ROOT/canary/file"   # the proof's own file, outside every path the product binds
  lport=39871
  python3 -I -c 'import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5)
while True: s.accept()[0].close()' "$lport" &
  LISTENER=$!
  sleep 1
  # the controls outside the product's sandbox: the canary is there and the listener answers
  [ -e "$ROOT/canary/file" ]
  timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$lport"
  # The probing launcher: in front of the vendor's launcher, it probes from inside whatever sandbox the product started
  # it in, for the two invocations the drill makes there (backup restore, gateway run), and refuses to hand over when a
  # control fails or a denial does not hold. The vendor's launcher stays beside it, unchanged.
  mv "$RUNTIME/bin/openclaw" "$RUNTIME/bin/openclaw.real"; WRAPPED=1
  cat > "$RUNTIME/bin/openclaw" <<WRAP
#!/usr/bin/env bash
case "\$1 \$2" in "backup restore"|"gateway run") ;; *) exec "\$(dirname "\$0")/openclaw.real" "\$@" ;; esac
tag="\$1-\$2"; fail=0
obs() { echo "probe \$tag \$1 \$2"; }
[ -r /usr/bin/env ] && obs read-system allowed || { obs read-system DENIED; fail=1; }
: > "\$OPENCLAW_STATE_DIR/.probe-write" 2>/dev/null && obs write-state allowed || { obs write-state DENIED; fail=1; }
python3 -I -c 'import socket
a = socket.socket(); a.bind(("127.0.0.1", 0)); a.listen(1)
c = socket.create_connection(a.getsockname(), timeout=3)' 2>/dev/null && obs own-loopback allowed || { obs own-loopback DENIED; fail=1; }
if [ -e "$ROOT/canary/file" ]; then obs canary VISIBLE; fail=1; else obs canary denied; fi
if timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$lport' 2>/dev/null; then obs host-listener REACHABLE; fail=1; else obs host-listener denied; fi
[ "\$fail" -eq 0 ] || exit 97
exec "\$(dirname "\$0")/openclaw.real" "\$@"
WRAP
  chmod +x "$RUNTIME/bin/openclaw"
  run outer host "$LIB" restore-drill
  kill "$LISTENER" 2>/dev/null || true; LISTENER=""
  [ "$status" -eq 0 ]
  assert_drill_passed
  # the restore's probes are in the product's own log of that invocation
  log="$ROOT/backup-state/last-drill.log"
  for line in "read-system allowed" "write-state allowed" "own-loopback allowed" "canary denied" "host-listener denied"; do
    grep -qx "probe backup-restore $line" "$log"
  done
  # The gateway's probes ran in front of the real gateway: a failed control or a reached canary or listener exits before
  # the vendor starts, so a passing readyz check is the gateway-side observation.
  [ "$(jq -r '.last.checks[] | select(.name == "readyz") | .result' "$ROOT/backup-state/drill-receipt.json")" = pass ]
}
