#!/usr/bin/env bats

REAL_REPO="$BATS_TEST_DIRNAME/.."

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config"
  R="$TMP/repo"
  mkdir -p "$HOME" "$R/bin" "$R/lib" "$R/home/dot_config/ghostty" "$R/home/.chezmoiscripts" "$TMP/stub"
  cp "$REAL_REPO/bin/drift" "$R/bin/drift"
  cp "$REAL_REPO/lib/denylist.txt" "$REAL_REPO/lib/claude-hooks.fragment.json" "$R/lib/"
  : > "$R/lib/drift-ignore.txt"
  cp "$REAL_REPO/.chezmoiroot" "$REAL_REPO/home/.chezmoiignore" "$R/" 2>/dev/null || true
  mv "$R/.chezmoiignore" "$R/home/.chezmoiignore"
  # .chezmoiignore reads the settings file through these partials (docs/settings.md)
  mkdir -p "$R/home/.chezmoitemplates"
  cp "$REAL_REPO"/home/.chezmoitemplates/dotfiles-settings* "$R/home/.chezmoitemplates/"
  # The tool sets drift checks come from lib/toolsets.txt, through the partial the install scripts use.
  cp "$REAL_REPO/home/.chezmoitemplates/toolsets-tools" "$R/home/.chezmoitemplates/"
  cp "$REAL_REPO/lib/toolsets.txt" "$R/lib/"
  cp "$REAL_REPO/home/.chezmoiscripts/run_onchange_after_20-gitconfig.sh" "$R/home/.chezmoiscripts/"
  echo 'theme = x' > "$R/home/dot_config/ghostty/config.ghostty"
  printf 'brew "bat"\ncask "ghostty"\n' > "$R/Brewfile"

  # Stub brew: everything in the Brewfile is installed, nothing extra.
  cat > "$TMP/stub/brew" <<'STUB'
#!/bin/sh
case "$*" in
  "leaves --installed-on-request") printf '%s\n' bat $STUB_EXTRA_FORMULA ;;
  "list --cask") printf '%s\n' ghostty $STUB_EXTRA_CASK ;;
  "list --formula") printf '%s\n' bat $STUB_EXTRA_FORMULA ;;
  "--prefix") echo "$HOME/no-brew-prefix" ;;
  "bundle list --all --file="*) printf 'bat\nghostty\n'
    # The Brewfile's kubectl tool, read through the variable the real Brewfile checks.
    case ",$HOMEBREW_DOTFILES_TOOLS," in *,all,*|*,kubectl,*) echo kubernetes-cli ;; esac
    exit 0 ;;
  "bundle check --verbose --no-upgrade --file="*)
    # Like Homebrew 7, the missing-package lines go to stderr. kubernetes-cli is never installed.
    case ",$HOMEBREW_DOTFILES_TOOLS," in
      *,all,*|*,kubectl,*) echo "→ Formula kubernetes-cli needs to be installed." >&2; exit 1 ;;
    esac
    [ -n "$STUB_MISSING" ] && { echo "→ Formula $STUB_MISSING needs to be installed." >&2; exit 1; }
    echo "The Brewfile's dependencies are satisfied." ;;
esac
STUB
  chmod +x "$TMP/stub/brew"
  export PATH="$TMP/stub:$PATH"
  unset STUB_EXTRA_FORMULA STUB_EXTRA_CASK STUB_MISSING

  chezmoi --source "$R" --config "$TMP/chezmoi.toml" --persistent-state "$TMP/state.boltdb" apply --exclude scripts
  sh "$R/home/.chezmoiscripts/run_onchange_after_20-gitconfig.sh"
  mkdir -p "$HOME/.claude"
  jq '{hooks: .hooks}' "$R/lib/claude-hooks.fragment.json" > "$HOME/.claude/settings.json"
  export DRIFT_CHEZMOI_ARGS="--source $R --config $TMP/chezmoi.toml --persistent-state $TMP/state.boltdb"
}

teardown() { rm -rf "$TMP"; }

