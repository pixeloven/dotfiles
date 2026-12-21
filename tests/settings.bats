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
  [ "$(jq -c '[.present, .nfsShares, .cache, .comfyui.modelsDirs]' <<<"$output")" = '[false,[],false,[]]' ]
  # Comfy Desktop's folders still default to ~/ComfyUI; they apply only with comfyui among the workstation apps
  [ "$(jq -r .comfyui.root <<<"$output")" = "$HOME/ComfyUI" ]
  [ "$(jq -r .file <<<"$output")" = "$HOME/.config/dotfiles/settings.toml" ]
}

@test "the default path follows XDG_CONFIG_HOME, and ~/.config when it is unset or relative; check names it" {
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" path
  [ "$output" = "$HOME/xdg/dotfiles/settings.toml" ]
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" check
  [ "$output" = "dotfiles settings: no settings file at $HOME/xdg/dotfiles/settings.toml; every settings-file feature is off; an OpenClaw policy folder, where one exists, is on regardless" ]
  for x in unset "" relative/dir; do
    if [ "$x" = unset ]; then run env -u XDG_CONFIG_HOME "$CMD" path; else XDG_CONFIG_HOME="$x" run "$CMD" path; fi
    [ "$output" = "$HOME/.config/dotfiles/settings.toml" ] || { echo "XDG_CONFIG_HOME=$x: $output"; false; }
    if [ "$x" = unset ]; then run env -u XDG_CONFIG_HOME "$CMD" check; else XDG_CONFIG_HOME="$x" run "$CMD" check; fi
    [ "$output" = "dotfiles settings: no settings file at $HOME/.config/dotfiles/settings.toml; every settings-file feature is off; an OpenClaw policy folder, where one exists, is on regardless" ]
  done
  mkdir -p "$HOME/xdg/dotfiles"
  cp "$FIXTURES/minimal.toml" "$HOME/xdg/dotfiles/settings.toml"
  XDG_CONFIG_HOME="$HOME/xdg" run "$CMD" check
  [ "$output" = "dotfiles settings: $HOME/xdg/dotfiles/settings.toml is valid (schema v1): 0 NFS share(s), 0 Comfy models folder(s)" ]
}

@test "the full example is valid and fills in the defaults" {
  run settings "$FIXTURES/ok.toml"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.nfsShares[0]' <<<"$output")" = '{"cache":true,"export":"/export/models","mode":"ro","mountPoint":"/var/mnt/nas/models","server":"nas.example.lan"}' ]
  # mode and cache default to rw and false
  [ "$(jq -c '.nfsShares[1]' <<<"$output")" = '{"cache":false,"export":"/export/media","mode":"rw","mountPoint":"/var/mnt/nas/media","server":"192.0.2.10"}' ]
  [ "$(jq -c '.fscache' <<<"$output")" = '{"bcull":25,"brun":30,"bstop":20,"dir":"/var/cache/fscache","fcull":10,"frun":15,"fstop":5}' ]
  [ "$(jq -c '.comfyui.modelsDirs' <<<"$output")" = "[\"/var/mnt/nas/models\",\"$HOME/models-extra\"]" ]
  [ "$(jq -r .comfyui.root <<<"$output")" = "$HOME/AI/ComfyUI" ]
  [ "$(jq .cache <<<"$output")" = true ]
  [ "$(jq .browser.personalChrome <<<"$output")" = true ]
  [ "$(jq -r .openclaw.policyDir <<<"$output")" = "$HOME/.config/dotfiles/openclaw" ]
  [ "$(jq -c .agentSecrets <<<"$output")" = "{\"enabled\":true,\"tokenFile\":\"$HOME/.config/agent-secrets/op-sa-token\",\"writeVault\":\"Example Agents\"}" ]
}

@test "the OpenClaw policy folder defaults under the config home, and openclaw.policyDir moves it" {
  run settings
  [ "$(jq -r .openclaw.policyDir <<<"$output")" = "$HOME/.config/dotfiles/openclaw" ]
  printf 'schemaVersion = 1\n[openclaw]\npolicyDir = "~/ocpolicy"\n' > "$HOME/a.toml"
  run settings "$HOME/a.toml"
  [ "$(jq -r .openclaw.policyDir <<<"$output")" = "$HOME/ocpolicy" ]
  XDG_CONFIG_HOME="$HOME/xdg" run settings
  [ "$(jq -r .openclaw.policyDir <<<"$output")" = "$HOME/xdg/dotfiles/openclaw" ]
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

@test "the fscache defaults are 30/25/20 percent of free space and of free files on the cache's filesystem" {
  run settings "$FIXTURES/minimal.toml"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.present, .fscache]' <<<"$output")" = '[true,{"bcull":25,"brun":30,"bstop":20,"dir":"/var/cache/fscache","fcull":25,"frun":30,"fstop":20}]' ]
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
  [ "$doc_keys" = "bcull brun bstop cache dir export fcull frun fstop mode modelsDirs mountPoint personalChrome policyDir root schemaVersion server tokenFile writeVault" ]
}

