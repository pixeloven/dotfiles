#!/usr/bin/env bats
# dotfiles openclaw check / apply (docs/workstation-apps.md, OpenClaw configuration): lib/openclaw.sh compares a
# declared policy folder with what `openclaw config get <section> --json` reports, and pushes only the difference
# with `openclaw config patch`. The stand-in openclaw answers from fixture files shaped like the redacted JSON that
# OpenClaw 2026.12.10's docs show (docs.openclaw.ai/cli/config): agents.entries is a map keyed by agent id, a
# failed read is the CLI's JSON failure envelope with exit 1, and `config patch --dry-run --json` prints
# {ok, operations, configPath, inputModes, checks, refsChecked, skippedExecRefs, errors?}.
# Nothing here reaches a real OpenClaw, gateway or ~/.openclaw: HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."
LIB="$REPO/lib/openclaw.sh"

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/openclaw-XXXXXXXX")"
  export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config"
  export OPENCLAW_STATE_DIR="$HOME/.openclaw"
  export DOTFILES_CONTAINER_MARKER="$TMP/not-a-container"
  unset OPENCLAW_CHEZMOI_ARGS
  P="$TMP/policy"
  export OPENCLAW_POLICY_DIR="$P"
  S="$TMP/stub"
  mkdir -p "$HOME" "$P/roles" "$S/get"
  export OPENCLAW_CLI="$S/openclaw"
  export STUB="$S"
  cat > "$S/openclaw" <<'STUB'
#!/bin/sh
# Stand-in for the openclaw CLI: logs every call; reads come from $STUB/get/<section>.json.
printf '%s\n' "$*" >> "$STUB/calls"
if [ "$1 $2" = "status --json" ]; then
  cat "$STUB/status.json" 2>/dev/null || echo '{"gateway":{"mode":"local","url":"ws://127.0.0.1:18789","urlSource":"local loopback"}}'; exit 0
fi
if [ "$1 $2" = "gateway call" ]; then
  # gateway call: the only way a write reaches the stand-in gateway. config.get gives the revision hash; config.patch
  # takes it back as baseHash and refuses a stale one, as the real gateway does.
  [ ! -f "$STUB/gateway-down" ] || { echo "gateway closed (1006): no close reason" >&2; exit 1; }
  # --expect-url: the call fails when the endpoint the CLI resolves (gw-url) is not the one asserted
  case " $* " in *" --expect-url $(cat "$STUB/gw-url" 2>/dev/null || echo ws://127.0.0.1:18789) "*) ;; *) echo "Gateway destination changed. Refresh the selected Gateway before retrying." >&2; exit 1 ;; esac
  # Like the pinned CLI, a gateway call prints a "Gateway call:" heading before the result unless --json is given.
  case " $* " in *" --json "*) ;; *) echo "Gateway call: $3" ;; esac
  case "$3" in
    config.get)
      if [ -f "$STUB/no-hash" ]; then echo '{"payload":{}}'
      else
        # the gateway's own snapshot: the sections of get/ (or snap/, which overrides one), under config, with the hash
        cfg=$(for f in "$STUB"/get/*.json; do n=$(basename "$f" .json); [ -f "$STUB/snap/$n.json" ] && f="$STUB/snap/$n.json"; grep -q '"ok":false' "$f" || echo "$f"; done)
        # shellcheck disable=SC2086
        jq -c -n --arg h "$(cat "$STUB/hash" 2>/dev/null || echo H1)" --arg p "$(cat "$STUB/snap-path" 2>/dev/null || echo /x/openclaw.json)" '{payload: {path: $p, hash: $h, config: (reduce inputs as $v ({}; . + {(input_filename | sub(".*/"; "") | sub("[.]json$"; "")): $v}))}}' $cfg
      fi
      [ ! -f "$STUB/swap-hash" ] || cp "$STUB/swap-hash" "$STUB/hash"; exit 0 ;;
    config.patch)
      [ "$4" = --params ] || exit 64
      printf '%s' "$5" > "$STUB/gateway-params.json"
      [ "$(jq -r .baseHash "$STUB/gateway-params.json")" = "$(cat "$STUB/hash" 2>/dev/null || echo H1)" ] || { echo "config changed since last load; re-run config.get and retry" >&2; exit 1; }
      [ ! -f "$STUB/patch-fails" ] || { echo "write failed" >&2; exit 1; }
      [ ! -f "$STUB/saved-not-applied" ] || { echo '{"error":{"details":{"persistedConfig":{"hash":"H9"}}}}'; echo "UNAVAILABLE: not applied" >&2; exit 1; }
      jq -r .raw "$STUB/gateway-params.json" > "$STUB/applied-patch.json"
      [ ! -f "$STUB/after-write-agents" ] || cp "$STUB/after-write-agents" "$STUB/get/agents.json"
      cat "$STUB/patch-output" 2>/dev/null || echo '{"payload":{"ok":true,"changedPaths":["x"]}}'; exit 0 ;;
  esac
  exit 64
fi
[ "$1 $2" = "config get" ] || [ "$1 $2" = "config patch" ] || exit 64
if [ "$2" = get ]; then
  # a file naming an unset path is the CLI's failure envelope: printed, exit 1
  [ -f "$STUB/get/$3.json" ] && { cat "$STUB/get/$3.json"; ! grep -q '"ok":false' "$STUB/get/$3.json"; exit; }
  echo '{"ok":false,"error":{"message":"Unknown config path. Run openclaw config schema."}}'; exit 1