@test "clean state prints nothing" {
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "in-place edit reported as edited" {
  echo 'font-size = 20' >> "$HOME/.config/ghostty/config.ghostty"
  run "$R/bin/drift"
  [[ "$output" == *$'edited\t.config/ghostty/config.ghostty'* ]] || false
}

@test "hand-edited owned hook reported as owned-key" {
  jq '.hooks.Stop[0].hooks[0].command = "echo hi"' "$HOME/.claude/settings.json" > "$TMP/s" && mv "$TMP/s" "$HOME/.claude/settings.json"
  run "$R/bin/drift"
  [[ "$output" == *$'owned-key\t~/.claude/settings.json hooks.Stop'* ]] || false
}

@test "changed git key reported as owned-key" {
  git config --global delta.side-by-side true
  run "$R/bin/drift"
  [[ "$output" == *$'owned-key\t~/.gitconfig delta.side-by-side'* ]] || false
}

@test "new ghostty file reported as untracked-config" {
  mkdir -p "$HOME/.config/ghostty/shaders"
  echo shader > "$HOME/.config/ghostty/shaders/crt.glsl"
  run "$R/bin/drift"
  [[ "$output" == *$'untracked-config\t.config/ghostty/shaders/crt.glsl'* ]] || false
}

@test "drift never proposes a denylisted path" {
  mkdir -p "$HOME/.config/herdr"
  : > "$HOME/.config/herdr/herdr.sock"
  : > "$HOME/.config/herdr/herdr-server.log"
  ln -s /nonexistent/agent.sock "$HOME/.config/herdr/herdr.sock.agent"
  mkdir -p "$HOME/.config/herdr/session-snapshots"
  echo '{}' > "$HOME/.config/herdr/session-snapshots/session-1-0.json"
  echo 'export X=1' > "$HOME/.zshrc"
  run "$R/bin/drift"
  [[ "$output" != *herdr.sock* ]] || false
  [[ "$output" != *session-snapshots* ]] || false
  [[ "$output" != *.log* ]] || false
  [[ "$output" != *zshrc* ]] || false
}

@test "package installed by hand reported as pkg-extra" {
  export STUB_EXTRA_FORMULA=htop
  run "$R/bin/drift"
  [[ "$output" == *$'pkg-extra\thtop'* ]] || false
}

@test "ignored package not reported" {
  export STUB_EXTRA_FORMULA=htop
  echo htop > "$R/lib/drift-ignore.txt"
  run "$R/bin/drift"
  [ -z "$output" ]
}

@test "missing package reported as pkg-missing, from brew's stderr" {
  export STUB_MISSING=glow
  run "$R/bin/drift"
  [[ "$output" == *$'pkg-missing\tglow'* ]] || false
  run "$R/bin/drift" --summary
  [ "$output" = "dotfiles: 1 changes not codified - run /codify" ]
}

@test "a tool from a tool set that is off is never pkg-extra" {
  export STUB_EXTRA_FORMULA=kubernetes-cli
  run "$R/bin/drift"
  [ -z "$output" ]
  printf '[data]\ntoolsets = ["terraform"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [ -z "$output" ]
}

@test "a tool set's missing tools are pkg-missing only while the set is on, and the tool not left out" {
  printf '[data]\ntoolsets = ["cluster-ops"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'pkg-missing\tkubernetes-cli\tHOMEBREW_DOTFILES_TOOLS=kubectl,helm,argocd,talosctl,omnictl brew bundle'* ]] || false
  # An old set name stands for the tools it always had.
  printf '[data]\ntoolsets = ["kubernetes"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'pkg-missing\tkubernetes-cli\tHOMEBREW_DOTFILES_TOOLS=kubectl,helm,argocd brew bundle'* ]] || false
  printf '[data]\ntoolsets = ["cluster-ops"]\ntoolsetsExclude = ["kubectl"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *kubernetes-cli* ]] || false
  printf '[data]\ntoolsets = []\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *kubernetes-cli* ]] || false
}

@test "before re-init, opsTools = true still turns on every tool set" {
  printf '[data]\nopsTools = true\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'pkg-missing\tkubernetes-cli\tHOMEBREW_DOTFILES_TOOLS=kubectl,helm,argocd,talosctl,omnictl,terraform,'* ]] || false
  printf '[data]\nopsTools = false\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [ -z "$output" ]
}

@test "installTarget distrobox checks no packages outside a container" {
  export STUB_MISSING=glow DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv"
  printf '[data]\ninstallTarget = "distrobox"\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *pkg-missing* ]] || false
  touch "$TMP/containerenv"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$R/bin/drift"
  [[ "$output" == *$'pkg-missing\tglow'* ]] || false
}

@test "summary is one line or empty" {
  run "$R/bin/drift" --summary
  [ -z "$output" ]
  export STUB_EXTRA_FORMULA=htop
  echo 'font-size = 20' >> "$HOME/.config/ghostty/config.ghostty"
  run "$R/bin/drift" --summary
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 1 ]
  [[ "$output" == "dotfiles: 2 changes not codified - run /codify" ]] || false
}

@test "hook mode emits a user-visible systemMessage only when drifted" {
  run "$R/bin/drift" --hook
  [ -z "$output" ]
  echo 'font-size = 20' >> "$HOME/.config/ghostty/config.ghostty"
  run "$R/bin/drift" --hook
  [ "$(jq -r '.systemMessage' <<<"$output")" = "dotfiles: 1 changes not codified - run /codify" ]
}

@test "a changed Codex theme is reported as owned-key" {
  cp "$REAL_REPO/lib/codex-owned-keys.txt" "$REAL_REPO/lib/toml-set.sh" "$R/lib/"
  printf '#!/bin/sh\n' > "$TMP/stub/codex"; chmod +x "$TMP/stub/codex"
  mkdir -p "$HOME/.codex"
  printf '[tui]\ntheme = "dracula"\n' > "$HOME/.codex/config.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'owned-key\t~/.codex/config.toml tui.theme'* ]] || false
  printf '[tui]\ntheme = "catppuccin-mocha"\n' > "$HOME/.codex/config.toml"
  run "$R/bin/drift"
  [[ "$output" != *"tui.theme"* ]] || false
}

@test "drift never proposes Codex's login or config" {
  mkdir -p "$HOME/.config/glow"
  echo '{}' > "$HOME/.config/glow/auth.json"
  run "$R/bin/drift"
  [[ "$output" != *auth.json* ]] || false
}

