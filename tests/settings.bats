#!/usr/bin/env bats
# The settings file, schema v1 (docs/settings.md): the dotfiles-settings partial that validates and
# normalizes it, the fixtures in tests/fixtures/settings, and the dotfiles settings command. Each
# bad-*.toml fixture's first line is "# expect: <the message it must fail with>". chezmoi runs with a
# throwaway HOME and config, so the real settings file is never read.

REPO="$BATS_TEST_DIRNAME/.."
FIXTURES="$BATS_TEST_DIRNAME/fixtures/settings"
CMD="$REPO/home/dot_local/libexec/dotfiles/executable_settings"

setup() {
  local tmp="${TMPDIR:-/tmp}"
  # no trailing slash (macOS's TMPDIR has one): chezmoi cleans paths, so a // in HOME never matches
  export HOME="$(mktemp -d "${tmp%/}/dotfiles-settings-XXXXXXXX")"
  export XDG_CONFIG_HOME="$HOME/.config"
  REAL_CHEZMOI="$(command -v chezmoi)"
  mkdir -p "$HOME/bin"
  # dotfiles settings calls chezmoi; this one reads the repo as its source, with a throwaway config and state.
  printf '#!/bin/sh\nexec "%s" --source "%s" --config "%s/none.toml" --persistent-state "%s/state.boltdb" "$@"\n' \
    "$REAL_CHEZMOI" "$REPO" "$HOME" "$HOME" > "$HOME/bin/chezmoi"
  chmod +x "$HOME/bin/chezmoi"
  export PATH="$HOME/bin:$PATH"
}

teardown() { case "${HOME:-}" in */dotfiles-settings-*) rm -rf "$HOME" ;; esac; }

settings() { # [file] : the partial's JSON for <file>, or for the default path
  local data='{}'
  [ -z "${1:-}" ] || data="{\"dotfilesSettingsFile\":\"$1\"}"
  chezmoi execute-template --override-data "$data" '{{ includeTemplate "dotfiles-settings" . }}'
}

@test "no settings file: every feature is off" {
  run settings
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.present, .comfyui.modelsDirs]' <<<"$output")" = '[false,[]]' ]
  # Comfy Desktop's folders still default to ~/ComfyUI; they apply only with comfyui among the workstation apps
  [ "$(jq -r .comfyui.root <<<"$output")" = "$HOME/ComfyUI" ]
  [ "$(jq -r .file <<<"$output")" = "$HOME/.config/dotfiles/settings.toml" ]
}

@test "the default path follows XDG_CONFIG_HOME, and ~/.config when it is unset or relative; check names it" {
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" path
  [ "$output" = "$HOME/xdg/dotfiles/settings.toml" ]
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" check
  [ "$output" = "dotfiles settings: no settings file at $HOME/xdg/dotfiles/settings.toml; every settings-file feature is off" ]
  for x in unset "" relative/dir; do
    if [ "$x" = unset ]; then run env -u XDG_CONFIG_HOME "$CMD" path; else XDG_CONFIG_HOME="$x" run "$CMD" path; fi
    [ "$output" = "$HOME/.config/dotfiles/settings.toml" ] || { echo "XDG_CONFIG_HOME=$x: $output"; false; }
    if [ "$x" = unset ]; then run env -u XDG_CONFIG_HOME "$CMD" check; else XDG_CONFIG_HOME="$x" run "$CMD" check; fi
    [ "$output" = "dotfiles settings: no settings file at $HOME/.config/dotfiles/settings.toml; every settings-file feature is off" ]
  done
  mkdir -p "$HOME/xdg/dotfiles"
  cp "$FIXTURES/minimal.toml" "$HOME/xdg/dotfiles/settings.toml"
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" check
  [ "$output" = "dotfiles settings: $HOME/xdg/dotfiles/settings.toml is valid (schema v1): 0 Comfy models folder(s)" ]
}

@test "the full example is valid and fills in the defaults" {
  run settings "$FIXTURES/ok.toml"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.comfyui.modelsDirs' <<<"$output")" = "[\"/var/mnt/nas/models\",\"$HOME/models-extra\"]" ]
  [ "$(jq -r .comfyui.root <<<"$output")" = "$HOME/AI/ComfyUI" ]
  [ "$(jq .browser.personalChrome <<<"$output")" = true ]
  [ "$(jq -c .agentSecrets <<<"$output")" = "{\"enabled\":true,\"tokenFile\":\"$HOME/.config/agent-secrets/op-sa-token\",\"writeVault\":\"Example Agents\"}" ]
}

@test "agent secrets are off unless the settings file has an agentSecrets table; the token file defaults under ~/.config" {
  run settings
  [ "$(jq -c .agentSecrets <<<"$output")" = "{\"enabled\":false,\"tokenFile\":\"$HOME/.config/agent-secrets/op-sa-token\",\"writeVault\":\"\"}" ]
  printf 'schemaVersion = 1\n[agentSecrets]\nwriteVault = "Example Agents"\n' > "$HOME/a.toml"
  run settings "$HOME/a.toml"
  [ "$(jq -c '[.agentSecrets.enabled, .agentSecrets.writeVault, .agentSecrets.tokenFile]' <<<"$output")" = "[true,\"Example Agents\",\"$HOME/.config/agent-secrets/op-sa-token\"]" ]
  printf 'schemaVersion = 1\n[agentSecrets]\nwriteVault = "Example Agents"\ntokenFile = "/srv/tokens/agent"\n' > "$HOME/a.toml"
  run settings "$HOME/a.toml"
  [ "$(jq -r .agentSecrets.tokenFile <<<"$output")" = /srv/tokens/agent ]
}

