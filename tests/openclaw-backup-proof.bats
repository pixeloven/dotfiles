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
# run folder writable and no network. The isolation scenario's synthetic listener lives inside that same private
# network namespace, so a product sandbox that leaked its network would reach only the listener, never a live service.
# The product's drill nests its own sandbox inside. The runtime is an owned copy made inside a run folder this test
# creates and removes; the supplied runtime is never modified. Nothing here has been run; a nested sandbox that cannot
# start fails the proof.
#
# Scenarios registered for the real runtime (the stand-in scenarios in openclaw-backup.bats do not cover them):
#   1. real archive creation, restore into the sandbox, boot, readiness, roster and session count, cleanup
#   2. denial of a synthetic canary file and a synthetic listener in the outer namespace, observed from inside the product's real
#      restore and gateway invocations (a probing launcher stands in for the vendor's launcher in the disposable
#      runtime; it checks positive controls first, and refuses to hand over to the vendor if anything is wrong)
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"
source "$REPO/tests/fixtures/openclaw-session-list.bash"

need() { [ -n "${!1:-}" ] || { echo "OPENCLAW_PROOF=1 but $1 is not set: $2" >&2; return 1; }; }

SYSTEM_BINDS=(/usr /bin /sbin /lib /lib64 /etc/passwd /etc/group /etc/nsswitch.conf /etc/ld.so.cache /etc/ld.so.conf /etc/ld.so.conf.d /etc/ssl /etc/pki /etc/localtime /etc/alternatives)

# The outer boundary, then the command. The runtime copy and this repository are read-only, the run folder is the only
# writable place, there is no network, and the environment holds only what is passed here.
outer() {
  local p
  local bw=(bwrap --unshare-all --die-with-parent --new-session --clearenv --dev /dev --proc /proc --tmpfs /tmp)
  for p in "${SYSTEM_BINDS[@]}"; do bw+=(--ro-bind-try "$p" "$p"); done
  # the run folder first: a later mount at its own path would hide the read-only runtime mounted inside it
  bw+=("${OUTER_DEPS[@]:1}" --ro-bind "$REPO" "$REPO" --bind "$ROOT" "$ROOT" --ro-bind "$RUNTIME/bin" "$RUNTIME/bin" --ro-bind "$RUNTIME/tools" "$RUNTIME/tools"
    --setenv PATH "${OUTER_DEPS[0]}" --setenv HOME "$PROOF_HOME" --setenv OPENCLAW_STATE_DIR "$PROOF_STATE"
    --setenv OPENCLAW_CONFIG_PATH "$PROOF_STATE/openclaw.json" --setenv OPENCLAW_BACKUP_CLI "$CLI" --setenv OPENCLAW_BACKUP_TARGET host
    --setenv OPENCLAW_BACKUP_STATE "$ROOT/backup-state" --setenv OPENCLAW_POLICY_DIR "$ROOT/policy"
    --setenv OPENCLAW_DRILL_KEEP_PROBES 1 --setenv OPENCLAW_DRILL_PORT 38789 --setenv OPENCLAW_DRILL_READY_TIMEOUT 180)
  "${bw[@]}" "$@"
}