fi
# config patch: --file <path> [--dry-run --json] [--replace-path <p>]...
case " $* " in
  *" --dry-run "*)
    cp "$4" "$STUB/dry-patch.json"
    [ ! -f "$STUB/swap-agents" ] || cp "$STUB/swap-agents" "$STUB/get/agents.json"
    [ ! -f "$STUB/dry-raw" ] || { cat "$STUB/dry-raw"; exit 0; }
    if [ -f "$STUB/dry-fails" ]; then
      echo '{"ok":false,"operations":1,"configPath":"/x/openclaw.json","inputModes":["json"],"checks":{"schema":true,"resolvability":true,"resolvabilityComplete":true},"refsChecked":0,"skippedExecRefs":0,"errors":[{"kind":"schema","message":"agents.entries.vesper.model: unknown model"}]}'; exit 1
    fi
    echo '{"ok":true,"operations":1,"configPath":"/x/openclaw.json","inputModes":["json"],"checks":{"schema":true,"resolvability":true,"resolvabilityComplete":true},"refsChecked":0,"skippedExecRefs":0}' ;;
  *) echo "CLI WRITE" >> "$STUB/cli-writes"; echo "the CLI must not write: it would fall back to openclaw.json" >&2; exit 97 ;;
esac
STUB
  chmod +x "$S/openclaw"
  : > "$S/calls"

  # The declared policy: one config section with two leaves (one an array), and two agents.
  cat > "$P/policy.json" <<'JSON'
{
  "schemaVersion": 1,
  "config": {
    "session": { "scope": "per-sender", "idleMinutes": 60 },
    "tools": { "deny": ["browser"] }
  },
  "agents": {
    "scout": { "name": "Scout", "model": { "primary": "example/model-a" } },
    "writer": { "name": "Writer" }
  }
}
JSON
  # Live state in sync with it, plus fields the policy does not declare (they must be ignored).
  echo '{"scope":"per-sender","idleMinutes":60,"mainKey":"main"}' > "$S/get/session.json"
  echo '{"mode":"local","bind":"loopback","port":18789,"auth":{"mode":"token","token":"__OPENCLAW_REDACTED__"}}' > "$S/get/gateway.json"
  echo '{"deny":["browser"],"profile":"coding"}' > "$S/get/tools.json"
  cat > "$S/get/agents.json" <<'JSON'
{"defaults":{"workspace":"~/.openclaw/workspace"},
 "entries":{
   "scout":{"name":"Scout","model":{"primary":"example/model-a","fallbacks":[]},"workspace":"~/.openclaw/workspace-scout"},
   "writer":{"name":"Writer"}}}
JSON
}

teardown() { rm -rf "$TMP"; }

@test "no policy folder: the feature is off, nothing is printed or called" {
  rm -rf "$P"
  run "$LIB" check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$S/calls" ]
}

@test "check: a policy in sync prints no rows and reads each declared section once, with --json" {
  run "$LIB" check
  [ "$status" -eq 0 ]
  [ -z "$(grep -v '^dotfiles openclaw: ' <<<"$output")" ]
  [ "$(sort "$S/calls")" = "config get agents --json
config get session --json
config get tools --json" ]
}

@test "check: one changed leaf is one openclaw-policy row naming the path, with have and want" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'openclaw-policy\tsession.scope\tdotfiles openclaw apply (have "global", want "per-sender")')" ]
}

@test "check: an extra agent and a missing agent are reported by id; undeclared keys are ignored" {
  jq 'del(.entries.writer) | .entries.main = {"name":"Main"}' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-agent\twriter missing\tdotfiles openclaw apply --add-missing'* ]] || false
  [[ "$output" == *$'openclaw-agent\tmain extra\t'* ]] || false
  [ "$(grep -c . <<<"$output")" -eq 2 ]
}

@test "check: no agents table in the policy means no agent rows" {
  jq 'del(.agents)' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo '{"entries":{"main":{}}}' > "$S/get/agents.json"
  run "$LIB" check
  [ "$status" -eq 0 ]
}

@test "check: a role brief that differs from, or is absent in, the workspace is an openclaw-role row" {
  # writer sets no workspace, so it inherits agents.defaults.workspace/<id>
  mkdir -p "$HOME/.openclaw/workspace/writer"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  printf 'Be verbose.\n' > "$HOME/.openclaw/workspace/writer/AGENTS.md"
  printf 'Scout things.\n' > "$P/roles/scout.md"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-role\twriter\t'* ]] || false
  [[ "$output" == *$'openclaw-role\tscout\t'* ]] || false
  cp "$P/roles/writer.md" "$HOME/.openclaw/workspace/writer/AGENTS.md"
  run "$LIB" check
  [[ "$output" != *"openclaw-role"$'\t'"writer"* ]] || false
}

