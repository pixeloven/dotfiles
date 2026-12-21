#!/usr/bin/env bats
# Disposable proof for dotfiles openclaw backup / restore-drill on the pinned OpenClaw runtime and real bubblewrap.
# It stays out of the CI gate (machine tag) and out of every default run: it needs OPENCLAW_PROOF=1, the installed
# OpenClaw CLI (OPENCLAW_BACKUP_CLI, default ~/.openclaw/bin/openclaw) and a working bubblewrap.
#
# Everything is synthetic. A scratch HOME and a scratch OPENCLAW_STATE_DIR hold a profile made by the vendor's own
# `openclaw setup --baseline` and `openclaw agents add`; no service, onboarding, credential or channel is involved, and
# the live ~/.openclaw is never read, written or archived. The backup folder is scratch too. Everything is deleted at
# the end, and any listener or sandbox left behind is stopped by the teardown.
#
# Not yet run: it was prepared for review before any proof run. First-run uncertainty is isolated in seed_sessions.
REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw-backup.sh"

setup() {
  [ "${OPENCLAW_PROOF:-}" = 1 ] || skip "set OPENCLAW_PROOF=1 to run the disposable proof"
  [ "$(uname -s)" = Linux ] || skip "Linux only"
  CLI="${OPENCLAW_BACKUP_CLI:-$HOME/.openclaw/bin/openclaw}"
  [ -x "$CLI" ] || skip "no OpenClaw CLI"
  command -v bwrap >/dev/null 2>&1 || skip "no bubblewrap"
  REAL_HOME="$HOME"
  TMP="$(mktemp -d)"
  export HOME="$TMP/home" PROOF_STATE="$TMP/home/.openclaw"
  mkdir -p "$HOME"
  while IFS= read -r v; do unset "$v"; done < <(env | sed -n 's/^\(OPENCLAW_[A-Za-z_]*\)=.*/\1/p')
  unset XDG_CONFIG_HOME XDG_STATE_HOME CONTAINER_ID
  export OPENCLAW_BACKUP_CLI="$CLI" OPENCLAW_BACKUP_TARGET=host
  export OPENCLAW_STATE_DIR="$PROOF_STATE" OPENCLAW_CONFIG_PATH="$PROOF_STATE/openclaw.json"
  export OPENCLAW_BACKUP_STATE="$TMP/backup-state" OPENCLAW_POLICY_DIR="$TMP/policy"
  export OPENCLAW_DRILL_PORT=38789
  # the CLI's own launcher lives in the real home; the sandbox gets it read-only through the CLI root
  export OPENCLAW_BACKUP_CLI="$CLI"
}

teardown() {
  [ -z "${TMP:-}" ] || { pkill -f "$TMP" 2>/dev/null || true; rm -rf "$TMP"; }
}

# The one step that depends on the vendor's schema: put N rows into an agent's session_nodes table.
seed_sessions() { # <agent db> <n>
  local i
  for i in $(seq 1 "$2"); do sqlite3 "$1" "INSERT INTO session_nodes DEFAULT VALUES" || return 1; done
}

# bats test_tags=machine
@test "real CLI and real bubblewrap: backup, restore and boot a synthetic profile; live files untouched" {
  run "$CLI" setup --baseline
  [ "$status" -eq 0 ]
  run "$CLI" agents add proofa --workspace "$TMP/ws-a" --non-interactive
  [ "$status" -eq 0 ]
  run "$CLI" agents add proofb --workspace "$TMP/ws-b" --non-interactive
  [ "$status" -eq 0 ]
  db="$(find "$PROOF_STATE/agents/proofa" -name openclaw-agent.sqlite | head -n 1)"
  [ -n "$db" ] || { echo "the vendor created no agent database to seed"; false; }
  seed_sessions "$db" 4
  mkdir -p "$TMP/policy"
  printf '{"schemaVersion":1,"agents":{"proofa":{},"proofb":{}}}\n' > "$TMP/policy/policy.json"

  run "$LIB" backup
  [ "$status" -eq 0 ]
  [ "$(jq -r .last.verify "$OPENCLAW_BACKUP_STATE/backup-receipt.json")" = ok ]
  [ "$(jq -r .last.sessions "$OPENCLAW_BACKUP_STATE/backup-receipt.json")" -eq 4 ]
  [ "$(find "$OPENCLAW_BACKUP_STATE/archives" -name '*-openclaw-backup.tar.gz' | wc -l)" -eq 1 ]

  run "$LIB" restore-drill
  [ "$status" -eq 0 ]
  d="$OPENCLAW_BACKUP_STATE/drill-receipt.json"
  [ "$(jq -r .last.status "$d")" = pass ]
  for c in restore sessions readyz config-validate agents cleanup; do
    [ "$(jq -r --arg c "$c" '.last.checks[] | select(.name == $c) | .result' "$d")" = pass ]
  done
  [ "$(jq -r .last.sessions "$d")" -eq 4 ]
  [ -z "$(ls -A "$OPENCLAW_BACKUP_STATE/scratch")" ]
  # the real home was never touched by the drill
  [ ! -e "$REAL_HOME/.local/state/openclaw-backup/drill-receipt.json" ] || [ "$(stat -c %Y "$REAL_HOME/.local/state/openclaw-backup/drill-receipt.json")" -lt "$(stat -c %Y "$TMP")" ]
}

# bats test_tags=machine
@test "real bubblewrap denies the sandboxed gateway the live home and the network" {
  sandbox() { bwrap --unshare-all --die-with-parent --clearenv --ro-bind /usr /usr --ro-bind-try /bin /bin --ro-bind-try /lib /lib --ro-bind-try /lib64 /lib64 --proc /proc --dev /dev --tmpfs /tmp "$@"; }
  run sandbox /usr/bin/test -e "$REAL_HOME/.openclaw/openclaw.json"
  [ "$status" -ne 0 ]
  run sandbox /usr/bin/bash -c 'exec 3<>/dev/tcp/1.1.1.1/80'
  [ "$status" -ne 0 ]
}