@test "a new glow style file is reported as untracked-config" {
  mkdir -p "$HOME/.config/glow"
  echo '{}' > "$HOME/.config/glow/extra.json"
  run "$R/bin/drift"
  [[ "$output" == *$'untracked-config\t.config/glow/extra.json'* ]] || false
}

@test "a missing Codex hook is reported as owned-key" {
  cp "$REAL_REPO/lib/codex-hooks.fragment.json" "$R/lib/"
  printf '#!/bin/sh\n' > "$TMP/stub/codex"; chmod +x "$TMP/stub/codex"
  mkdir -p "$HOME/.codex"
  jq '{hooks: .hooks}' "$R/lib/codex-hooks.fragment.json" > "$HOME/.codex/hooks.json"
  run "$R/bin/drift"
  [[ "$output" != *"codex/hooks.json"* ]] || false
  jq 'del(.hooks.Stop)' "$HOME/.codex/hooks.json" > "$TMP/h.json" && mv "$TMP/h.json" "$HOME/.codex/hooks.json"
  run "$R/bin/drift"
  [[ "$output" == *$'owned-key\t~/.codex/hooks.json hooks.Stop'* ]] || false
}

@test "a missing ~/.zshrc source line is reported as owned-key" {
  cp "$REAL_REPO/home/.chezmoiscripts/run_onchange_after_40-zshrc-source.sh" "$R/home/.chezmoiscripts/"
  echo 'export X=1' > "$HOME/.zshrc"
  run "$R/bin/drift"
  [[ "$output" == *$'owned-key\t~/.zshrc dotfiles source line'* ]] || false
  remedy="$(grep 'zshrc dotfiles source line' <<<"$output" | cut -f3)"
  (cd "$R" && eval "$remedy")
  run "$R/bin/drift"
  [[ "$output" != *zshrc* ]] || false
}

@test "a new file in ~/.config/zsh is reported as untracked-config" {
  mkdir -p "$HOME/.config/zsh"
  echo 'alias x=y' > "$HOME/.config/zsh/extra.zsh"
  run "$R/bin/drift"
  [[ "$output" == *$'untracked-config\t.config/zsh/extra.zsh'* ]] || false
}

@test "a shell drop-in in ~/.config/zsh/conf.d is never reported: it is yours or an extension's" {
  mkdir -p "$HOME/.config/zsh/conf.d"
  echo 'alias x=y' > "$HOME/.config/zsh/conf.d/mine.zsh"
  run "$R/bin/drift"
  [[ "$output" != *conf.d* ]] || false
}

@test "the ignore file's per-OS blocks follow the OS" {
  mkdir -p "$HOME/.config/glow" "$HOME/Library/Preferences/glow"
  echo 'pager: true' > "$HOME/.config/glow/glow.yml"
  echo 'pager: true' > "$HOME/Library/Preferences/glow/glow.yml"
  base="$DRIFT_CHEZMOI_ARGS"
  DRIFT_CHEZMOI_ARGS="$base --override-data {\"chezmoi\":{\"os\":\"darwin\"}}" run "$R/bin/drift"
  [[ "$output" == *$'untracked-config\tLibrary/Preferences/glow/glow.yml'* ]] || false
  [[ "$output" != *.config/glow/glow.yml* ]] || false
  DRIFT_CHEZMOI_ARGS="$base --override-data {\"chezmoi\":{\"os\":\"linux\"}}" run "$R/bin/drift"
  [[ "$output" == *$'untracked-config\t.config/glow/glow.yml'* ]] || false
  [[ "$output" != *Library* ]] || false
}

@test "drift reports nothing about an operator home, even with the retired operator keys set" {
  # The maintainer's ask: dotfiles no longer manages the classic operator's persona selection.
  OP="$TMP/op"
  mkdir -p "$OP/bin" "$OP/config"
  printf '#!/bin/sh\nexit 0\n' > "$OP/bin/po-theme.sh"
  chmod +x "$OP/bin/po-theme.sh"
  echo nautical > "$OP/config/po-theme"
  cp "$REAL_REPO/lib/operator-persona.sh" "$R/lib/" 2>/dev/null || true # whatever the real repo still has
  printf '[data]\noperatorPersona = "operator"\noperatorHome = "%s"\n' "$OP" > "$TMP/chezmoi.toml"
  # The brew stub's missing package is the marker, so the test never loads real plugin configuration.
  export STUB_MISSING=glow
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'pkg-missing\tglow'* ]] || false
  [[ "$output" != *settings-invalid* && "$output" != *po-theme* && "$output" != *"$OP"* ]] || false
}

@test "agent plugins: a missing plugin is plugin-missing, unless agentPlugins = false" {
  cp "$REAL_REPO/lib/agent-plugins.sh" "$REAL_REPO/lib/agent-plugins.txt" "$R/lib/"
  unset CLAUDE_CONFIG_DIR CODEX_HOME PI_CODING_AGENT_DIR
  printf '#!/bin/sh\necho "[]"\n' > "$TMP/stub/claude"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stub/codex"
  printf '#!/bin/sh\n' > "$TMP/stub/pi"
  chmod +x "$TMP/stub/claude" "$TMP/stub/codex" "$TMP/stub/pi"
  run "$R/bin/drift"
  [[ "$output" == *$'plugin-missing\tclaude crew@pixeloven\tdotfiles apply'* ]] || false
  [[ "$output" == *$'plugin-missing\tcodex crew@pixeloven\tdotfiles apply'* ]] || false
  [[ "$output" == *$'plugin-missing\tpi crew@pixeloven\tdotfiles apply'* ]] || false
  printf '[data]\nagentPlugins = false\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *plugin-* ]] || false
}