@test "check: a secret-looking leaf is refused, and nothing is read from OpenClaw" {
  for bad in '{"gateway":{"auth":{"token":"abc"}}}' '{"models":{"providers":{"x":{"apiKey":"abc"}}}}' \
             '{"a":{"password":"x"}}' '{"a":{"clientSecret":"x"}}' '{"a":{"url":"https://user:pw@example.com/x"}}' \
             '{"env":{"vars":{"OPENCLAW_CONFIG_READONLY":"1"}}}' '{"a":{"b":null}}' \
             '{"hooks":[{"name":"x","headers":{"apiKey":"abc"}}]}' '{"hooks":[[{"auth":{"token":"abc"}}]]}' \
             '{"hooks":[["ghp_abcdefghijklmnopqrstuvwxyz0123456789"]]}'; do
    jq --argjson c "$bad" '.config = $c' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
    run "$LIB" check
    [ "$status" -eq 1 ]
    [[ "$output" == "openclaw-policy-refused"$'\t'* ]] || false
    run "$LIB" apply
    [ "$status" -eq 1 ]
  done
  [ ! -s "$S/calls" ]
}

@test "check: a token budget such as maxTokens is not a secret" {
  jq '.config.agents = {"defaults": {"maxTokens": 4096}}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo '{"defaults":{"maxTokens":4096},"entries":{"scout":{"name":"Scout","model":{"primary":"example/model-a"}},"writer":{"name":"Writer"}}}' > "$S/get/agents.json"
  run "$LIB" check
  [ "$status" -eq 0 ]
}

@test "check: an unreachable CLI is a probe-failed row, never a pass" {
  export OPENCLAW_CLI="$TMP/no-such-openclaw"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == "openclaw-probe-failed"$'\t'"openclaw config get "* ]] || false
  [ "$(grep -c . <<<"$output")" -eq 1 ]
}

@test "check: a CLI that fails a read is a probe-failed row naming the section" {
  rm "$S/get/tools.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get tools\t'* ]] || false
}

@test "check: a CLI that answers something other than JSON is a probe-failed row" {
  echo 'Gateway starting...' > "$S/get/tools.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get tools\tdid not answer exactly one JSON document'* ]] || false
}

@test "check: an unset section is a difference to apply, not a probe failure" {
  echo '{"ok":false,"error":{"message":"Config path is unset; the runtime default applies."}}' > "$S/get/tools.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-policy\ttools.deny\t'* ]] || false
  [[ "$output" != *probe-failed* ]] || false
}

@test "apply: sends only the differing declared leaves, dry run first, then the write; never restarts or deletes" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  echo '{"deny":[],"profile":"coding"}' > "$S/get/tools.json"
  jq '.entries.main = {"name":"Main"}' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  echo '{"payload":{"ok":true,"restartPending":true,"billingRouteWarnings":["agents.entries.scout.model moved from subscription to metered API key"]}}' > "$S/patch-output"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(jq -cS . "$S/applied-patch.json")" = '{"session":{"scope":"per-sender"},"tools":{"deny":["browser"]}}' ]
  [[ "$output" == *"restart pending"* ]] || false
  [[ "$output" == *"OpenClaw warns: agents.entries.scout.model moved from subscription to metered API key"* ]] || false
  ! grep -qE 'restart|delete|agents (rm|delete)' "$S/calls"
  [ ! -e "$S/cli-writes" ]
  # every call but the reads, in order: the dry run, the revision hash, then the one write through the gateway
  [ "$(grep -v '^config get' "$S/calls" | sed 's|--file [^ ]*|--file F|;s|\(config.patch --params\) .* --json|\1 P --json|')" = "config patch --file F --dry-run --json --replace-path tools.deny
status --json
gateway call config.get --params {} --expect-url ws://127.0.0.1:18789 --admin --json
gateway call config.patch --params P --json" ]
  # the write is bound to the revision read, replaces the array whole, and carries only the differing leaves
  [ "$(jq -cS '[.baseHash, .replacePaths, .response]' "$S/gateway-params.json")" = '["H1",["tools.deny"],"summary"]' ]
}

@test "apply: a failed dry run stops the write and says why" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  : > "$S/dry-fails"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"the dry run did not pass, so nothing was written"* ]] || false
  [[ "$output" == *"schema: agents.entries.vesper.model: unknown model"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
  [ "$(grep -c '^config patch' "$S/calls")" -eq 1 ]
}

@test "apply: a missing agent is added only with --add-missing, and an extra agent is never touched" {
  jq 'del(.entries.writer) | .entries.main = {"name":"Main"}' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"writer is declared but missing; add it with --add-missing"* ]] || false
  [[ "$output" == *"main is not declared; apply never deletes an agent"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
  jq '.entries.writer = {"name":"Writer"}' "$S/get/agents.json" > "$S/after-write-agents"   # the roster the gateway ends with
  run "$LIB" apply --add-missing
  [ "$status" -eq 0 ]
  [ "$(jq -cS . "$S/applied-patch.json")" = '{"agents":{"entries":{"writer":{"name":"Writer"}}}}' ]
}

@test "apply: nothing differs, nothing is written" {
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"no declared config differs"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
  [ "$(grep -c '^config patch' "$S/calls")" -eq 0 ]
}

@test "apply: a role brief is written when the workspace has none, and replaced only with --roles" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be brief." ]
  printf 'Be terse.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [[ "$output" == *"replace it with --roles"* ]] || false
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be brief." ]
  run "$LIB" apply --roles
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be terse." ]
}