setup() {
  [ "${OPENCLAW_PROOF:-}" = 1 ] || skip "set OPENCLAW_PROOF=1 to run the disposable proof"
  need OPENCLAW_PROOF_CLI "the disposable runtime's launcher" || return 1
  need OPENCLAW_PROOF_VERSION "the exact release to prove" || return 1
  need OPENCLAW_PROOF_ROOT "an absolute folder outside /tmp" || return 1
  need OPENCLAW_PROOF_OUT "where to keep the receipts" || return 1
  [ "$(uname -s)" = Linux ] || { echo "the proof needs Linux" >&2; return 1; }
  for tool in bwrap jq python3 flock git; do command -v "$tool" >/dev/null 2>&1 || { echo "missing $tool" >&2; return 1; }; done
  # the one release the proof is for; the answer must name exactly it, suffix included
  APPROVED_RELEASE=2026.12.10
  [ "$OPENCLAW_PROOF_VERSION" = "$APPROVED_RELEASE" ] || { echo "OPENCLAW_PROOF_VERSION must be exactly $APPROVED_RELEASE" >&2; return 1; }
  # canonical first, then judged: a link or .. cannot hide a path under /tmp, /run or /var/tmp
  PARENT="$(realpath -m -- "$OPENCLAW_PROOF_ROOT")"
  case "$PARENT" in /tmp|/tmp/*|/run|/run/*|/var/tmp|/var/tmp/*|/dev|/dev/*|/proc|/proc/*|/sys|/sys/*|/|"$HOME"|"$HOME"/.openclaw|"$HOME"/.openclaw/*) echo "OPENCLAW_PROOF_ROOT must be a folder of its own outside /tmp, /run, /var/tmp and the workstation install" >&2; return 1 ;; /?*) ;; *) echo "OPENCLAW_PROOF_ROOT must be absolute" >&2; return 1 ;; esac
  [ ! -e "$PARENT" ] || [ -z "$(ls -A "$PARENT")" ] || { echo "$PARENT is not empty" >&2; return 1; }
  # the supplied runtime is only read: it is copied below, into the run folder
  SRC_CLI="$(realpath -e -- "$OPENCLAW_PROOF_CLI")" || { echo "OPENCLAW_PROOF_CLI does not exist" >&2; return 1; }
  [ -x "$SRC_CLI" ] || { echo "$SRC_CLI is not executable" >&2; return 1; }
  case "$SRC_CLI" in "$HOME"/.openclaw/*) echo "OPENCLAW_PROOF_CLI points into the workstation install" >&2; return 1 ;; esac
  SRC_RUNTIME="$(dirname "$(dirname "$SRC_CLI")")"
  [ "$SRC_CLI" = "$SRC_RUNTIME/bin/openclaw" ] || { echo "the launcher must be <runtime>/bin/openclaw" >&2; return 1; }
  [ -d "$SRC_RUNTIME/tools" ] || { echo "$SRC_RUNTIME has no tools folder next to bin" >&2; return 1; }
  mkdir -p "$PARENT" "$OPENCLAW_PROOF_OUT"
  # a run folder this test creates and alone removes
  ROOT="$(mktemp -d -p "$PARENT" run.XXXXXXXX)" && : > "$ROOT/.proof-run"
  # The runtime sits under the profile's state folder, as the documented install keeps it under ~/.openclaw, so the
  # drill's state mount covers it and its read-only remounts of bin and tools are what keep the vendor launcher visible.
  PROOF_HOME="$ROOT/home"; PROOF_STATE="$PROOF_HOME/.openclaw"
  RUNTIME="$PROOF_STATE"; mkdir -p "$RUNTIME" && cp -a "$SRC_RUNTIME/bin" "$SRC_RUNTIME/tools" "$RUNTIME/" || { echo "could not copy the runtime" >&2; return 1; }
  CLI="$RUNTIME/bin/openclaw"
  # Every bind source and every link in the copy stays inside the copy or the system allowlist the boundary already mounts
  # read-only, so a link kept by the copy cannot make bubblewrap bind, or the probes write, something outside the run folder.
  for p in "$RUNTIME/bin" "$RUNTIME/tools"; do
    [ -d "$p" ] && [ ! -L "$p" ] && [ "$(realpath -e -- "$p")" = "$p" ] || { echo "$p is not a plain folder of the owned copy" >&2; return 1; }
  done
  while IFS= read -r l; do
    case "$(realpath -m -- "$l")" in "$RUNTIME"/*|/usr/*|/lib/*|/lib64/*|/bin/*) ;; *) echo "the copy holds a link out of the run folder: $l" >&2; return 1 ;; esac
  done < <(find "$RUNTIME" -type l)
  mkdir -p "$ROOT/policy"
  REPO="$(realpath -- "$REPO")"; LIB="$REPO/lib/openclaw-backup.sh"
  HEAD="$(git -C "$REPO" rev-parse HEAD)"
  # The product needs jq (and may use sqlite3), which on some machines live outside the system folders. The boundary gets
  # exactly what the product's own counter gets: those files and their libraries as checked read-only binds, never a prefix.
  mapfile -d '' -t OUTER_DEPS < <(bash -c 'source "$1"; counter_deps || exit 9; printf "%s\0" "$COUNTER_PATH" "${DEPS[@]}"' _ "$LIB") &&
    [ "${#OUTER_DEPS[@]}" -ge 1 ] || { echo "jq could not be made available to the boundary" >&2; return 1; }
  # the exact release, asked of the vendor only inside the boundary; one distinct release string, equal to the pinned one
  got="$(outer "$CLI" --version 2>&1)" || { echo "the runtime's --version failed: $got" >&2; return 1; }
  # whole words only: a prefix such as v or a longer number is another release, never this one
  seen="$(tr -s '[:space:],()' '\n' <<<"$got" | grep -E '^v?[0-9]{4}\.[0-9]+\.[0-9]+' | sort -u)"
  [ "$seen" = "$APPROVED_RELEASE" ] || { echo "runtime reports '$got', not exactly $OPENCLAW_PROOF_VERSION" >&2; return 1; }
}

teardown() {
  # only the run folder this test made, recognized by its own marker; the copy inside it goes with it
  [ -z "${ROOT:-}" ] || [ ! -e "$ROOT/.proof-run" ] || rm -rf -- "$ROOT"
}

# Four known sessions, written into the vendor-created session_nodes table with the columns the pinned release's own
# schema defines (read from the profile's database, not assumed): a key, a session id, a valid entry document, a start
# and update time, a done status, and the entry marked valid. The key is the release's canonical form, agent:<id>:<name>:
# the runtime refuses a row stored under a bare name (observed in the first proof run). No vendor command creates a session without a model, so the
# rows are written here, inside the outer boundary and only to a plain file under this run's folder; the proof then
# asks the pinned runtime itself to list them (`openclaw sessions --agent <id> --json`) and fails unless it reports
# exactly the four known keys. That read is what makes them vendor-readable sessions.
seed_sessions() { # <agent db> <n>
  cat > "$ROOT/seed.py" <<'PY'
import json, os, sqlite3, sys
db, n, root, agent = sys.argv[1], int(sys.argv[2]), os.path.realpath(sys.argv[3]), sys.argv[4]
real = os.path.realpath(db)
if os.path.islink(db) or not os.path.isfile(real) or not real.startswith(root + os.sep):
    sys.exit("the agent database is not a plain file inside the run folder")
c = sqlite3.connect(real)
have = {r[1] for r in c.execute("PRAGMA table_info(session_nodes)")}
need = ["session_key", "current_session_id", "entry_json", "session_started_at", "entry_valid", "updated_at", "created_at", "status"]
missing = [k for k in need if k not in have]
if missing:
    sys.exit("session_nodes lacks %s; the fixture does not match this release's schema" % ",".join(missing))
base = 1700000000000
for i in range(1, n + 1):
    entry = {"sessionId": "proof-id-%d" % i, "updatedAt": base + i}
    c.execute("INSERT INTO session_nodes (%s) VALUES (?,?,?,?,?,?,?,?)" % ",".join(need),
              ("agent:%s:proof-session-%d" % (agent, i), "proof-id-%d" % i, json.dumps(entry), base + i, 1, base + i, base + i, "done"))
c.commit()
if c.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
    sys.exit("the agent database fails its integrity check after seeding")
got = c.execute("SELECT count(*) FROM session_nodes").fetchone()[0]
if got != n:
    sys.exit("seeded %d sessions but the table holds %d" % (n, got))
PY
  outer python3 -I "$ROOT/seed.py" "$1" "$2" "$ROOT" proofa || return 1
  # the pinned runtime reads them back: one typed list, exactly the known keys
  sessions_listed "$2" outer "$CLI" sessions --agent proofa --json ||
    { echo "the runtime does not list exactly the $2 seeded sessions" >&2; return 1; }
}

make_profile() { # a synthetic profile (the baseline's main, proofa, proofb) with 4 sessions in proofa, made by the vendor's own commands inside the boundary
  local a
  run outer "$CLI" setup --baseline
  [ "$status" -eq 0 ]
  for a in proofa proofb; do
    run outer "$CLI" agents add "$a" --workspace "$ROOT/ws-$a" --non-interactive
    [ "$status" -eq 0 ]
  done
  # the profile itself must be inside the owned run before anything is looked for or written there
  case "$(realpath -e -- "$PROOF_STATE")" in "$(realpath -e -- "$ROOT")"/*) ;; *) echo "the profile $PROOF_STATE resolves outside the run folder" >&2; false ;; esac
  db="$(find "$PROOF_STATE/agents/proofa" -name openclaw-agent.sqlite | head -n 1)"
  [ -n "$db" ] || { echo "the vendor created no agent database to seed" >&2; false; }
  seed_sessions "$db" 4
  printf '{"schemaVersion":1,"agents":{"main":{},"proofa":{},"proofb":{}}}\n' > "$ROOT/policy/policy.json"
}

assert_drill_passed() { # <scenario label> : kept receipts carry it, so the two runs of one head never overwrite each other
  d="$ROOT/backup-state/drill-receipt.json"
  cp "$ROOT/backup-state/backup-receipt.json" "$OPENCLAW_PROOF_OUT/$1-backup-receipt-$HEAD.json"; cp "$d" "$OPENCLAW_PROOF_OUT/$1-drill-receipt-$HEAD.json"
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
  # drift-rows: with no receipts yet, both rows are reported; after the real round trip below, neither is
  run outer "$LIB" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"openclaw-backup"*"no verified archive yet"* && "$output" == *"openclaw-restore-drill"*"no passing restore drill yet"* ]]
  run outer "$LIB" backup
  [ "$status" -eq 0 ]
  b="$ROOT/backup-state/backup-receipt.json"
  [ "$(jq -r .last.verify "$b")" = ok ]
  [ "$(jq -r .last.sessions "$b")" -eq 4 ]
  [ "$(find "$ROOT/backup-state/archives" -name '*-openclaw-backup.tar.gz' | wc -l)" -eq 1 ]
  run outer "$LIB" restore-drill
  [ "$status" -eq 0 ]
  assert_drill_passed round-trip
  run outer "$LIB" check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# bats test_tags=machine
@test "the real restore and gateway invocations deny a synthetic canary file and an outer-namespace listener, with positive controls" {
  make_profile
  run outer "$LIB" backup
  [ "$status" -eq 0 ]
  mkdir -p "$ROOT/canary" && echo canary > "$ROOT/canary/file"   # the proof's own file, outside every path the product binds
  lport=39871
  # The synthetic listener is started, and its positive control made, inside the same private outer namespace as the
  # drill (below). Outside the product's sandbox it answers; inside it must not be reachable.
  # The probing launcher: in front of the vendor's launcher, it probes from inside whatever sandbox the product started
  # it in, for the two invocations the drill makes there (backup restore, gateway run), and refuses to hand over when a
  # control fails or a denial does not hold. It is installed on this run's own copy of the runtime; the vendor's launcher
  # stays beside it, unchanged, and the supplied runtime is never touched.
  mv "$RUNTIME/bin/openclaw" "$RUNTIME/bin/openclaw.real"
  cat > "$RUNTIME/bin/openclaw" <<WRAP
#!/usr/bin/env bash
$(declare -p SESSION_LIST_CHECK)
$(declare -f sessions_listed)
case "\$1 \$2" in "backup restore"|"gateway run") ;; *) exec "\$(dirname "\$0")/openclaw.real" "\$@" ;; esac
tag="\$1-\$2"; fail=0
obs() { echo "probe \$tag \$1 \$2"; }
[ -r /usr/bin/env ] && obs read-system allowed || { obs read-system DENIED; fail=1; }
: > "\$OPENCLAW_STATE_DIR/.probe-write" 2>/dev/null && obs write-state allowed || { obs write-state DENIED; fail=1; }
python3 -I -c 'import socket
a = socket.socket(); a.bind(("127.0.0.1", 0)); a.listen(1)
c = socket.create_connection(a.getsockname(), timeout=3)' 2>/dev/null && obs own-loopback allowed || { obs own-loopback DENIED; fail=1; }
if [ -e "$ROOT/canary/file" ]; then obs canary VISIBLE; fail=1; else obs canary denied; fi
if timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$lport' 2>/dev/null; then obs outer-listener REACHABLE; fail=1; else obs outer-listener denied; fi
if [ "\$tag" = gateway-run ]; then
  if sessions_listed 4 "\$(dirname "\$0")/openclaw.real" sessions --agent proofa --json; then obs restored-sessions listed; else obs restored-sessions MISMATCH; fail=1; fi
fi
[ "\$fail" -eq 0 ] || exit 97
exec "\$(dirname "\$0")/openclaw.real" "\$@"
WRAP
  chmod +x "$RUNTIME/bin/openclaw"
  run outer bash -c '
    python3 -I -c "import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind((\"127.0.0.1\", int(sys.argv[1]))); s.listen(5)
while True: s.accept()[0].close()" "$2" &
    listener=$!
    ok=""; for _ in 1 2 3 4 5 6 7 8 9 10; do timeout 2 bash -c "exec 3<>/dev/tcp/127.0.0.1/$2" 2>/dev/null && { ok=1; break; }; sleep 0.5; done
    [ -n "$ok" ] && [ -e "$3/canary/file" ] || { echo "positive control failed: listener or canary not in place" >&2; kill "$listener"; exit 96; }
    "$1" restore-drill; rc=$?
    kill "$listener" 2>/dev/null
    exit "$rc"' _ "$LIB" "$lport" "$ROOT"
  [ "$status" -eq 0 ]
  assert_drill_passed isolation
  # Direct, sanitized observations from both invocations, kept in the drill log (the gateway's own log goes with the
  # scratch folder, so only its fixed probe lines are copied). The kept file is exactly these eleven lines, each once, and
  # any other probe-shaped line in the log fails the proof instead of being exported.
  log="$ROOT/backup-state/last-drill.log"
  expected="$(
    for line in "read-system allowed" "write-state allowed" "own-loopback allowed" "canary denied" "outer-listener denied"; do
      echo "probe backup-restore $line"; echo "probe gateway-run $line"
    done
    echo "probe gateway-run restored-sessions listed")"
  [ "$(grep -c '^probe ' "$log")" -eq 11 ] || { echo "the drill log holds other probe lines than the eleven expected" >&2; false; }
  grep -Fx "$expected" "$log" | sort > "$OPENCLAW_PROOF_OUT/isolation-probes-$HEAD.txt"
  [ "$(cat "$OPENCLAW_PROOF_OUT/isolation-probes-$HEAD.txt")" = "$(sort <<<"$expected")" ] || { echo "the kept probe lines are not exactly the expected eleven" >&2; false; }
  [ "$(jq -r '.last.checks[] | select(.name == "readyz") | .result' "$ROOT/backup-state/drill-receipt.json")" = pass ]
}