@test "impeccable: a missing skill is skill-missing, unless agentPlugins = false" {
  cp "$REAL_REPO/lib/impeccable.sh" "$REAL_REPO/lib/impeccable.txt" "$R/lib/"
  for t in claude codex pi; do printf '#!/bin/sh\n' > "$TMP/stub/$t"; chmod +x "$TMP/stub/$t"; done
  mkdir -p "$HOME/.claude/skills/impeccable"
  printf -- '---\nname: impeccable\nversion: 0.0.1\n---\n' > "$HOME/.claude/skills/impeccable/SKILL.md"
  run "$R/bin/drift"
  [[ "$output" == *$'skill-behind\tclaude impeccable@'* ]] || false
  [[ "$output" == *$'skill-missing\tcodex impeccable@'*$'\tdotfiles apply'* ]] || false
  [[ "$output" == *$'skill-missing\tpi impeccable@'* ]] || false
  printf '[data]\nagentPlugins = false\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *skill-* ]] || false
}

@test "agent-tooling: its tools are agent-dev-missing only while the set is on, less the ones left out" {
  cp "$REAL_REPO/lib/agent-dev.sh" "$REAL_REPO/lib/agent-dev.txt" "$R/lib/"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stub/fnm" # no default Node
  chmod +x "$TMP/stub/fnm"
  run "$R/bin/drift"
  [[ "$output" != *agent-dev-* ]] || false
  printf '[data]\ntoolsets = ["agent-tooling"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'agent-dev-missing\tno-mistakes '*"($HOME/.no-mistakes/bin/no-mistakes)"$'\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-dev-missing\ttreehouse '* ]] || false
  [[ "$output" == *$'agent-dev-missing\tgh-axi '*$' (npm -g)\tfnm install 22 && fnm default 22, then dotfiles apply'* ]] || false
  # The old name agent-dev still turns them on; toolsetsExclude leaves single tools out.
  printf '[data]\ntoolsets = ["agent-dev"]\ntoolsetsExclude = ["treehouse", "gh-axi"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'agent-dev-missing\tno-mistakes '* ]] || false
  [[ "$output" == *$'agent-dev-missing\ttasks-axi '* ]] || false
  [[ "$output" != *treehouse* ]] || false
  [[ "$output" != *gh-axi* ]] || false
  printf '[data]\ntoolsets = []\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" != *agent-dev-* ]] || false
}

@test "agent-secrets: its install, guard rails and token file are checked only while the settings file has agentSecrets" {
  cp "$REAL_REPO/lib/agent-secrets.sh" "$REAL_REPO/lib/agent-secrets.txt" "$REAL_REPO"/lib/agent-secrets-*.fragment.json "$R/lib/"
  mkdir -p "$R/home/dot_local/libexec/agent-secrets"
  cp "$REAL_REPO/home/dot_local/libexec/agent-secrets/common.sh" "$R/home/dot_local/libexec/agent-secrets/"
  run "$R/bin/drift"
  [[ "$output" != *agent-secrets-* ]] || false
  mkdir -p "$XDG_CONFIG_HOME/dotfiles"
  printf 'schemaVersion = 1\n[agentSecrets]\nwriteVault = "Example Agents"\ntokenFile = "~/agent-token"\n' > "$XDG_CONFIG_HOME/dotfiles/settings.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'agent-secrets-missing\t1Password CLI '*$'\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-secrets-guard\t~/.claude/settings.json op guard hook and deny rules\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-secrets-token\t'"$HOME/agent-token"$'\tno token file at '* ]] || false
  rm "$XDG_CONFIG_HOME/dotfiles/settings.toml"
  run "$R/bin/drift"
  [[ "$output" != *agent-secrets-* ]] || false
}

@test "openclaw: a policy folder adds its rows to drift; without one, drift says nothing about OpenClaw" {
  cp "$REAL_REPO/lib/openclaw.sh" "$R/lib/"
  run "$R/bin/drift"
  [[ "$output" != *openclaw* ]] || false
  # the default folder, under the settings file's config home
  mkdir -p "$XDG_CONFIG_HOME/dotfiles/openclaw" "$TMP/oc"
  printf '{"schemaVersion":1,"config":{"session":{"scope":"per-sender"}}}\n' > "$XDG_CONFIG_HOME/dotfiles/openclaw/policy.json"
  cat > "$TMP/oc/openclaw" <<'STUB'
#!/bin/sh
echo '{"scope":"global"}'
STUB
  chmod +x "$TMP/oc/openclaw"
  OPENCLAW_CLI="$TMP/oc/openclaw" run "$R/bin/drift"
  [[ "$output" == *$'openclaw-policy\tsession.scope\tdotfiles openclaw apply (have "global", want "per-sender")'* ]] || false
  # a CLI that cannot be reached is a row, not a pass
  OPENCLAW_CLI="$TMP/oc/missing" run "$R/bin/drift"
  [[ "$output" == *$'openclaw-probe-failed\topenclaw config get session\t'* ]] || false
  OPENCLAW_CLI="$TMP/oc/openclaw" run "$R/bin/drift" --json
  [ "$(jq -r '.[0].kind' <<<"$output")" = openclaw-policy ]
  # a check that dies before printing a row is a probe-failed row, never silence
  printf '#!/bin/sh\necho "chezmoi not found" >&2\nexit 1\n' > "$R/lib/openclaw.sh"
  run "$R/bin/drift"
  [[ "$output" == *$'openclaw-probe-failed\tdotfiles openclaw check\texit 1: chezmoi not found'* ]] || false
}