@test "apply: a CLI that cannot be reached writes nothing" {
  export OPENCLAW_CLI="$TMP/no-such-openclaw"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
}

@test "apply: an unknown option is a usage error" {
  run "$LIB" apply --delete
  [ "$status" -eq 2 ]
  run "$LIB" frobnicate
  [ "$status" -eq 2 ]
}

# --- the contracts the stand-in can break: fail-closed replies, gateway-only writes, workspaces, links ---

@test "apply: a dry run that exits 0 but says ok:false, or ok as the text true, writes nothing" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  for reply in '{"ok":false,"errors":[{"kind":"schema","message":"no"}]}' '{"ok":"true"}' '' '{"ok":true}{"ok":true}' '{"ok":true,"errors":[{"kind":"schema","message":"x"}]}'; do
    printf '%s\n' "$reply" > "$S/dry-raw"
    run "$LIB" apply
    [ "$status" -eq 1 ]
    [ ! -f "$S/applied-patch.json" ]
  done
}

@test "apply: without a gateway that answers, nothing is written (the CLI would write openclaw.json itself)" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  : > "$S/gateway-down"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"no running gateway answered"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
  grep -q '^gateway call config.get' "$S/calls"
  [ ! -e "$S/cli-writes" ]
}

@test "apply: a gateway that gives no revision hash, or a revision that moved after it was read, writes nothing" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  : > "$S/no-hash"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"gave no revision hash with a config snapshot"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
  rm "$S/no-hash"
  echo H2 > "$S/swap-hash"   # the revision changes right after the hash was read, before the write
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"the gateway did not confirm the write"* ]] || false
  [[ "$output" == *"config changed since last load"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
  [ ! -e "$S/cli-writes" ]
}

@test "apply: a change that can restart the gateway, or change an auth mode, is left unapplied and reported, while the rest is written" {
  jq '.config.gateway = {"port": 19000, "auth": {"mode": "token"}} | .config.session.scope = "global"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo '{"port":18789,"auth":{"mode":"password","password":"__OPENCLAW_REDACTED__"}}' > "$S/get/gateway.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-policy\tgateway.port\tapply leaves this one to you, because a change here can restart the gateway'* ]] || false
  [[ "$output" == *$'openclaw-policy\tgateway.auth.mode\tapply leaves this one to you, because changing an auth mode can remove a saved credential'* ]] || false
  [[ "$output" != *__OPENCLAW_REDACTED__* ]] || false
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"gateway.port left unapplied"* ]] || false
  [[ "$output" == *"gateway.auth.mode left unapplied"* ]] || false
  [ "$(jq -cS . "$S/applied-patch.json")" = '{"session":{"scope":"global"}}' ]
  # held leaves alone: nothing to write, no dry run, no gateway call
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  : > "$S/calls"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"no config changes were applied; the findings above were left unapplied"* ]] || false
  [ "$(grep -vc '^config get' "$S/calls")" -eq 0 ]
}

@test "apply: when the roster changes between the check and the write, it writes nothing and says to run again" {
  jq 'del(.entries.writer)' "$S/get/agents.json" > "$S/swap-agents"   # writer is removed after the first read
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  jq '.entries.main = {"name":"Main"}' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  run "$LIB" apply --add-missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"differ from the ones the patch was built from"* ]] || false
  [ ! -f "$S/applied-patch.json" ]
}

@test "check: an array is one leaf, nested arrays included, and an empty declared object declares nothing" {
  jq '.config.hooks = {"rows": [[1, 2], [3]]} | .config.web = {} | .config.tools = {"enabled": false}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo '{"rows":[[1,2],[3]],"other":1}' > "$S/get/hooks.json"
  echo '{"enabled":false,"unrelated":true}' > "$S/get/tools.json"
  echo '{"anything":1}' > "$S/get/web.json"
  run "$LIB" check
  [ "$status" -eq 0 ]
  echo '{"rows":[[1,2],[4]]}' > "$S/get/hooks.json"
  run "$LIB" check
  [ "$output" = "$(printf 'openclaw-policy\thooks.rows\tdotfiles openclaw apply (have [[1,2],[4]], want [[1,2],[3]])')" ]
}

@test "check: a section the CLI answers false or null for is data, not a failure" {
  jq '.config.cron = {"on": true}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo 'null' > "$S/get/cron.json"
  run "$LIB" check
  [ "$output" = "$(printf 'openclaw-policy\tcron.on\tdotfiles openclaw apply (have null, want true)')" ]
  echo 'false' > "$S/get/cron.json"
  run "$LIB" check
  [[ "$output" == *$'openclaw-policy\tcron.on\t'* ]] || false
  [[ "$output" != *probe-failed* ]] || false
}

@test "check: empty, or several JSON documents, is a probe failure" {
  : > "$S/get/tools.json"
  run "$LIB" check
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get tools\tdid not answer exactly one JSON document'* ]] || false
  echo '{"deny":["browser"]} {"deny":[]}' > "$S/get/tools.json"
  run "$LIB" check
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get tools\t'* ]] || false
}

