#!/usr/bin/env bats

REPO="$BATS_TEST_DIRNAME/.."
MERGE="$REPO/lib/claude-settings-merge.sh"
FRAGMENT="$REPO/lib/claude-hooks.fragment.json"

setup() {
  TMP="$(mktemp -d)"
  SETTINGS="$TMP/settings.json"
  cp "$BATS_TEST_DIRNAME/fixtures/settings.existing.json" "$SETTINGS"
}

teardown() { rm -rf "$TMP"; }

@test "merge adds Stop and Notification hooks" {
  run "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$status" -eq 0 ]
  [ "$(jq '.hooks.Stop | length' "$SETTINGS")" -eq 2 ]
  [[ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$SETTINGS")" == *"speak-alert.sh stop"* ]] || false
  [[ "$(jq -r '.hooks.Notification[0].hooks[0].command' "$SETTINGS")" == *"speak-alert.sh notify"* ]] || false
}

@test "merge preserves existing SessionStart hooks and unrelated keys" {
  "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$(jq '[.hooks.SessionStart[] | select(.hooks[0].command | test("axi|herdr"))] | length' "$SETTINGS")" -eq 4 ]
  [ "$(jq -r '.model' "$SETTINGS")" = "example-model" ]
  [ "$(jq -c '.enabledPlugins' "$SETTINGS")" = '{"example@market":true}' ]
  [ "$(jq -r '.effortLevel' "$SETTINGS")" = "high" ]
}

@test "merge is idempotent" {
  "$MERGE" "$SETTINGS" "$FRAGMENT"
  cp "$SETTINGS" "$TMP/first.json"
  backups_before="$(ls "$TMP" | grep -c '\.bak-' || true)"
  run "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$status" -eq 0 ]
  cmp "$SETTINGS" "$TMP/first.json"
  [ "$(ls "$TMP" | grep -c '\.bak-' || true)" -eq "$backups_before" ]
}

@test "merge backs up before first write" {
  "$MERGE" "$SETTINGS" "$FRAGMENT"
  backup="$(ls "$TMP"/settings.json.bak-* | head -1)"
  cmp "$backup" "$BATS_TEST_DIRNAME/fixtures/settings.existing.json"
}

@test "merge creates settings when absent" {
  rm "$SETTINGS"
  run "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$status" -eq 0 ]
  [ "$(jq -c 'keys' "$SETTINGS")" = '["hooks"]' ]
}

@test "merge refuses invalid JSON without writing" {
  printf '{ not json' > "$SETTINGS"
  run "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$status" -eq 2 ]
  [ "$(cat "$SETTINGS")" = '{ not json' ]
  [ -z "$(ls "$TMP" | grep '\.bak-' || true)" ]
}

@test "merge adds the spoken summary as its own async Stop hook" {
  "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$(jq -r '.hooks.Stop[1].hooks[0].command' "$SETTINGS")" = "~/.claude/hooks/speak-alert.sh summary" ]
  [ "$(jq '.hooks.Stop[1].hooks[0].async' "$SETTINGS")" = "true" ]
  [ "$(jq '.hooks.Stop[0].hooks[0] | has("async")' "$SETTINGS")" = "false" ]
}

@test "merge onto the previous fragment adds the summary hook without duplicating the done line" {
  APPLIED="$TMP/applied.json"
  jq 'del(.hooks.Stop[1])' "$FRAGMENT" > "$TMP/old-fragment.json"
  "$MERGE" "$SETTINGS" "$TMP/old-fragment.json" "$APPLIED"
  "$MERGE" "$SETTINGS" "$FRAGMENT" "$APPLIED"
  [ "$(jq '[.hooks.Stop[].hooks[] | select(.command == "~/.claude/hooks/speak-alert.sh stop")] | length' "$SETTINGS")" -eq 1 ]
  [ "$(jq '[.hooks.Stop[].hooks[] | select(.command == "~/.claude/hooks/speak-alert.sh summary")] | length' "$SETTINGS")" -eq 1 ]
}

