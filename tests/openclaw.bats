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
    if [ -f "$STUB/dry-fails" ]; then
      echo '{"ok":false,"operations":1,"configPath":"/x/openclaw.json","inputModes":["json"],"checks":{"schema":true,"resolvability":true,"resolvabilityComplete":true},"refsChecked":0,"skippedExecRefs":0,"errors":[{"kind":"schema","message":"agents.entries.vesper.model: unknown model"}]}'; exit 1
    fi
    echo '{"ok":true,"operations":1,"configPath":"/x/openclaw.json","inputModes":["json"],"checks":{"schema":true,"resolvability":true,"resolvabilityComplete":true},"refsChecked":0,"skippedExecRefs":0}' ;;
  *) cp "$4" "$STUB/applied-patch.json"; cat "$STUB/patch-output" 2>/dev/null || echo "Updated config." ;;
esac
STUB
  chmod +x "$S/openclaw"
  : > "$S/calls"

  # The declared policy: one config section with two leaves (one an array), and two agents.
  cat > "$P/policy.json" <<'JSON'
{
  "schemaVersion": 1,
  "config": {
    "gateway": { "bind": "loopback", "port": 18789 },
    "tools": { "deny": ["browser"] }
  },
  "agents": {
    "scout": { "name": "Scout", "model": { "primary": "example/model-a" } },
    "writer": { "name": "Writer" }
  }
}
JSON
  # Live state in sync with it, plus fields the policy does not declare (they must be ignored).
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
config get gateway --json
config get tools --json" ]
}

@test "check: one changed leaf is one openclaw-policy row naming the path, with have and want" {
  echo '{"bind":"lan","port":18789}' > "$S/get/gateway.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [ "$output" = "$(printf 'openclaw-policy\tgateway.bind\tdotfiles openclaw apply (have "lan", want "loopback")')" ]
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
  mkdir -p "$HOME/.openclaw/workspace-writer"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  printf 'Be verbose.\n' > "$HOME/.openclaw/workspace-writer/AGENTS.md"
  printf 'Scout things.\n' > "$P/roles/scout.md"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-role\twriter\t'* ]] || false
  [[ "$output" == *$'openclaw-role\tscout\t'* ]] || false
  cp "$P/roles/writer.md" "$HOME/.openclaw/workspace-writer/AGENTS.md"
  run "$LIB" check
  [[ "$output" != *"openclaw-role"$'\t'"writer"* ]] || false
}

@test "check: a secret-looking leaf is refused, and nothing is read from OpenClaw" {
  for bad in '{"gateway":{"auth":{"token":"abc"}}}' '{"models":{"providers":{"x":{"apiKey":"abc"}}}}' \
             '{"a":{"password":"x"}}' '{"a":{"clientSecret":"x"}}' '{"a":{"url":"https://user:pw@example.com/x"}}' \
             '{"env":{"vars":{"OPENCLAW_CONFIG_READONLY":"1"}}}' '{"a":{"b":null}}'; do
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
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get tools\tanswered something that is not JSON'* ]] || false
}

@test "check: an unset section is a difference to apply, not a probe failure" {
  echo '{"ok":false,"error":{"message":"Config path is unset; the runtime default applies."}}' > "$S/get/tools.json"
  run "$LIB" check
  [ "$status" -eq 1 ]
  [[ "$output" == *$'openclaw-policy\ttools.deny\t'* ]] || false
  [[ "$output" != *probe-failed* ]] || false
}

@test "apply: sends only the differing declared leaves, dry run first, then the write; never restarts or deletes" {
  echo '{"bind":"lan","port":18789,"auth":{"mode":"token"}}' > "$S/get/gateway.json"
  echo '{"deny":[],"profile":"coding"}' > "$S/get/tools.json"
  jq '.entries.main = {"name":"Main"}' "$S/get/agents.json" > "$S/get/agents.new" && mv "$S/get/agents.new" "$S/get/agents.json"
  echo "Restart the gateway to apply." > "$S/patch-output"
  run "$LIB" apply
  [ "$status" -eq 0 ]
  [ "$(jq -cS . "$S/applied-patch.json")" = '{"gateway":{"bind":"loopback"},"tools":{"deny":["browser"]}}' ]
  [[ "$output" == *"needs a restart"* ]] || false
  [ "$(grep -c -e '--dry-run --json --replace-path tools.deny$' "$S/calls")" -eq 1 ]
  [ "$(grep -c -e '^config patch --file .* --replace-path tools.deny$' "$S/calls")" -eq 2 ]
  ! grep -qE 'restart|delete|agents (rm|delete)' "$S/calls"
  # the dry run came before the write
  [ "$(grep -n -- '--dry-run' "$S/calls" | cut -d: -f1)" -lt "$(grep -n -v -e '--dry-run' -e 'config get' "$S/calls" | head -n 1 | cut -d: -f1)" ]
}

@test "apply: a failed dry run stops the write and says why" {
  echo '{"bind":"lan","port":18789}' > "$S/get/gateway.json"
  : > "$S/dry-fails"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"the dry run failed, so nothing was written"* ]] || false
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
  [ "$(cat "$HOME/.openclaw/workspace-writer/AGENTS.md")" = "Be brief." ]
  printf 'Be terse.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [[ "$output" == *"replace it with --roles"* ]] || false
  [ "$(cat "$HOME/.openclaw/workspace-writer/AGENTS.md")" = "Be brief." ]
  run "$LIB" apply --roles
  [ "$(cat "$HOME/.openclaw/workspace-writer/AGENTS.md")" = "Be terse." ]
}

@test "apply: a CLI that cannot be reached writes nothing" {
  export OPENCLAW_CLI="$TMP/no-such-openclaw"
  printf 'Be brief.\n' > "$P/roles/writer.md"
  run "$LIB" apply
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.openclaw/workspace-writer/AGENTS.md" ]
}

@test "apply: an unknown option is a usage error" {
  run "$LIB" apply --delete
  [ "$status" -eq 2 ]
  run "$LIB" frobnicate
  [ "$status" -eq 2 ]
}