@test "check: a CLI that fails without a JSON answer is one row, not one per section" {
  printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$S/broken"; chmod +x "$S/broken"
  export OPENCLAW_CLI="$S/broken"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [ "$(grep -c . <<<"$output")" -eq 1 ]
}

@test "check: a stopped box is a probe-failed row, and the CLI reaches a running one through exec, never distrobox-enter" {
  mkdir -p "$TMP/bin" "$HOME/.openclaw/bin"
  ln -s "$S/openclaw" "$HOME/.openclaw/bin/openclaw"
  # a container manager that knows one box, and execs only into it while it runs
  cat > "$TMP/bin/podman" <<'STUB'
#!/bin/sh
echo "podman $*" >> "$TMP/mgr-calls"
case "$1 $2" in
  "container inspect") [ "$BOX_STATE" = running ] && echo true || echo false ;;
  exec*) [ "$BOX_STATE" = running ] || exit 125
    while [ "$1" != ub ]; do shift; done; shift; exec "$@" ;;
esac
STUB
  printf '#!/bin/sh\necho started >> "%s/started"\n' "$TMP" > "$TMP/bin/distrobox-enter"
  chmod +x "$TMP/bin/podman" "$TMP/bin/distrobox-enter"
  unset OPENCLAW_CLI DISTROBOX_CONTAINER_MANAGER
  export OPENCLAW_BOX=ub PATH="$TMP/bin:$PATH" TMP
  export BOX_STATE=exited
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == "openclaw-probe-failed"$'\t'"box ub"$'\t'* ]] || false
  ! grep -q '^podman exec' "$TMP/mgr-calls"
  export BOX_STATE=running
  run "$LIB" check
  [ "$status" -eq 0 ]
  grep -q '^podman exec .* ub .*openclaw config get' "$TMP/mgr-calls"
  [ ! -e "$TMP/started" ]
}

@test "policy: legacy roster paths, a non-object config, and inline authorization values are refused without echoing them" {
  for bad in '{"agents":{"list":[{"id":"x"}]}}' '{"agents":{"entries":{"x":{}}}}' 'false' '{"headers":{"Authorization":"Basic dXNlcjpwYXNzd29yZA=="}}' '{"x":{"value":"Basic dXNlcjpwYXNzd29yZA=="}}'; do
    jq --argjson c "$bad" '.config = $c' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
    run "$LIB" apply
    [ "$status" -eq 1 ]
    [[ "$output" == "openclaw-policy-refused"$'\t'* ]] || false
    [[ "$output" != *dXNlcjpwYXNzd29yZA* ]] || false
  done
  [ ! -s "$S/calls" ]
}

@test "apply: the patch preview names paths, never values" {
  jq '.config.session.scope = "192.0.2.7"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"patch: session.scope"* ]] || false
  [[ "$output" != *192.0.2.7* ]] || false
}

@test "roles: the brief goes to the effective workspace (own, else defaults/<id>), and two agents sharing one are blocked" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  printf 'Scout.\n' > "$P/roles/scout.md"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be brief." ]
  [ "$(cat "$HOME/.openclaw/workspace-scout/AGENTS.md")" = "Scout." ]
  # both agents on one workspace: neither brief is written, and check says why
  rm -rf "$HOME/.openclaw"
  jq '.entries.writer.workspace = "~/.openclaw/workspace-scout"' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  run "$LIB" check
  [[ "$output" == *$'openclaw-role\twriter\tshares its workspace'* ]] || false
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.openclaw/workspace-scout/AGENTS.md" ]
}

@test "roles: a brief is never written through a symlink, and a failed write is a nonzero exit" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  mkdir -p "$HOME/.openclaw/workspace/writer"
  printf 'victim\n' > "$TMP/victim"
  ln -s "$TMP/victim" "$HOME/.openclaw/workspace/writer/AGENTS.md"
  run "$LIB" apply --roles
  [ "$status" -eq 1 ]
  [ "$(cat "$TMP/victim")" = victim ]
  rm "$HOME/.openclaw/workspace/writer/AGENTS.md"
  rmdir "$HOME/.openclaw/workspace/writer"
  printf 'a file where the workspace folder belongs\n' > "$HOME/.openclaw/workspace/writer"
  run "$LIB" apply
  [ "$status" -eq 1 ]
}

@test "roles: an agent the gateway confirmed gets its brief in the same run; one it did not confirm gets none and fails the run" {
  jq 'del(.entries.writer)' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
  # the write goes through but the roster still lacks the agent
  run "$LIB" apply --add-missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"agent writer is not in the roster after the write"* ]] || false
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
  jq '.entries.writer = {"name":"Writer"}' "$S/get/agents.json" > "$S/after-write-agents"
  run "$LIB" apply --add-missing
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be brief." ]
}

@test "apply: a write the gateway fails, after the dry run and the hash passed, writes nothing and fails the run" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  : > "$S/patch-fails"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"the gateway did not confirm the write"* ]] || false
  # both preflights passed and the write itself was attempted, then failed
  [ "$(grep -v '^config get' "$S/calls" | cut -d' ' -f1-3 | tr '\n' ',')" = "config patch --file,status --json,gateway call config.get,gateway call config.patch," ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
}