@test "edited template source suggests chezmoi edit, not re-add" {
  mkdir -p "$R/home/dot_config/herdr"
  echo 'name = "x"' > "$R/home/dot_config/herdr/config.toml.tmpl"
  chezmoi --source "$R" --config "$TMP/chezmoi.toml" --persistent-state "$TMP/state.boltdb" apply --exclude scripts
  echo 'name = "y"' > "$HOME/.config/herdr/config.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'edited\t.config/herdr/config.toml\tchezmoi edit ~/.config/herdr/config.toml'* ]] || false
  [[ "$output" == *$'edited\t.config/ghostty/config.ghostty'* ]] && false
  echo 'font-size = 20' >> "$HOME/.config/ghostty/config.ghostty"
  run "$R/bin/drift"
  [[ "$output" == *$'edited\t.config/ghostty/config.ghostty\tchezmoi re-add ~/.config/ghostty/config.ghostty'* ]] || false
}

workstation_repo() { # the app catalog and its manager, as in the real repo, without this machine's apps
  local d keep="" t dirs
  cp "$REAL_REPO/lib/workstation-apps.tsv" "$REAL_REPO/lib/workstation-apps.sh" "$REAL_REPO/lib/root-steps.sh" "$REAL_REPO/lib/cli-upgrade.sh" "$R/lib/"
  for t in chezmoi jq git; do ln -sf "$(command -v "$t")" "$TMP/stub/$t"; done
  # No apt packages are installed here, whatever this machine has.
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stub/dpkg-query"; chmod +x "$TMP/stub/dpkg-query"
  IFS=: read -ra dirs <<<"$PATH"
  for d in "${dirs[@]}"; do
    [ "$d" = "$TMP/stub" ] || { [ ! -e "$d/herdr" ] && [ ! -e "$d/claude" ] && [ ! -e "$d/codex" ]; } || continue
    keep="$keep${keep:+:}$d"
  done
  export PATH="$keep"
  export DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv"
}

@test "an installed but unselected workstation app is app-unselected, not pkg-extra" {
  workstation_repo
  export STUB_EXTRA_FORMULA=herdr
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" != *$'pkg-extra\therdr'* ]] || false
  [[ "$output" == *$'app-unselected\therdr-cli\tdotfiles apps enable herdr-cli (or /codify)'* ]] || false
}

@test "a selected workstation app that isn't installed is app-missing; a retired one is app-retired" {
  workstation_repo
  printf '[data]\nworkstationApps = ["herdr-cli", "gone-app"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-missing\therdr-cli\tdotfiles apps install herdr-cli'* ]] || false
  [[ "$output" == *$'app-retired\tgone-app\tdotfiles apps disable gone-app'* ]] || false
  export STUB_EXTRA_FORMULA=herdr
  run "$R/bin/drift"
  [[ "$output" != *app-missing* ]] || false
}

@test "an installed claude-code cask meets the claude-code@latest row: no app-missing, no pkg-extra" {
  workstation_repo
  printf '[data]\nworkstationApps = ["claude-code"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'app-missing\tclaude-code'* ]] || false
  export STUB_EXTRA_CASK=claude-code
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" != *app-missing* ]] || false
  [[ "$output" != *pkg-extra* ]] || false
}

@test "a selected app older than its catalog pin is app-outdated, with the command that brings it to the pin" {
  workstation_repo
  export DOTFILES_APPS_OS=linux DOTFILES_APPS_ARCH=x86_64
  printf '[data]\nworkstationApps = ["comfyui"]\n' > "$TMP/chezmoi.toml"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/stub/apt-get"; chmod +x "$TMP/stub/apt-get"
  cat > "$TMP/stub/dpkg-query" <<'STUB'
#!/bin/sh
case "$*" in *Version*) printf '%s' "$STUB_DEB_VERSION" ;; *) printf 'install ok installed' ;; esac
STUB
  export STUB_DEB_VERSION=1.1.9-2611063zxyb71c9
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-outdated\tcomfyui 1.1.9\tolder than the pinned 1.2.5: sudo apt-get update && sudo apt-get install --only-upgrade comfyui-desktop-2'* ]] || false
  run "$R/bin/drift" --json
  [ "$(jq -r '.[] | select(.kind == "app-outdated") | .target' <<<"$output")" = "comfyui 1.1.9" ]
  export STUB_DEB_VERSION=1.2.5-2612089j3jd34zh
  run "$R/bin/drift"
  [[ "$output" != *app-outdated* ]] || false
}