@test "personal Chrome attach is off unless the settings file turns it on" {
  run settings
  [ "$(jq .browser.personalChrome <<<"$output")" = false ]
  run settings "$FIXTURES/minimal.toml"
  [ "$(jq .browser.personalChrome <<<"$output")" = false ]
}

@test "each bad fixture fails with its own message" {
  local f want n=0
  for f in "$FIXTURES"/bad-*.toml; do
    want="$(sed -n '1s/^# expect: //p' "$f")"
    [ -n "$want" ] || { echo "$f has no expect line"; false; }
    run settings "$f"
    [ "$status" -ne 0 ] || { echo "$f: passed validation"; false; }
    [[ "$output" == *"$want"* ]] || { echo "$f: want: $want"; echo "got: $output"; false; }
    n=$((n + 1))
  done
  [ "$n" -ge 15 ]
}

@test "the example in docs/settings.md is valid and uses every v1 key" {
  sed -n '/^```toml$/,/^```$/p' "$REPO/docs/settings.md" | sed '1d;$d' > "$HOME/doc.toml"
  run settings "$HOME/doc.toml"
  [ "$status" -eq 0 ]
  doc_keys="$(grep -oE '^[a-zA-Z]+ *=' "$HOME/doc.toml" | tr -d ' =' | LC_ALL=C sort -u | paste -sd ' ' -)"
  [ "$doc_keys" = "modelsDirs personalChrome root schemaVersion tokenFile writeVault" ]
}

@test "dotfiles settings check prints one line: what is on, nothing set, or the one problem" {
  run "$CMD" check
  [ "$status" -eq 0 ]
  [ "$output" = "dotfiles settings: no settings file at $HOME/.config/dotfiles/settings.toml; every settings-file feature is off" ]
  run "$CMD" check "$FIXTURES/ok.toml"
  [ "$status" -eq 0 ]
  [ "$output" = "dotfiles settings: $FIXTURES/ok.toml is valid (schema v1): 2 Comfy models folder(s), personal Chrome attach allowed, agent secrets on" ]
  run "$CMD" check "$FIXTURES/bad-browser-type.toml"
  [ "$status" -eq 1 ]
  [ "$output" = "dotfiles settings ($FIXTURES/bad-browser-type.toml): browser.personalChrome must be true or false, not yes" ]
  run "$CMD" check "$FIXTURES/bad-syntax.toml"
  [ "$status" -eq 1 ]
  [[ "$output" == "dotfiles settings ($FIXTURES/bad-syntax.toml): toml: line 4"* ]] || false
  run "$CMD" check "$HOME/missing.toml"
  [ "$status" -eq 2 ]
}

@test "check --sources says which source set the key a problem names (dotfiles apply)" {
  printf 'schemaVersion = 1\n[comfyui]\nroot = "relative"\n[browser]\npersonalChrome = "yes"\n' > "$HOME/merged.toml"
  printf 'comfyui.root\textension video\nbrowser.personalChrome\textension b\n' > "$HOME/sources.tsv"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [ "$status" -eq 1 ]
  [ "$output" = "dotfiles settings ($HOME/merged.toml): comfyui.root must be an absolute or ~/ folder path, not relative (set by extension video)" ]
  sed -i.bak '/^root = /d' "$HOME/merged.toml"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [ "$output" = "dotfiles settings ($HOME/merged.toml): browser.personalChrome must be true or false, not yes (set by extension b)" ]
  # a problem with a whole table names every source of it
  printf 'schemaVersion = 1\n[agentSecrets]\ntokenFile = "/srv/token"\n' > "$HOME/merged.toml"
  printf 'agentSecrets.tokenFile\textension a\n' > "$HOME/sources.tsv"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [[ "$output" == *"agentSecrets.writeVault is missing: name the vault agent-secret writes to (set by extension a)" ]] || false
  # a key no source set: the message alone; and --sources is only for check, with a file
  printf 'schemaVersion = 1\nfoo = 1\n' > "$HOME/merged.toml"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [[ "$output" == *'unknown key "foo" (schema v1 keys: schemaVersion, comfyui, browser, agentSecrets)' ]] || false
  run "$CMD" show "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [ "$status" -eq 2 ]
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/missing.tsv"
  [ "$status" -eq 2 ]
}

@test "dotfiles settings reads the default file, and show prints what apply reads" {
  mkdir -p "$HOME/.config/dotfiles"
  cp "$FIXTURES/bad-version.toml" "$HOME/.config/dotfiles/settings.toml"
  run "$CMD"
  [ "$status" -eq 1 ]
  [ "$output" = "dotfiles settings ($HOME/.config/dotfiles/settings.toml): schemaVersion 2 is not supported by this dotfiles version (it reads 1)" ]
  cp "$FIXTURES/ok.toml" "$HOME/.config/dotfiles/settings.toml"
  run "$CMD" show
  [ "$status" -eq 0 ]
  [ "$(jq -r .agentSecrets.writeVault <<<"$output")" = "Example Agents" ]
}

@test "dotfiles settings runs the settings tool" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  run --separate-stderr "$REPO/home/dot_local/bin/executable_dotfiles" settings check "$FIXTURES/minimal.toml"
  [ "$status" -eq 0 ]
  [[ "$output" == "dotfiles settings: $FIXTURES/minimal.toml is valid (schema v1)"* ]] || false
  [ -z "$stderr" ]
}