@test "roles: a sole unpinned agent's brief goes to the default workspace" {
  echo '{"defaults":{},"entries":{"scout":{"name":"Scout","model":{"primary":"example/model-a"}}}}' > "$S/get/agents.json"
  jq '.agents = {"scout": {"name":"Scout","model":{"primary":"example/model-a"}}}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  printf 'Scout.\n' > "$P/roles/scout.md"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.openclaw/workspace/AGENTS.md")" = "Scout." ]
}

@test "roles: check follows the workspace the roster has now, not one a patch would set" {
  jq '.agents.scout.workspace = "~/elsewhere"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  printf 'Scout.\n' > "$P/roles/scout.md"
  mkdir -p "$HOME/.openclaw/workspace-scout"
  cp "$P/roles/scout.md" "$HOME/.openclaw/workspace-scout/AGENTS.md"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'openclaw-policy\tagents.entries.scout.workspace\tdotfiles openclaw apply (have "~/.openclaw/workspace-scout", want "~/elsewhere")')" ]
}

@test "roles: a folder where the brief belongs is refused, an existing brief keeps its permissions, and a new one is created only if absent" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  mkdir -p "$HOME/.openclaw/workspace/writer/AGENTS.md"
  run "$LIB" apply --roles
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md/.AGENTS.md" ]
  [ -z "$(ls -A "$HOME/.openclaw/workspace/writer/AGENTS.md")" ]
  rmdir "$HOME/.openclaw/workspace/writer/AGENTS.md"
  printf 'old\n' > "$HOME/.openclaw/workspace/writer/AGENTS.md"
  chmod 600 "$HOME/.openclaw/workspace/writer/AGENTS.md"
  run "$LIB" apply --roles
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$HOME/.openclaw/workspace/writer/AGENTS.md" 2>/dev/null || stat -f %Lp "$HOME/.openclaw/workspace/writer/AGENTS.md")" = 600 ]
  [ "$(cat "$HOME/.openclaw/workspace/writer/AGENTS.md")" = "Be brief." ]
}

@test "policy: a file holding two JSON objects is refused" {
  cp "$P/policy.json" "$P/p.one"
  { jq -c . "$P/p.one"; echo '{"schemaVersion":1}'; } > "$P/policy.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == "openclaw-policy-refused"$'\t'"policy.json must hold exactly one JSON object"* ]] || false
  [ ! -s "$S/calls" ]
}

# A command that does the racing step first when it is publishing a brief (its last argument is .../AGENTS.md; publication goes through perl), then runs the real one: the stand-in for "it happened between the
# check and the write". <name> <shell lines run first>
racing() {
  local real
  real="$(PATH="${PATH//$TMP\/race:/}" command -v "$1")"
  mkdir -p "$TMP/race"
  printf '#!/bin/sh\ncase "$*" in *"/AGENTS.md") %s ;; esac\nexec "%s" "$@"\n' "$2" "$real" > "$TMP/race/$1"
  chmod +x "$TMP/race/$1"
  export PATH="$TMP/race:$PATH"
}

@test "roles: a brief that appears after the absence check is not overwritten without --roles" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  W="$HOME/.openclaw/workspace/writer"
  mkdir -p "$W"
  racing perl "printf 'created meanwhile\\n' > \"$W/AGENTS.md\""
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ "$(cat "$W/AGENTS.md")" = "created meanwhile" ]
  [ -z "$(ls -A "$W" | grep '^\.AGENTS')" ]
}

@test "roles: a folder or link that appears at the destination after the checks is never published into or through" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  W="$HOME/.openclaw/workspace/writer"
  mkdir -p "$W"
  REALLN="$(command -v ln)"
  racing perl "mkdir \"$W/AGENTS.md\""
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$W/AGENTS.md")" ]
  [ -z "$(ls -A "$W" | grep '^\.AGENTS')" ]
  rmdir "$W/AGENTS.md"
  printf 'old\n' > "$W/AGENTS.md"
  racing perl "rm -f \"$W/AGENTS.md\"; mkdir \"$W/AGENTS.md\""
  run "$LIB" apply --roles
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$W/AGENTS.md")" ]
  rmdir "$W/AGENTS.md"
  printf 'victim\n' > "$TMP/victim"
  racing perl "\"$REALLN\" -s \"$TMP/victim\" \"$W/AGENTS.md\""
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ "$(cat "$TMP/victim")" = victim ]
  mkdir "$TMP/elsewhere"
  rm -f "$W/AGENTS.md"
  racing perl "\"$REALLN\" -s \"$TMP/elsewhere\" \"$W/AGENTS.md\""
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$TMP/elsewhere")" ]
}

@test "roles: an existing brief whose permissions cannot be read is not replaced" {
  printf 'Be brief.\n' > "$P/roles/writer.md"
  W="$HOME/.openclaw/workspace/writer"
  mkdir -p "$W"
  printf 'old\n' > "$W/AGENTS.md"
  mkdir -p "$TMP/nostat"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/nostat/stat"
  chmod +x "$TMP/nostat/stat"
  PATH="$TMP/nostat:$PATH" run "$LIB" apply --roles
  [ "$status" -eq 1 ]
  [ "$(cat "$W/AGENTS.md")" = old ]
}

