#!/usr/bin/env bats

setup() {
  [ "$(uname -s)" = Linux ] || skip "Bazzite Distrobox helper"
  export HOME="$BATS_TEST_TMPDIR/home"
  export CONTAINER_ID=ubuntu-dev
  mkdir -p "$HOME/.openclaw"
  printf '%s\n' '{"gateway":{"port":18789}}' > "$HOME/.openclaw/openclaw.json"
  cp "$HOME/.openclaw/openclaw.json" "$BATS_TEST_TMPDIR/main-before.json"
  HELPER="$BATS_TEST_DIRNAME/../home/dot_local/bin/executable_openclaw-organization"
  ROOT="$HOME/.openclaw-organization"
  DESKTOP="$HOME/.local/share/applications/dotfiles-openclaw-organization.desktop"
  umask 077
  cat > "$HOME/roster.json" <<'JSON'
{
  "coordinator": "intake",
  "roles": {
    "intake": {"name": "Intake", "instructions": "Route requests and propose a handoff for human review."},
    "editor": {"name": "Editor", "instructions": "Review draft structure and give advice in chat."}
  },
  "threads": {"planning": "Planning"}
}
JSON
}

@test "organization profile: opt-in separated setup and rollback leave the existing gateway alone" {
  # Intent: a second Bazzite profile, with only the coordinator's named sends and no new grants.
  run python3 "$HELPER" prepare "$HOME/roster.json"
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/openclaw.json" ]
  [ ! -e "$DESKTOP" ]
  [ "$(cat "$ROOT/workspaces/editor/AGENTS.md")" = 'Review draft structure and give advice in chat.' ]

  run python3 "$HELPER" configure openai/gpt-6-astra
  [ "$status" -eq 0 ]
  jq -e --arg root "$ROOT" '
    .gateway.bind == "loopback" and .gateway.port == 18909 and
    .gateway.auth.mode == "token" and (.gateway.auth.token | length > 32) and
    .gateway.uploads.enabled == false and .gateway.terminal.enabled == false and
    .agents.defaults.model == {primary:"openai/gpt-6-astra", fallbacks:[]} and
    .agents.entries.intake.workspace == ($root + "/workspaces/intake") and
    .agents.entries.intake.tools.agentToAgent.send == ["editor"] and
    .agents.entries.editor.tools.allow == ["skills_read"] and
    .agents.entries.editor.tools.agentToAgent.send == [] and
    .agents.entries.editor.skills == [] and .tools.sessions.visibility == "self"
  ' "$ROOT/openclaw.json" >/dev/null
  grep -q '^Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- .* run$' "$DESKTOP"

  run python3 "$HELPER" configure openai/gpt-5.6-terra
  [ "$status" -eq 1 ]
  jq -e '.agents.defaults.model.primary == "openai/gpt-6-astra"' "$ROOT/openclaw.json" >/dev/null

  run python3 "$HELPER" quarantine
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT" ]
  [ ! -e "$DESKTOP" ]
  [ -f "$HOME"/.openclaw-organization-quarantine-*/workspaces/editor/AGENTS.md ]
  cmp "$HOME/.openclaw/openclaw.json" "$BATS_TEST_TMPDIR/main-before.json"
}