@test "workstation apps add nothing to a clean drift" {
  workstation_repo
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

host_agent_repo() { # Bazzite (installTarget = distrobox), drift on the host side; a vendor claude on the PATH
  local d keep=""
  mkdir -p "$HOME/.local/bin"
  printf '[data]\ninstallTarget = "distrobox"\n' > "$TMP/chezmoi.toml"
  export DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv"
  printf '#!/bin/sh\n' > "$HOME/.local/bin/claude"; chmod +x "$HOME/.local/bin/claude"
  # Only the test's claude: leave out PATH dirs that hold a real herdr, claude or codex.
  IFS=: read -ra dirs <<<"$PATH"
  for d in "${dirs[@]}"; do
    [ "$d" = "$TMP/stub" ] || { [ ! -e "$d/herdr" ] && [ ! -e "$d/claude" ] && [ ! -e "$d/codex" ]; } || continue
    keep="$keep${keep:+:}$d"
  done
  export PATH="$HOME/.local/bin:$keep"
}

@test "host-agent: on a box machine, an agent CLI the host's bash would run itself is reported" {
  host_agent_repo
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'host-agent\tclaude '"$HOME/.local/bin/claude"$'\tin the box: dotfiles apps vendor remove claude-code, then dotfiles apps install claude-code'* ]] || false
  [[ "$output" != *$'host-agent\tcodex'* && "$output" != *$'host-agent\therdr'* ]] || false
  # From the box, the host's bash is asked through distrobox-host-exec.
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/host-exec.log"\nexec "$@"\n' "$TMP" > "$TMP/stub/distrobox-host-exec"
  chmod +x "$TMP/stub/distrobox-host-exec"; touch "$TMP/containerenv"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$R/bin/drift"
  [[ "$output" == *$'host-agent\tclaude '"$HOME/.local/bin/claude"* ]] || false
  grep -q '^bash -lc .* _ claude codex herdr$' "$TMP/host-exec.log"
}

@test "host-agent: none once the host's PATH has no agent CLI" {
  host_agent_repo
  rm "$HOME/.local/bin/claude"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" != *host-agent* ]] || false
}

@test "host-agent: never with installTarget host, or before the question was answered" {
  host_agent_repo
  for data in 'installTarget = "host"' ''; do
    printf '[data]\n%s\n' "$data" > "$TMP/chezmoi.toml"
    run "$R/bin/drift"
    [[ "$output" != *host-agent* ]] || { echo "$data: $output"; false; }
  done
}

@test "an invalid settings file is the one finding, instead of findings from chezmoi calls that failed" {
  mkdir -p "$HOME/.config/dotfiles"
  cp "$REAL_REPO/tests/fixtures/settings/bad-mode.toml" "$HOME/.config/dotfiles/settings.toml"
  echo 'font-size = 20' >> "$HOME/.config/ghostty/config.ghostty"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [ "$output" = "settings-invalid	dotfiles settings ($HOME/.config/dotfiles/settings.toml): nfsShares[0].mode must be rw or ro, not rx	fix the settings file, then dotfiles settings check" ]
  run "$R/bin/drift" --summary
  [ "$output" = "dotfiles: 1 changes not codified - run /codify" ]
  rm "$HOME/.config/dotfiles/settings.toml"
  run "$R/bin/drift"
  [[ "$output" == *$'edited\t.config/ghostty/config.ghostty'* ]] || false
  [[ "$output" != *settings-invalid* ]] || false
}

doc_portal_repo() { # Bazzite, drift on the host side; the guard applied, the portal running with its mount
  local src="home/dot_local/share/dbus-1/services/org.freedesktop.portal.Documents.service"
  mkdir -p "$(dirname "$R/$src")"
  cp "$REAL_REPO/$src" "$R/$src"
  printf '[data]\ninstallTarget = "distrobox"\n' > "$TMP/chezmoi.toml"
  export DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv" XDG_RUNTIME_DIR="$TMP/run"
  # Bazzite is Linux, whatever OS runs the tests: elsewhere .chezmoiignore leaves the guard out.
  export DRIFT_CHEZMOI_ARGS="$DRIFT_CHEZMOI_ARGS --override-data {\"chezmoi\":{\"os\":\"linux\"}}"
  chezmoi $DRIFT_CHEZMOI_ARGS apply --exclude scripts
  GUARD="$HOME/.local/share/dbus-1/services/org.freedesktop.portal.Documents.service"
  # Stub systemctl and findmnt: the portal is active unless STUB_PORTAL_INACTIVE, mounted unless STUB_DOC_UNMOUNTED.
  printf '#!/bin/sh\nprintf "systemctl %%s\\n" "$*" >> "%s/host.log"\n[ -z "$STUB_PORTAL_INACTIVE" ]\n' "$TMP" > "$TMP/stub/systemctl"
  printf '#!/bin/sh\nprintf "findmnt %%s\\n" "$*" >> "%s/host.log"\n[ -z "$STUB_DOC_UNMOUNTED" ]\n' "$TMP" > "$TMP/stub/findmnt"
  chmod +x "$TMP/stub/systemctl" "$TMP/stub/findmnt"
  unset STUB_PORTAL_INACTIVE STUB_DOC_UNMOUNTED
}