@test "roles: a workspace outside the home folder the box shares is neither compared nor written from outside the box" {
  mkdir -p "$TMP/bin" "$HOME/.openclaw/bin"
  ln -s "$S/openclaw" "$HOME/.openclaw/bin/openclaw"
  cat > "$TMP/bin/podman" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "container inspect") echo true ;;
  exec*) while [ "$1" != ub ]; do shift; done; shift; exec "$@" ;;
esac
STUB
  chmod +x "$TMP/bin/podman"
  unset OPENCLAW_CLI DISTROBOX_CONTAINER_MANAGER
  export OPENCLAW_BOX=ub PATH="$TMP/bin:$PATH"
  jq '.entries.writer.workspace = "'"$TMP"'/outside"' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  jq '.agents.writer.workspace = "'"$TMP"'/outside"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == "openclaw-role"$'\t'"writer"$'\t'"its workspace $TMP/outside is not under the home folder the box shares"* ]] || false
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -e "$TMP/outside" ]
}

@test "probe: an install target or policy folder that cannot be read is a probe-failed row, never the host CLI or an absent folder" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$TMP/bin/chezmoi"
  chmod +x "$TMP/bin/chezmoi"
  unset OPENCLAW_CLI
  export PATH="$TMP/bin:$PATH"
  mkdir -p "$HOME/.openclaw/bin"
  ln -s "$S/openclaw" "$HOME/.openclaw/bin/openclaw"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == "openclaw-probe-failed"$'\t'"install target"$'\t'* ]] || false
  [ ! -s "$S/calls" ]
  # an install target that is neither host nor distrobox
  printf '#!/bin/sh\necho "{\\"installTarget\\":\\"weird\\"}"\n' > "$TMP/bin/chezmoi"
  run "$LIB" check
  [[ "$output" == "openclaw-probe-failed"$'\t'"install target"$'\t'* ]] || false
  [ ! -s "$S/calls" ]
  # a present installTarget of false or null is not "host", and a second document after the first is not an answer
  for answer in '{"installTarget":false}' '{"installTarget":null}' '{"installTarget":"host"} {"x":1}' '{"installTarget":"host"} []' 'not json'; do
    printf '#!/bin/sh\necho '"'"'%s'"'"'\n' "$answer" > "$TMP/bin/chezmoi"
    run "$LIB" check
    [[ "$output" == "openclaw-probe-failed"$'\t'"install target"$'\t'* ]] || false
  done
  [ ! -s "$S/calls" ]
  # no installTarget at all is the one default: the host CLI
  printf '#!/bin/sh\necho "{}"\n' > "$TMP/bin/chezmoi"
  run "$LIB" check
  [ "$status" -eq 0 ]
  grep -q '^config get' "$S/calls"
  : > "$S/calls"
  # a settings answer that prints a folder and then fails to parse must not select it
  unset OPENCLAW_POLICY_DIR
  # ... or a complete, valid folder answer followed by a second valid document that the field filter would ignore
  for tail in '{broken' '{"other":1}'; do
    printf '#!/bin/sh\necho '"'"'{"openclaw":{"policyDir":"%s"}} %s'"'"'\n' "$P" "$tail" > "$TMP/bin/chezmoi"
    run "$LIB" check
    [ "$status" -eq 1 ]
    [[ "$output" == "openclaw-probe-failed"$'\t'"policy folder"$'\t'* ]] || false
    [ ! -s "$S/calls" ]
  done
  # the settings answer without a policy folder in it, or with a relative one
  unset OPENCLAW_POLICY_DIR
  for answer in '{}' '{"openclaw":{"policyDir":"relative/dir"}}'; do
    printf '#!/bin/sh\necho '"'"'%s'"'"'\n' "$answer" > "$TMP/bin/chezmoi"
    run "$LIB" check
    [ "$status" -eq 1 ]
    [[ "$output" == "openclaw-probe-failed"$'\t'"policy folder"$'\t'* ]] || false
  done
}

@test "check: a declared value over an existing object is a conflict that names the path only, and apply leaves the object alone" {
  jq '.agents.scout.model = "example/model-a"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [ "$(grep -c . <<<"$output")" -eq 1 ]
  [[ "$output" == "openclaw-policy"$'\t'"agents.entries.scout.model"$'\t'"OpenClaw holds an object here"* ]] || false
  [[ "$output" != *fallbacks* && "$output" != *example/model-a* ]] || false
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -f "$S/applied-patch.json" ]
  [ ! -f "$S/dry-patch.json" ]
  [[ "$output" != *fallbacks* ]] || false
}

@test "apply: when every difference is a conflict, nothing is applied and it does not say there is no drift" {
  jq '.agents.scout.model = "example/model-a"' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"no config changes were applied"* ]] || false
  [[ "$output" != *"no declared config differs"* ]] || false
}

@test "apply: a gateway whose snapshot disagrees with the CLI's reads gets no patch and no brief" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  mkdir -p "$S/snap"
  echo '{"scope":"per-sender","idleMinutes":60}' > "$S/snap/session.json"   # another gateway or profile: already in sync there
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"differ from the ones the patch was built from"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
  # check stays gateway-free
  : > "$S/calls"
  run "$LIB" check
  ! grep -q '^gateway' "$S/calls"
}