@test "dotfiles settings check prints one line: what is on, nothing set, or the one problem" {
  run "$CMD" check
  [ "$status" -eq 0 ]
  [ "$output" = "dotfiles settings: no settings file at $HOME/.config/dotfiles/settings.toml; every settings-file feature is off; an OpenClaw policy folder, where one exists, is on regardless" ]
  run "$CMD" check "$FIXTURES/ok.toml"
  [ "$status" -eq 0 ]
  [ "$output" = "dotfiles settings: $FIXTURES/ok.toml is valid (schema v1): 2 NFS share(s), FS-Cache on, 2 Comfy models folder(s), personal Chrome attach allowed, agent secrets on" ]
  run "$CMD" check "$FIXTURES/bad-mode.toml"
  [ "$status" -eq 1 ]
  [ "$output" = "dotfiles settings ($FIXTURES/bad-mode.toml): nfsShares[0].mode must be rw or ro, not rx" ]
  run "$CMD" check "$FIXTURES/bad-syntax.toml"
  [ "$status" -eq 1 ]
  [[ "$output" == "dotfiles settings ($FIXTURES/bad-syntax.toml): toml: line 4"* ]] || false
  run "$CMD" check "$HOME/missing.toml"
  [ "$status" -eq 2 ]
}

@test "check --sources says which source set the key a problem names (dotfiles apply)" {
  printf 'schemaVersion = 1\n[comfyui]\nroot = "relative"\nmodelsDirs = ["/srv/a"]\n[[nfsShares]]\nserver = "nas.example.lan"\nexport = "/x"\nmountPoint = "/var/mnt/a"\n[[nfsShares]]\nserver = "nas.example.lan"\nexport = "/y"\nmountPoint = "/var/mnt/b"\nmode = "rx"\n' > "$HOME/merged.toml"
  printf 'comfyui.root\textension video\ncomfyui.modelsDirs\textension a, extension b\nnfsShares[0]\textension a\nnfsShares[1]\textension b\n' > "$HOME/sources.tsv"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [ "$status" -eq 1 ]
  [ "$output" = "dotfiles settings ($HOME/merged.toml): nfsShares[1].mode must be rw or ro, not rx (set by extension b)" ]
  sed -i.bak '/mode = "rx"/d' "$HOME/merged.toml"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [ "$output" = "dotfiles settings ($HOME/merged.toml): comfyui.root must be an absolute or ~/ folder path, not relative (set by extension video)" ]
  # a problem with a whole table names every source of it
  printf 'schemaVersion = 1\n[fscache]\nbrun = 10\nbcull = 20\n' > "$HOME/merged.toml"
  printf 'fscache.brun\textension a\nfscache.bcull\tsettings.local.toml\n' > "$HOME/sources.tsv"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [[ "$output" == *"fscache needs bstop < bcull < brun, not 20, 20 and 10 (set by extension a, settings.local.toml)" ]] || false
  # a key no source set: the message alone; and --sources is only for check, with a file
  printf 'schemaVersion = 1\nfoo = 1\n' > "$HOME/merged.toml"
  run "$CMD" check "$HOME/merged.toml" --sources "$HOME/sources.tsv"
  [[ "$output" == *'unknown key "foo" (schema v1 keys: schemaVersion, nfsShares, fscache, comfyui, browser, agentSecrets, openclaw)' ]] || false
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
  [ "$(jq -r '.nfsShares[0].server' <<<"$output")" = nas.example.lan ]
}

@test "dotfiles settings runs it; the old name dotfiles-settings still does, for one release, and says so on stderr" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  local bin="$REPO/home/dot_local/bin"
  run --separate-stderr "$bin/executable_dotfiles" settings check "$FIXTURES/minimal.toml"
  [ "$status" -eq 0 ]
  [[ "$output" == "dotfiles settings: $FIXTURES/minimal.toml is valid (schema v1)"* ]]
  [ -z "$stderr" ]
  local want="$output"
  run --separate-stderr "$bin/executable_dotfiles-settings" check "$FIXTURES/minimal.toml"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ "$stderr" = "dotfiles-settings: deprecated, and gone in the next release; use: dotfiles settings check $FIXTURES/minimal.toml" ]
  run --separate-stderr "$bin/executable_dotfiles-settings" path
  [ "$output" = "$HOME/.config/dotfiles/settings.toml" ]
}