@test "doc-portal: nothing while the guard is in place and the portal's mount is there" {
  doc_portal_repo
  [ -f "$GUARD" ]
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" != *doc-portal* ]] || false
  grep -qxF 'systemctl --user -q is-active xdg-document-portal.service' "$TMP/host.log"
  grep -qxF "findmnt -n -t fuse.portal $TMP/run/doc" "$TMP/host.log"
}

@test "doc-portal: an unmounted doc dir under a running portal is reported, asked of the host from the box" {
  doc_portal_repo
  export STUB_DOC_UNMOUNTED=1
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'doc-portal\t'"$TMP/run/doc not mounted"$'\ton the host: systemctl --user restart xdg-document-portal.service'* ]] || false
  # From the box, the host is asked through distrobox-host-exec.
  printf '#!/bin/sh\nprintf "host-exec %%s\\n" "$1" >> "%s/host.log"\nexec "$@"\n' "$TMP" > "$TMP/stub/distrobox-host-exec"
  chmod +x "$TMP/stub/distrobox-host-exec"; touch "$TMP/containerenv"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$R/bin/drift"
  [[ "$output" == *$'doc-portal\t'"$TMP/run/doc not mounted"* ]] || false
  grep -qxF 'host-exec sh' "$TMP/host.log"
  # A portal that isn't running isn't a broken mount: it starts on demand.
  export STUB_PORTAL_INACTIVE=1
  run "$R/bin/drift"
  [[ "$output" != *$'doc-portal\t'* ]] || false
}

@test "doc-portal-guard: a missing or altered guard is reported once, never as edited" {
  doc_portal_repo
  sed 's|^Exec=.*|Exec=/usr/libexec/xdg-document-portal|' "$GUARD" > "$TMP/guard" && mv "$TMP/guard" "$GUARD"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'doc-portal-guard\t~/.local/share/dbus-1/services/org.freedesktop.portal.Documents.service altered\tdotfiles apply restores it'* ]] || false
  [[ "$output" != *$'edited\t.local/share/dbus-1'* ]] || false
  rm "$GUARD"
  run "$R/bin/drift"
  [[ "$output" == *$'doc-portal-guard\t~/.local/share/dbus-1/services/org.freedesktop.portal.Documents.service missing\tdotfiles apply restores it'* ]] || false
  [[ "$output" != *$'edited\t.local/share/dbus-1'* ]] || false
  chezmoi $DRIFT_CHEZMOI_ARGS apply --force --exclude scripts
  run "$R/bin/drift"
  [[ "$output" != *doc-portal* ]] || false
}

@test "doc-portal: never with installTarget host, or before the question was answered" {
  doc_portal_repo
  export STUB_DOC_UNMOUNTED=1
  rm "$GUARD"
  for data in 'installTarget = "host"' ''; do
    printf '[data]\n%s\n' "$data" > "$TMP/chezmoi.toml"
    run "$R/bin/drift"
    [[ "$output" != *doc-portal* ]] || { echo "$data: $output"; false; }
  done
}

openrgb_repo() { # Bazzite, drift on the host side; rpm stands in for the host's package database
  printf '[data]\ninstallTarget = "distrobox"\n' > "$TMP/chezmoi.toml"
  export DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv"
  # stat -c %F on the two real rules paths: "regular file" unless STUB_ETC_TYPE or STUB_LIB_TYPE says otherwise
  # (symbolic link for a mask; empty for a missing file, which makes stat fail).
  cat > "$TMP/stub/stat" <<'STUB'
#!/bin/sh
case "$3" in
  /etc/udev/rules.d/60-openrgb.rules) t="${STUB_ETC_TYPE-regular file}" ;;
  /usr/lib/udev/rules.d/60-openrgb.rules) t="${STUB_LIB_TYPE-regular file}" ;;
  *) echo "unexpected path $3" >&2; exit 2 ;;
esac
[ -n "$t" ] || exit 1
# GNU stat translates its type labels outside the C locale.
[ "$t" = "regular file" ] && [ "$LC_ALL" != C ] && t="fichier regulier"
echo "$t"
STUB
  chmod +x "$TMP/stub/stat"
  unset STUB_ETC_TYPE STUB_LIB_TYPE
  # rpm -qf, asked for the two real rules paths: the packaged copy is owned unless STUB_RPM_LIB_UNOWNED; the /etc copy is
  # owned when STUB_RPM_OWNED, fails with another error when STUB_RPM_ERROR or STUB_RPM_LOCALE (rpm's wording in another
  # locale, which it prints unless LC_ALL=C), and is unowned otherwise.
  cat > "$TMP/stub/rpm" <<'STUB'