@test "apply: both gateway calls use JSON mode, and the write's outcome is reported as the receipt shows it" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(grep -c '^gateway call .* --json$' "$S/calls")" -eq 2 ]
  [[ "$output" == *"the gateway acknowledged the write"* ]] || false
  : > "$S/saved-not-applied"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"saved the change but could not apply it"* ]] || false
  rm "$S/saved-not-applied"; : > "$S/patch-fails"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"may or may not have been saved"* ]] || false
  rm "$S/patch-fails"; echo 'ok, done' > "$S/patch-output"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"without a success receipt"* ]] || false
}

@test "apply: tools.gatewayPolicy, gateway.reload and plugin changes are held, and an added agent with a held leaf is not added" {
  jq '.config.tools.gatewayPolicy = {"allow": ["x"]} | .config.gateway = {"reload": {"mode": "hybrid"}} | .config.plugins = {"entries": {"p": {"enabled": true}}}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  echo '{"deny":["browser"],"gatewayPolicy":{"allow":[]}}' > "$S/get/tools.json"
  echo '{"reload":{"mode":"off"}}' > "$S/get/gateway.json"
  echo '{"entries":{}}' > "$S/get/plugins.json"
  jq 'del(.entries.writer)' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  jq '.agents.writer.auth = {"mode": "token"}' "$P/policy.json" > "$P/p.new" && mv "$P/p.new" "$P/policy.json"
  run "$LIB" apply --add-missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"tools.gatewayPolicy.allow left unapplied"* ]] || false
  [[ "$output" == *"gateway.reload.mode left unapplied"* ]] || false
  [[ "$output" == *"plugins.entries.p.enabled left unapplied"* ]] || false
  [[ "$output" == *"agent writer is declared but left unadded"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
}

@test "apply: valid JSON that is not a success receipt is not a confirmation" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  for body in '{"hello":"world"}' '{"payload":{"ok":false}}'; do
    echo "$body" > "$S/patch-output"
    run "$LIB" apply
    [ "$status" -eq 1 ]
    [[ "$output" == *"without a success receipt"* ]] || false
  done
}

@test "apply: a receipt that says the change needs a restart is reported as saved, not active" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  echo '{"payload":{"ok":true,"sentinel":{"payload":{"stats":{"requiresRestart":true}}}}}' > "$S/patch-output"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"need a restart to become active"* ]] || false
  [[ "$output" != *"the gateway acknowledged"* ]] || false
  ! grep -qE 'restart' "$S/calls"
}

@test "apply: both gateway calls ask for the admin view, and a gateway whose config file is not the dry-run's gets no patch and no brief" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  echo /elsewhere/openclaw.json > "$S/snap-path"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"not the one the CLI dry-ran"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
  rm "$S/snap-path"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(grep -c '^gateway call .* --expect-url ws://127.0.0.1:18789 --admin --json$' "$S/calls")" -eq 3 ]
}

@test "apply: a snapshot that omits a declared section, or differs where nothing drifts, gets no patch and no brief" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  mkdir -p "$S/snap"; echo '{"ok":false}' > "$S/snap/tools.json"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"differ from the ones the patch was built from"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
  jq '.profile = "other"' "$S/get/tools.json" > "$S/snap/tools.json"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"differ from the ones the patch was built from"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
}

@test "apply --add-missing: a failed scan of the new agent's settings adds nothing" {
  jq 'del(.entries.writer)' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  mkdir -p "$S/jqbin"
  real="$(command -v jq)"
  printf '#!/bin/sh\ncase "$*" in *\\"entries\\",\\$id*) exit 3 ;; esac\nexec "%s" "$@"\n' "$real" > "$S/jqbin/jq"
  chmod +x "$S/jqbin/jq"
  PATH="$S/jqbin:$PATH" run "$LIB" apply --add-missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not be inspected"* ]] || false
  [ ! -f "$S/gateway-params.json" ]
}

@test "apply: both gateway calls are bound to the loopback endpoint, and any other destination gets no patch and no brief" {
  echo '{"scope":"global","idleMinutes":60}' > "$S/get/session.json"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  # the status endpoint is remote: no gateway call at all
  echo '{"gateway":{"url":"wss://gw.example.net:443"}}' > "$S/status.json"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not confirm the local gateway's endpoint"* ]] || false
  ! grep -q '^gateway' "$S/calls"
  # an SSH tunnel to a remote gateway is a loopback URL too: remote mode or a configured or overridden URL is refused
  for st in '{"gateway":{"mode":"remote","url":"ws://127.0.0.1:18789","urlSource":"config gateway.remote.url"}}' '{"gateway":{"mode":"local","url":"ws://127.0.0.1:18789","urlSource":"env OPENCLAW_GATEWAY_URL"}}' '{"gateway":{"url":"ws://127.0.0.1:18789"}}'; do
    echo "$st" > "$S/status.json"
    run "$LIB" apply
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not confirm the local gateway's endpoint"* ]] || false
  done
  ! grep -q '^gateway' "$S/calls"
  # the endpoint was loopback, but the CLI now resolves another destination: the guard fails both the read and the write
  rm "$S/status.json"; echo ws://192.0.2.9:18789 > "$S/gw-url"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -f "$S/gateway-params.json" ]
  [ ! -e "$HOME/.openclaw/workspace/writer/AGENTS.md" ]
}