@test "merge adds the drift notice and the agent browser hook to SessionStart" {
  "$MERGE" "$SETTINGS" "$FRAGMENT"
  [ "$(jq '.hooks.SessionStart | length' "$SETTINGS")" -eq 6 ]
  [[ "$(jq -r '.hooks.SessionStart[4].hooks[0].command' "$SETTINGS")" == *"drift --hook"* ]] || false
  hook="$(jq -er '.hooks.SessionStart[5].hooks[0].command' "$SETTINGS")"
  # Both tilde expansions must see the disposable HOME before the shell reads the hook.
  run env HOME="$TMP" sh -c "$hook"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "merge removes hooks dropped from the fragment" {
  APPLIED="$TMP/applied.json"
  jq '.hooks.Stop[0].hooks[0].command = "old-stop-command"' "$FRAGMENT" > "$TMP/old-fragment.json"
  "$MERGE" "$SETTINGS" "$TMP/old-fragment.json" "$APPLIED"
  [ "$(jq '[.hooks.Stop[].hooks[].command] | index("old-stop-command")' "$SETTINGS")" = "0" ]
  "$MERGE" "$SETTINGS" "$FRAGMENT" "$APPLIED"
  [ "$(jq '[.hooks.Stop[].hooks[].command] | index("old-stop-command")' "$SETTINGS")" = "null" ]
  [ "$(jq '.hooks.Stop | length' "$SETTINGS")" -eq 2 ]
  [ "$(jq '[.hooks.SessionStart[] | select(.hooks[0].command | test("axi|herdr"))] | length' "$SETTINGS")" -eq 4 ]
}

@test "retiring a hook keeps other commands that share its group" {
  APPLIED="$TMP/applied.json"
  jq '.hooks.Stop[0].hooks[0].command = "old-stop-command"' "$FRAGMENT" > "$TMP/old-fragment.json"
  "$MERGE" "$SETTINGS" "$TMP/old-fragment.json" "$APPLIED"
  # The user adds their own command to the same group as ours.
  jq '(.hooks.Stop[] | select(.hooks[0].command == "old-stop-command") | .hooks) += [{"type":"command","command":"my-own-stop"}]' \
    "$SETTINGS" > "$TMP/s.json" && mv "$TMP/s.json" "$SETTINGS"
  "$MERGE" "$SETTINGS" "$FRAGMENT" "$APPLIED"
  [ "$(jq '[.hooks.Stop[].hooks[].command] | index("my-own-stop") != null' "$SETTINGS")" = "true" ]
  [ "$(jq '[.hooks.Stop[].hooks[].command] | index("old-stop-command")' "$SETTINGS")" = "null" ]
}

# Intent: extension drift rows stay visible once their checks leave core, so the session notice goes through
# dotfiles drift, which adds them. Core's own notice survives a dispatcher that fails before reaching it, a task
# session skips both, and a failure never breaks the session's start.
@test "the session drift notice runs dotfiles drift, falls back to core's, skips task sessions and never fails" {
  mkdir -p "$TMP/.local/bin" "$TMP/Development/dotfiles/bin" "$TMP/.config/dotfiles"
  printf '#!/bin/sh\n[ -z "$STUB_EXIT" ] || exit "$STUB_EXIT"\necho "dotfiles $*"\n' > "$TMP/.local/bin/dotfiles"
  printf '#!/bin/sh\necho "core $*"\nexit "${CORE_EXIT:-0}"\n' > "$TMP/Development/dotfiles/bin/drift"
  chmod +x "$TMP/.local/bin/dotfiles" "$TMP/Development/dotfiles/bin/drift"
  local f hook in_home=(env -u FM_TASK_ID -u XDG_CONFIG_HOME -u DOTFILES_EXT_CORE_DIR HOME="$TMP")
  for f in claude codex; do
    hook="$(jq -er '[.hooks.SessionStart[].hooks[].command | select(test("drift"))] | .[0]' "$REPO/lib/$f-hooks.fragment.json")"
    run "${in_home[@]}" sh -c "$hook"
    [ "$status" -eq 0 ]
    [ "$output" = "dotfiles drift --hook" ]
    run "${in_home[@]}" STUB_EXIT=1 sh -c "$hook"
    [ "$status" -eq 0 ]
    [ "$output" = "core --hook" ]
    run "${in_home[@]}" STUB_EXIT=1 CORE_EXIT=1 sh -c "$hook"
    [ "$status" -eq 0 ]
    run env FM_TASK_ID=t1 HOME="$TMP" sh -c "$hook"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  # the real dispatcher stops on an extension list it cannot read, before core's drift
  ln -sf "$REPO/home/dot_local/bin/executable_dotfiles" "$TMP/.local/bin/dotfiles"
  echo 'not toml [' > "$TMP/.config/dotfiles/extensions.toml"
  run "${in_home[@]}" "$TMP/.local/bin/dotfiles" drift --hook
  [ "$status" -ne 0 ]
  run "${in_home[@]}" sh -c "$hook"
  [ "$status" -eq 0 ]
  [ "$output" = "core --hook" ]
}

@test "codex hooks merge keeps the existing SessionStart handlers" {
  CODEX_FRAGMENT="$REPO/lib/codex-hooks.fragment.json"
  H="$TMP/hooks.json"
  jq -n '{hooks: {SessionStart: [{matcher: "", hooks: [{type: "command", command: "gh-axi", timeout: 10}]}]}}' > "$H"
  run "$MERGE" "$H" "$CODEX_FRAGMENT" "$TMP/codex-applied.json"
  [ "$status" -eq 0 ]
  [[ "$(jq -r '[.hooks.Stop[].hooks[].command] | join(" ")' "$H")" == *"speak-alert.sh codex-stop"* ]] || false
  [[ "$(jq -r '[.hooks.Stop[].hooks[].command] | join(" ")' "$H")" == *"speak-alert.sh codex-summary"* ]] || false
  [[ "$(jq -r '[.hooks.PermissionRequest[].hooks[].command] | join(" ")' "$H")" == *"speak-alert.sh codex-permission"* ]] || false
  [[ "$(jq -r '[.hooks.SessionStart[].hooks[].command] | join(" ")' "$H")" == *"gh-axi"* ]] || false
  [[ "$(jq -r '[.hooks.SessionStart[].hooks[].command] | join(" ")' "$H")" == *"drift --hook"* ]] || false
}

@test "a changed field on an owned hook replaces it instead of being ignored" {
  APPLIED="$TMP/applied.json"
  "$MERGE" "$SETTINGS" "$FRAGMENT" "$APPLIED"
  jq '.hooks.Stop[0].hooks[0].statusMessage = "Spoken alert"' "$FRAGMENT" > "$TMP/named.json"
  "$MERGE" "$SETTINGS" "$TMP/named.json" "$APPLIED"
  cmd="$(jq -r '.hooks.Stop[0].hooks[0].command' "$FRAGMENT")"
  [ "$(jq --arg c "$cmd" '[.hooks.Stop[].hooks[] | select(.command == $c)] | length' "$SETTINGS")" -eq 1 ]
  [ "$(jq -r --arg c "$cmd" '.hooks.Stop[].hooks[] | select(.command == $c) | .statusMessage' "$SETTINGS")" = "Spoken alert" ]
  [ "$(jq '[.hooks.SessionStart[] | select(.hooks[0].command | test("axi|herdr"))] | length' "$SETTINGS")" -eq 4 ]
}