#!/bin/sh
case "$2" in
  /usr/lib/udev/rules.d/60-openrgb.rules)
    [ -z "$STUB_RPM_LIB_UNOWNED" ] && { echo openrgb-udev-rules-1.0; exit 0; }
    echo "file $2 is not owned by any package"; exit 1 ;;
  /etc/udev/rules.d/60-openrgb.rules)
    [ -n "$STUB_RPM_OWNED" ] && { echo openrgb-udev-rules-1.0; exit 0; }
    [ -n "$STUB_RPM_ERROR" ] && { echo "error: cannot open Packages database"; exit 1; }
    [ -n "$STUB_RPM_LOCALE" ] && [ "$LC_ALL" != C ] && { echo "le fichier $2 n'appartient a aucun paquet"; exit 1; }
    echo "file $2 is not owned by any package"; exit 1 ;;
  *) echo "unexpected path $2" >&2; exit 2 ;;
esac
STUB
  chmod +x "$TMP/stub/rpm"
  unset STUB_RPM_OWNED STUB_RPM_ERROR STUB_RPM_LIB_UNOWNED STUB_RPM_LOCALE
}

@test "openrgb-stray-rules: an unpackaged /etc copy beside a packaged one is reported with the fixed root command" {
  openrgb_repo
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [ "$(grep -c openrgb-stray-rules <<<"$output")" -eq 1 ]
  [[ "$output" == *$'openrgb-stray-rules\t/etc/udev/rules.d/60-openrgb.rules is owned by no package and shadows the packaged copy\ton the host: sudo rm /etc/udev/rules.d/60-openrgb.rules && sudo udevadm control --reload'* ]] || false
  # Under a translating locale rpm's and stat's wording differs, so the check forces the C locale to read both.
  LC_ALL=fr_FR.UTF-8 STUB_RPM_LOCALE=1 run "$R/bin/drift"
  [[ "$output" == *$'openrgb-stray-rules\t'* ]] || false
}

@test "openrgb-stray-rules: nothing unless rpm proves the /etc copy unowned and the other copy packaged" {
  openrgb_repo
  STUB_RPM_OWNED=1 run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  STUB_RPM_ERROR=1 run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  STUB_RPM_LIB_UNOWNED=1 run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
}

@test "openrgb-stray-rules: nothing when either copy is not a regular file on disk, whatever rpm says" {
  openrgb_repo
  # rpm still names an owner for a deleted packaged copy, and calls a masked /etc symlink unowned; the stub answers so.
  STUB_LIB_TYPE= run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  STUB_ETC_TYPE="symbolic link" run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  STUB_ETC_TYPE= run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
}

@test "openrgb-stray-rules: nothing when the host bridge fails or answers anything but the tag, or on a non-Bazzite machine" {
  openrgb_repo
  touch "$TMP/containerenv"
  # A failing bridge that prints exactly the valid tag: only the exit-status guard rejects it.
  printf '#!/bin/sh\necho dotfiles-openrgb-stray\nexit 1\n' > "$TMP/stub/distrobox-host-exec"; chmod +x "$TMP/stub/distrobox-host-exec"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  # A bridge that exits 0 with the tag plus other text: only the exact-match guard rejects it.
  printf '#!/bin/sh\necho dotfiles-openrgb-stray\necho extra\n' > "$TMP/stub/distrobox-host-exec"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
  printf '[data]\ninstallTarget = "host"\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]; [[ "$output" != *$'openrgb-stray-rules\t'* ]] || false
}

@test "upgrade-job: a selected agent CLI on a box machine with no daily upgrade job is one app-upgrade-job line, on the host side too" {
  workstation_repo
  export DOTFILES_APPS_OS=linux DOTFILES_APPS_ARCH=x86_64
  printf '[data]\ninstallTarget = "distrobox"\nworkstationApps = ["codex", "blender"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.[] | select(.kind == "app-upgrade-job")] | length' <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[] | select(.kind == "app-upgrade-job") | .target' <<<"$output")" = "dotfiles-cli-upgrade missing" ]
  # The same selection on a host install has no such job.
  printf '[data]\ninstallTarget = "host"\nworkstationApps = ["codex"]\n' > "$TMP/chezmoi.toml"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
}

@test "openclaw-backup and openclaw-restore-drill rows appear for a machine with an OpenClaw config and no receipts" {
  [ "$(uname -s)" = Linux ] || skip "OpenClaw's backup tooling is Linux-only"
  while IFS= read -r v; do unset "$v"; done < <(env | sed -n 's/^\(OPENCLAW_[A-Za-z_]*\)=.*/\1/p')
  unset XDG_STATE_HOME XDG_CONFIG_HOME CONTAINER_ID
  export OPENCLAW_BACKUP_STATE="$HOME/.local/state/openclaw-backup" OPENCLAW_BACKUP_TARGET=host
  export OPENCLAW_BACKUP_CLI="$HOME/.openclaw/bin/openclaw"
  mkdir -p "$HOME/.openclaw/bin"
  echo '{}' > "$HOME/.openclaw/openclaw.json"
  printf '#!/bin/sh\necho "OpenClaw 2026.12.10 (stand-in)"\n' > "$HOME/.openclaw/bin/openclaw"
  chmod +x "$HOME/.openclaw/bin/openclaw"
  cp "$REAL_REPO/lib/openclaw-backup.sh" "$REAL_REPO/lib/toml-set.sh" "$R/lib/"
  run "$R/bin/drift"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^openclaw-backup'$'\t' <<<"$output")" -eq 1 ]
  [ "$(grep -c '^openclaw-restore-drill'$'\t' <<<"$output")" -eq 1 ]
}
