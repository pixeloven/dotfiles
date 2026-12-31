#!/usr/bin/env bats
# bats file_tags=render
# Renders the source for each OS into throwaway HOMEs. CI runs this on macOS and Linux.

REPO="$BATS_TEST_DIRNAME/.."

setup() {
  TMP="$(mktemp -d)"
  config ghostty
}

config() { # <terminal> : a fixed config rather than `chezmoi init`, because --override-data doesn't reach init
  printf 'sourceDir = "%s"\n\n[data]\nterminal = "%s"\ncontainer = false\n' "$REPO" "$1" > "$TMP/chezmoi.toml"
}

teardown() { rm -rf "$TMP"; }

render() { # <os> [settings file] : apply the source as <os> into $TMP/<os> (scripts excluded) and list what it wrote
  mkdir -p "$TMP/$1"
  # Without a settings file argument, none: the throwaway HOME has no ~/.config/dotfiles/settings.toml.
  HOME="$TMP/$1" XDG_CONFIG_HOME="$TMP/$1/.config" chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" --persistent-state "$TMP/$1.boltdb" \
    --override-data "{\"chezmoi\":{\"os\":\"$1\"}${2:+,\"dotfilesSettingsFile\":\"$2\"}}" apply --exclude scripts
  (cd "$TMP/$1" && find . \( -type f -o -type l \) | sed 's#^\./##' | LC_ALL=C sort)
}

init_config() { # <os> [chezmoi flags] : render .chezmoi.toml.tmpl as `chezmoi init` would on <os>
  local os="$1"; shift
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --init --no-tty \
    --override-data "{\"chezmoi\":{\"os\":\"$os\"}}" "$@" < "$REPO/home/.chezmoi.toml.tmpl"
}

@test "macOS gets today's files, plus macos.ghostty" {
  run render darwin
  [ "$status" -eq 0 ]
  expected=".agents/skills/codify/SKILL.md
.agents/skills/lastreply/SKILL.md
.claude/hooks/speak-alert.sh
.claude/skills/codify/SKILL.md
.claude/skills/lastreply/SKILL.md
.claude/themes/catppuccin-mocha.json
.config/bat/config
.config/ghostty/config.ghostty
.config/ghostty/macos.ghostty
.config/glow/catppuccin-mocha.json
.config/herdr/config.toml
.config/starship.toml
.config/zsh/catppuccin-zsh-syntax-highlighting.LICENSE
.config/zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh
.config/zsh/dotfiles.zsh
.local/bin/dotfiles
.local/bin/dotfiles-ext
.local/bin/dotfiles-settings
.local/bin/lastreply
.local/bin/speak-kokoro
.local/bin/toolsets
.local/bin/voice
.local/bin/voice-cloud
.local/bin/workstation-apps
.local/libexec/dotfiles/apps
.local/libexec/dotfiles/settings
.local/libexec/dotfiles/toolsets
Library/Preferences/glow/glow.yml"
  [ "$(grep -v 'config file template has changed' <<<"$output")" = "$expected" ]
}

@test "Linux with Ghostty gets glow in ~/.config and linux.ghostty, and no ~/Library or Ptyxis palette" {
  run render linux
  [ "$status" -eq 0 ]
  [[ "$output" == *.config/glow/glow.yml* ]] || false
  [[ "$output" == *.config/ghostty/linux.ghostty* ]] || false
  [[ "$output" != *macos.ghostty* ]] || false
  [[ "$output" != *org.gnome.Ptyxis* ]] || false
  [[ "$output" == *.local/bin/dictate* ]] || false
  [ ! -e "$TMP/linux/Library" ]
}

@test "the browser-automation tool set brings agent-browser and its settings file; without it, neither" {
  local os
  for os in darwin linux; do
    run render "$os"
    [[ "$output" != *agent-browser* ]] || { echo "$os: $output"; false; }
  done
  printf 'toolsets = ["browser-automation"]\n' >> "$TMP/chezmoi.toml"
  for os in darwin linux; do
    rm -rf "${TMP:?}/$os" "$TMP/$os.boltdb"
    run render "$os"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\n.config/agent-browser/settings\n'* ]] || { echo "$os: $output"; false; }
    [[ "$output" == *$'\n.local/bin/agent-browser\n'* ]] || { echo "$os: $output"; false; }
    [ "$(grep -v '^#' "$TMP/$os/.config/agent-browser/settings")" = "personalChrome=false" ]
    [ -x "$TMP/$os/.local/bin/agent-browser" ]
  done
}

@test "an agentSecrets table brings agent-secret, agent-secret-run, the op guard and their settings; without it, none" {
  local os f
  local files=".claude/hooks/op-guard.sh .codex/rules/agent-secrets.rules .config/agent-secrets/config.json .local/bin/agent-secret .local/bin/agent-secret-run .local/libexec/agent-secrets/common.sh"
  for os in darwin linux; do
    run render "$os" "$SETTINGS/minimal.toml"
    [[ "$output" != *agent-secret* ]] || { echo "$os: $output"; false; }
    [[ "$output" != *op-guard* ]] || { echo "$os: $output"; false; }
    rm -rf "${TMP:?}/$os" "$TMP/$os.boltdb"
    run render "$os" "$SETTINGS/ok.toml"
    [ "$status" -eq 0 ]
    for f in $files; do
      [[ "$output" == *$'\n'"$f"$'\n'* ]] || { echo "$os: no $f in $output"; false; }
    done
    [ -x "$TMP/$os/.local/bin/agent-secret" ] && [ -x "$TMP/$os/.local/bin/agent-secret-run" ] && [ -x "$TMP/$os/.claude/hooks/op-guard.sh" ]
    [ "$(jq -c '[.writeVault, .tokenFile]' "$TMP/$os/.config/agent-secrets/config.json")" = "[\"Example Agents\",\"$TMP/$os/.config/agent-secrets/op-sa-token\"]" ]
    # the folder that holds the token file by default is private
    [ "$(ls -ld "$TMP/$os/.config/agent-secrets" | cut -c1-10)" = drwx------ ]
  done
}

@test "Linux with Ptyxis also gets the Catppuccin Ptyxis palette" {
  palette=.local/share/org.gnome.Ptyxis/palettes/catppuccin-mocha.palette
  config ptyxis
  run render linux
  [ "$status" -eq 0 ]
  [[ "$output" == *$palette* ]] || false
}

@test "only Bazzite (Linux with installTarget distrobox) gets herdr-core's shell and the claude-cli launcher" {
  local f box_only=".config/herdr-core/config.toml .local/libexec/dotfiles/claude-link .local/share/applications/ubuntu-dev-claude-cli.desktop"
  run render darwin
  for f in $box_only; do [[ "$output" != *"$f"* ]] || { echo "darwin: $f"; false; }; done
  run render linux
  for f in $box_only; do [[ "$output" != *"$f"* ]] || { echo "linux: $f"; false; }; done
  printf 'sourceDir = "%s"\n\n[data]\nterminal = "ptyxis"\ninstallTarget = "distrobox"\ncontainer = true\n' "$REPO" > "$TMP/chezmoi.toml"
  run render linux
  [ "$status" -eq 0 ]
  for f in $box_only; do [[ "$output" == *$'\n'"$f"$'\n'* || "$output" == *$'\n'"$f" ]] || { echo "bazzite: $f"; false; }; done
  [ -x "$TMP/linux/.local/libexec/dotfiles/claude-link" ]
  grep -qx 'shell = \["/usr/bin/zsh"\]' "$TMP/linux/.config/herdr-core/config.toml"
}

@test "the Ptyxis settings script renders nothing without Ptyxis" {
  script() { # <os> <terminal> <container>
    chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
      --override-data "{\"chezmoi\":{\"os\":\"$1\"},\"terminal\":\"$2\",\"container\":$3}" \
      < "$REPO/home/.chezmoiscripts/run_onchange_after_50-ptyxis.sh.tmpl"
  }
  [ -z "$(script linux ghostty false)" ]
  [ -z "$(script darwin ghostty false)" ]
}

@test "glow config is the same on both OSes and points at the HOME's Catppuccin style" {
  render darwin > /dev/null
  render linux > /dev/null
  mac="$TMP/darwin/Library/Preferences/glow/glow.yml" linux="$TMP/linux/.config/glow/glow.yml"
  grep -qxF "style: \"$TMP/darwin/.config/glow/catppuccin-mocha.json\"" "$mac"
  [ "$(sed "s#$TMP/darwin#H#" "$mac")" = "$(sed "s#$TMP/linux#H#" "$linux")" ]
}

@test "glow config turns the pager off, so piped glow (ublue-motd) never opens one" {
  render linux > /dev/null
  cfg="$TMP/linux/.config/glow/glow.yml"
  grep -qxF "pager: false" "$cfg"
  command -v glow > /dev/null || skip "glow not installed"
  printf '#!/bin/sh\ntouch "%s/paged"; cat\n' "$TMP" > "$TMP/pager"; chmod +x "$TMP/pager"
  # As ublue-motd runs it; HOME, not --config, because glow still merges the real config
  printf '# Hi\n' | HOME="$TMP/linux" XDG_CONFIG_HOME="$TMP/linux/.config" PAGER="$TMP/pager" \
    TERM=dumb timeout 20 glow -s dark -w 80 - > /dev/null
  [ ! -e "$TMP/paged" ]
}

MENU_PROMPT="Tool sets and apps to install, by job (lib/toolsets.txt; only the agents' herdr-cli, claude-code and codex by default)"
PICK_PROMPT="Pick single tools and apps inside the chosen groups (dotfiles toolsets and dotfiles apps change them later)"
ITEMS_PROMPT="Tools and apps to install from the chosen groups (tick or untick each)"
CLUSTER="cluster-ops: Operate Kubernetes and Talos clusters (group of 5: kubectl, helm, argocd, talosctl, omnictl)"
CLOUD="cloud: Manage AWS cloud accounts from the terminal (one tool: aws, AWS command-line interface)"
AGENTS_MAC="agents: Coding agents and the Herdr workspace they run in (group of 5: herdr-cli, herdr-desktop, claude-code, codex, infinitary; herdr-cli, claude-code, codex by default)"
CREATIVE="creative: 3D, image and generative-AI work (group of 2: blender, comfyui)"
EDITOR="editor: A code editor (one app: vscode, Visual Studio Code (Bazzite box only on Linux))"

menu_choices() { # <os> : every set's choice, as the init template builds it from lib/toolsets.txt and the app catalog, one per line
  awk -F '|' -v os="$1" -v other="$([ "$1" = darwin ] && echo linux || echo darwin)" '
    FNR == NR { if ($0 !~ /^#/ && NF && ($2 == "all" || $2 == os || index($2, os "-") == 1)) apphere[$1] = 1; next }
    /^[[:space:]]*#/ { next }
    { for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i) }
    $1 == "set" { order[++n] = $2; desc[$2] = $3 }
    $1 == "tool" || ($1 == "app" && ($3 in apphere)) {
      here = ($1 == "app" || $4 == ""); m = split($4, p, " ")
      if ($1 == "tool") for (i = 1; i <= m; i++) if (p[i] !~ ("@" other "$")) here = 1
      if (!here) next
      kind[$2] = $1; c[$2]++; names[$2] = names[$2] (c[$2] > 1 ? ", " : "") $3; one[$2] = $3 ", " $5
      if ($1 == "app" && $4 == "on") defs[$2] = defs[$2] (defs[$2] == "" ? "" : ", ") $3
    }
    END {
      for (i = 1; i <= n; i++) {
        s = order[i]; if (!c[s]) continue
        if (c[s] == 1) printf "%s: %s (one %s: %s)\n", s, desc[s], kind[s], one[s]
        else printf "%s: %s (group of %d: %s%s)\n", s, desc[s], c[s], names[s], (defs[s] == "" ? "" : "; " defs[s] " by default")
      }
    }' "$REPO/lib/workstation-apps.tsv" "$REPO/lib/toolsets.txt"
}

@test "macOS init asks only the one tool sets and apps menu, and picks Ghostty and the host" {
  run init_config darwin --promptChoice "Terminal app on this Linux machine=other" \
    --promptChoice "Install tools on this host, or only inside a distrobox=distrobox"
  [ "$status" -eq 0 ]
  [[ "$output" == *'terminal = "ghostty"'* ]] || false
  [[ "$output" == *'installTarget = "host"'* ]] || false
  [[ "$output" == *$'\ntoolsets = []\ntoolsetsExclude = []\n'* ]] || false
  [[ "$output" != *"opsTools ="* ]] || false
}

@test "init records the tool sets answer as set names on both OSes, defaulting to none" {
  local os
  for os in darwin linux; do
    run init_config "$os" --promptMultichoice "$MENU_PROMPT=$CLUSTER/$CLOUD"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\ntoolsets = ["cluster-ops", "cloud"]\ntoolsetsExclude = []\n'* ]] || { echo "$os: $output"; false; }
  done
}

@test "one menu offers every tool set and app set by job, each saying what it is for and what it holds, streaming last" {
  local os
  for os in darwin linux; do
    run init_config "$os" --promptMultichoice "$MENU_PROMPT=$(menu_choices "$os" | paste -sd / -)"
    [ "$status" -eq 0 ]
    [[ "$output" == *'toolsets = ["cluster-ops", "infra-as-code", "cloud", "containers", "voice", "browser-automation", "agent-tooling"]'* ]] || { echo "$os: $output"; false; }
  done
  # Picking a group of apps with no defaults brings all of them; agents brings its three defaults.
  [[ "$output" == *'workstationApps = ["herdr-cli", "claude-code", "codex", "claude-desktop", "chatgpt-desktop", "blender", "comfyui", "vscode", "obsidian", "sunshine", "docker-engine"]'* ]] || false
  [[ "$(menu_choices linux)" == *$'\nvoice: Spoken alerts and push-to-talk dictation (group of 3: ffmpeg, pulseaudio, whisper.cpp)\n'* ]] || false
  [[ "$(menu_choices darwin)" == *$'\nvoice: Spoken alerts and push-to-talk dictation (group of 2: ffmpeg, voiceink)\n'* ]] || false
  [ "$(menu_choices linux | tail -n 1)" = "streaming: Stream games and the desktop to other devices (one app: sunshine, Sunshine streaming host for Moonlight (Bazzite host only))" ]
  # Sunshine and Docker's engine are Linux only, so macOS has neither set; herdr-core is Linux only too.
  ! menu_choices darwin | grep -q -e '^streaming:' -e '^container-engine:' -e herdr-core || false
  [[ "$(menu_choices darwin)" == *"$AGENTS_MAC"* ]] || false
  # A choice the template doesn't offer is refused, so the labels above are the template's own.
  run init_config linux --promptMultichoice "$MENU_PROMPT=cluster-ops"
  [ "$status" -ne 0 ]
}

@test "the single-item step is optional, offered only for a chosen group, and starts from each group's defaults" {
  local os
  for os in darwin linux; do
    # Not asked to pick: every tool of the chosen sets.
    run init_config "$os" --promptMultichoice "$MENU_PROMPT=$CLUSTER/$CLOUD" --promptBool "$PICK_PROMPT=false"
    [[ "$output" == *$'\ntoolsetsExclude = []\nworkstationApps = []\n'* ]] || { echo "$os: $output"; false; }
    run init_config "$os" --promptMultichoice "$MENU_PROMPT=$CLUSTER/$CLOUD" --promptBool "$PICK_PROMPT=true" \
      --promptMultichoice "$ITEMS_PROMPT=kubectl (cluster-ops): Kubernetes command-line client/talosctl (cluster-ops): Talos Linux node and cluster CLI"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\ntoolsets = ["cluster-ops", "cloud"]\ntoolsetsExclude = ["helm", "argocd", "omnictl"]\n'* ]] || { echo "$os: $output"; false; }
  done
  # Apps tick and untick the same way: a default app can go, and one that is off by default can come.
  run init_config darwin --promptMultichoice "$MENU_PROMPT=$AGENTS_MAC/$CREATIVE" --promptBool "$PICK_PROMPT=true" \
    --promptMultichoice "$ITEMS_PROMPT=herdr-desktop (agents): Herdr desktop app/codex (agents): Codex CLI/blender (creative): Blender 3D suite"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nworkstationApps = ["herdr-desktop", "codex", "blender"]\n'* ]] || false
  # One-item sets have nothing to pick: cloud's aws and editor's vscode are never single-item choices.
  run init_config linux --promptMultichoice "$MENU_PROMPT=$CLOUD/$EDITOR" --promptBool "$PICK_PROMPT=true" \
    --promptMultichoice "$ITEMS_PROMPT=aws (cloud): AWS command-line interface"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cloud"]\ntoolsetsExclude = []\nworkstationApps = ["vscode"]\n'* ]] || false
}

@test "dotfiles toolsets on <app set> enables the apps ticking that set in init does, on each OS" {
  local os label set want got
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/chezmoi"
  chmod +x "$TMP/bin/chezmoi"
  for os in darwin linux; do
    while IFS= read -r label; do
      set="${label%%:*}"
      run init_config "$os" --promptMultichoice "$MENU_PROMPT=$label" --promptBool "$PICK_PROMPT=false"
      [ "$status" -eq 0 ] || { echo "$os $set: $output"; false; }
      want="$(sed -n 's/^workstationApps = //p' <<<"$output")"
      mkdir -p "$TMP/home/.config/chezmoi"
      printf '[data]\nworkstationApps = []\n' > "$TMP/home/.config/chezmoi/chezmoi.toml"
      HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" PATH="$TMP/bin:$PATH" TOOLSETS_REPO="$REPO" TOOLSETS_OS="$os" \
        "$REPO/home/dot_local/libexec/dotfiles/executable_toolsets" on "$set" >/dev/null
      got="$(sed -n 's/^workstationApps = //p' "$TMP/home/.config/chezmoi/chezmoi.toml")"
      [ "$got" = "$want" ] || { echo "$os $set: init $want, toolsets on $got"; false; }
      [ "$set" != agents ] || [ "$got" = '["herdr-cli", "claude-code", "codex"]' ]
    done < <(menu_choices "$os" | grep -E "^($(awk -F '|' '{ gsub(/[[:space:]]/, "", $1); gsub(/[[:space:]]/, "", $2) } $1 == "app" { print $2 }' "$REPO/lib/toolsets.txt" | sort -u | paste -sd '|' -)):")
  done
  # The other agents apps stay reachable one by one, but never on an OS with no row for them.
  printf '[data]\nworkstationApps = []\n' > "$TMP/home/.config/chezmoi/chezmoi.toml"
  HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" PATH="$TMP/bin:$PATH" TOOLSETS_REPO="$REPO" TOOLSETS_OS=linux \
    run "$REPO/home/dot_local/libexec/dotfiles/executable_toolsets" on herdr-core
  [ "$status" -eq 0 ]
  grep -qxF 'workstationApps = ["herdr-core"]' "$TMP/home/.config/chezmoi/chezmoi.toml"
  printf '[data]\nworkstationApps = []\n' > "$TMP/home/.config/chezmoi/chezmoi.toml"
  for set in herdr-core streaming; do
    HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" PATH="$TMP/bin:$PATH" TOOLSETS_REPO="$REPO" TOOLSETS_OS=darwin \
      run "$REPO/home/dot_local/libexec/dotfiles/executable_toolsets" on "$set"
    [ "$status" -eq 2 ] || { echo "$set: $output"; false; }
    grep -qxF 'workstationApps = []' "$TMP/home/.config/chezmoi/chezmoi.toml"
  done
}

re_init() { # <os> <old [data] lines> [chezmoi flags] : render the init template over an existing config, as a re-init does
  local os="$1"
  printf '[data]\n%s\n' "$2" > "$TMP/old.toml"
  shift 2
  chezmoi --source "$REPO" --config "$TMP/old.toml" execute-template --init --no-tty \
    --override-data "{\"chezmoi\":{\"os\":\"$os\"}}" "$@" < "$REPO/home/.chezmoi.toml.tmpl"
}

@test "re-init turns the old opsTools answer into tool sets without asking: yes is all, no is none" {
  local os
  for os in darwin linux; do
    # The legacy seed wins: the menu offers no tool sets (a tool set answer is refused), only the app sets.
    run re_init "$os" $'terminal = "ptyxis"\ninstallTarget = "host"\nopsTools = true' \
      --promptMultichoice "$MENU_PROMPT=$CLUSTER"
    [ "$status" -ne 0 ]
    run re_init "$os" $'terminal = "ptyxis"\ninstallTarget = "host"\nopsTools = true' \
      --promptMultichoice "$MENU_PROMPT=$CREATIVE"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'toolsets = ["cluster-ops", "infra-as-code", "cloud", "containers", "voice", "browser-automation", "agent-tooling"]\ntoolsetsExclude = []\n'* ]] || { echo "$os: $output"; false; }
    [[ "$output" != *"opsTools ="* ]] || false
    run re_init "$os" $'terminal = "ptyxis"\ninstallTarget = "host"\nopsTools = false' \
      --promptMultichoice "$MENU_PROMPT=$CREATIVE"
    [[ "$output" == *$'\ntoolsets = []\n'* ]] || { echo "$os: $output"; false; }
  done
}

@test "re-init keeps the tool sets and single tools already chosen, old set names included, without asking" {
  run re_init darwin 'toolsets = ["talos"]' --promptBool "$PICK_PROMPT=true"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["talos"]\ntoolsetsExclude = []\n'* ]] || false
  run re_init darwin $'terminal = "ghostty"\ntoolsets = []'
  [[ "$output" == *$'\ntoolsets = []\n'* ]] || false
  run re_init linux $'toolsets = ["cluster-ops", "future"]\ntoolsetsExclude = ["helm"]'
  [[ "$output" == *$'\ntoolsets = ["cluster-ops", "future"]\ntoolsetsExclude = ["helm"]\n'* ]] || false
}

@test "re-init with the toolsets line deleted asks again and saves the new single tools, not the old ones" {
  run re_init linux $'toolsetsExclude = []\nworkstationApps = []' --promptMultichoice "$MENU_PROMPT=$CLUSTER" --promptBool "$PICK_PROMPT=true" \
    --promptMultichoice "$ITEMS_PROMPT=kubectl (cluster-ops): Kubernetes command-line client/talosctl (cluster-ops): Talos Linux node and cluster CLI/omnictl (cluster-ops): Sidero Omni management CLI"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cluster-ops"]\ntoolsetsExclude = ["helm", "argocd"]\n'* ]] || false
  run re_init linux $'toolsetsExclude = ["kubectl"]\nworkstationApps = []' --promptMultichoice "$MENU_PROMPT=$CLUSTER" --promptBool "$PICK_PROMPT=false"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cluster-ops"]\ntoolsetsExclude = []\n'* ]] || false
}

@test "re-init keeps agentPlugins and operatorHome set by hand and drops the retired operatorPersona" {
  # The maintainer's ask: operatorHome opts a machine in to an operator home again; the persona is no longer a key.
  run re_init darwin $'agentPlugins = false\noperatorPersona = "operator"\noperatorHome = "~/Development/operator"'
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nagentPlugins = false'* ]] || false
  [[ "$output" == *$'\noperatorHome = "~/Development/operator"'* ]] || false
  [[ "$output" != *operatorPersona* ]] || false
  run init_config darwin
  [[ "$output" != *$'\nagentPlugins ='* && "$output" != *$'\noperatorHome ='* ]] || false
}

@test "without operatorHome, no apply step runs anything in an operator home" {
  # The maintainer's ask: only a hand-set operatorHome opts a machine in; the retired operatorPersona does nothing.
  printf '[data]\noperatorPersona = "operator"\n' > "$TMP/chezmoi.toml"
  mkdir -p "$TMP/home/.config"
  local ctx t
  # A macOS, a Linux host and a distrobox render: a hook reintroduced for only one of them must still be caught.
  for ctx in '"chezmoi":{"os":"darwin"},"container":false' '"chezmoi":{"os":"linux"},"container":false,"installTarget":"host"' '"chezmoi":{"os":"linux"},"container":true,"installTarget":"distrobox"'; do
    for t in "$REPO"/home/.chezmoiscripts/*; do
      case "$t" in
        *.tmpl) run env HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template \
          --override-data "{$ctx,\"dotfilesSettingsFile\":\"$REPO/tests/fixtures/settings/ok.toml\"}" < "$t" ;;
        *) run cat "$t" ;;
      esac
      [ "$status" -eq 0 ]
      [[ "$output" != *po-theme.sh* && "$output" != *po-crew.sh* && "$output" != *operator-persona* && "$output" != *operator-home* ]] || { echo "$ctx $t"; false; }
    done
  done
}

@test "Linux init records where tools install" {
  run init_config linux --promptChoice "Install tools on this host, or only inside a distrobox=distrobox"
  [ "$status" -eq 0 ]
  [[ "$output" == *'installTarget = "distrobox"'* ]] || false
  { [ -e /run/ostree-booted ] || [ -e /run/host/run/ostree-booted ]; } && skip "an image-based host suggests distrobox"
  run init_config linux
  [ "$status" -eq 0 ]
  [[ "$output" == *'installTarget = "host"'* ]] || false
}

@test "the installTarget answer reaches zsh on Linux only" {
  run render linux
  [[ "$output" == *.config/zsh/dotfiles-target.zsh* ]] || false
  grep -qx '_dotfiles_install_target="host"' "$TMP/linux/.config/zsh/dotfiles-target.zsh"
  run render darwin
  [[ "$output" != *dotfiles-target* ]] || false
}

@test "Linux init records the terminal answer, defaulting to Ptyxis" {
  run init_config linux --promptChoice "Terminal app on this Linux machine=other"
  [ "$status" -eq 0 ]
  [[ "$output" == *'terminal = "other"'* ]] || false
  VTE_VERSION= run init_config linux
  [ "$status" -eq 0 ]
  [[ "$output" == *'terminal = "ptyxis"'* ]] || false
  [[ "$output" == *$'\ncontainer = '* ]] || false
}

@test "workstation apps default to herdr and the agent CLIs and preserve per-machine choices" {
  local os
  for os in darwin linux; do
    run init_config "$os"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\ntoolsets = []\ntoolsetsExclude = []\nworkstationApps = ["herdr-cli", "claude-code", "codex"]\n'* ]] || { echo "$os: $output"; false; }
  done
  run init_config darwin --promptMultichoice "$MENU_PROMPT=$CREATIVE"
  [[ "$output" == *'workstationApps = ["blender", "comfyui"]'* ]] || false
  run re_init linux 'workstationApps = ["herdr-cli", "codex", "blender"]'
  [ "$status" -eq 0 ]
  [[ "$output" == *'workstationApps = ["herdr-cli", "codex", "blender"]'* ]] || false
  # An earlier answer of none stays none; the new defaults never reach an existing machine.
  run re_init linux $'toolsets = []\nworkstationApps = []' --promptMultichoice "$MENU_PROMPT=$CREATIVE"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nworkstationApps = []\n'* ]] || false
}

@test "an answered half of the menu isn't asked again: only the other half is offered" {
  # Tool sets answered: only the app sets are choices, so a tool set answer is refused.
  run re_init linux 'toolsets = ["talos"]' --promptMultichoice "$MENU_PROMPT=$CLUSTER"
  [ "$status" -ne 0 ]
  run re_init linux 'toolsets = ["talos"]' --promptMultichoice "$MENU_PROMPT=$CREATIVE"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["talos"]\ntoolsetsExclude = []\nworkstationApps = ["blender", "comfyui"]\n'* ]] || false
  # Apps answered (old ids included): only the tool sets are offered, and the apps stay as saved.
  run re_init linux 'workstationApps = ["herdr-cli", "retired-app"]' --promptMultichoice "$MENU_PROMPT=$CREATIVE"
  [ "$status" -ne 0 ]
  run re_init linux 'workstationApps = ["herdr-cli", "retired-app"]' --promptMultichoice "$MENU_PROMPT=$CLOUD"
  [[ "$output" == *$'\ntoolsets = ["cloud"]\ntoolsetsExclude = []\nworkstationApps = ["herdr-cli", "retired-app"]\n'* ]] || false
}

@test "every app in the catalog is in exactly one app set in lib/toolsets.txt, and nothing else is" {
  local ids grouped
  ids="$(awk -F '|' '!/^#/ && NF && !seen[$1]++ {print $1}' "$REPO/lib/workstation-apps.tsv" | sort)"
  grouped="$(awk -F '|' '/^[[:space:]]*#/ { next } { gsub(/[[:space:]]/, "", $1); gsub(/[[:space:]]/, "", $3) } $1 == "app" { print $3 }' "$REPO/lib/toolsets.txt" | sort)"
  [ "$ids" = "$grouped" ]
}

SETTINGS="$BATS_TEST_DIRNAME/fixtures/settings"

@test "with no settings file every feature is off: no network-shares on Linux, and both apply steps render nothing" {
  run render linux
  [ "$status" -eq 0 ]
  [[ "$output" == *.local/bin/dotfiles-settings* ]] || false
  [[ "$output" != *network-shares* ]] || false
  for s in run_after_46-network-shares run_after_47-comfyui; do
    out="$(HOME="$TMP/linux" XDG_CONFIG_HOME="$TMP/linux/.config" chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
      --override-data '{"chezmoi":{"os":"linux"}}' < "$REPO/home/.chezmoiscripts/$s.sh.tmpl")"
    [ -z "$out" ]
  done
}

@test "the settings file is read from ~/.config/dotfiles/settings.toml at apply time" {
  mkdir -p "$TMP/linux/.config/dotfiles"
  cp "$SETTINGS/ok.toml" "$TMP/linux/.config/dotfiles/settings.toml"
  run render linux
  [ "$status" -eq 0 ]
  [[ "$output" == *.config/network-shares/shares.conf* ]] || false
  rm "$TMP/linux/.config/dotfiles/settings.toml"
  rm -rf "$TMP/linux/.config/network-shares" "$TMP/linux/.local/bin/network-shares"
  run render linux
  [[ "$output" != *network-shares* ]] || false
}

@test "only Linux with nfsShares gets network-shares, and shares.conf carries each share and the cache limits" {
  run render darwin "$SETTINGS/ok.toml"
  [ "$status" -eq 0 ]
  [[ "$output" != *network-shares* ]] || false
  run render linux "$SETTINGS/ok.toml"
  [ "$status" -eq 0 ]
  [[ "$output" == *.config/network-shares/shares.conf* ]] || false
  [[ "$output" == *.local/bin/network-shares* ]] || false
  conf="$TMP/linux/.config/network-shares/shares.conf"
  grep -qx 'fscache /var/cache/fscache 30 25 20 15 10 5' "$conf"
  grep -qx 'share nas.example.lan /export/models /var/mnt/nas/models ro 1' "$conf"
  grep -qx 'share 192.0.2.10 /export/media /var/mnt/nas/media rw 0' "$conf"
  rm -rf "$TMP/linux" "$TMP/linux.boltdb"
  run render linux "$SETTINGS/minimal.toml"
  [[ "$output" != *network-shares* ]] || false
}

@test "a bad settings file fails apply with one message before anything is written" {
  mkdir -p "$TMP/linux"
  run env HOME="$TMP/linux" XDG_CONFIG_HOME="$TMP/linux/.config" chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" \
    --persistent-state "$TMP/linux.boltdb" --override-data "{\"chezmoi\":{\"os\":\"linux\"},\"dotfilesSettingsFile\":\"$SETTINGS/bad-mode.toml\"}" apply --exclude scripts
  [ "$status" -eq 1 ]
  [[ "$output" == *"error calling fail: dotfiles settings ($SETTINGS/bad-mode.toml): nfsShares[0].mode must be rw or ro, not rx"* ]] || false
  [ -z "$(find "$TMP/linux" -type f)" ]
}

apply_step() { # <script> <os> <settings file> [extra data] : render one apply step as chezmoi would
  HOME="$TMP/run" chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    --override-data "{\"chezmoi\":{\"os\":\"$2\"},\"dotfilesSettingsFile\":\"$3\"${4:+,$4}}" < "$REPO/home/.chezmoiscripts/$1.sh.tmpl"
}

@test "the network-shares apply step only says what to run, never fails apply, and is one line on macOS, after the deprecation line" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  mkdir -p "$TMP/run/.local/bin"
  printf '#!/bin/sh\necho "$*" >> "$HOME/calls"\nexit "${STUB_EXIT:-0}"\n' > "$TMP/run/.local/bin/network-shares"
  chmod +x "$TMP/run/.local/bin/network-shares"
  [ -z "$(apply_step run_after_46-network-shares linux "$SETTINGS/minimal.toml")" ]
  mkdir -p "$TMP/stubs"
  printf '#!/bin/sh\necho "sudo $*" >> "$HOME/sudo-calls"\n' > "$TMP/stubs/sudo"
  chmod +x "$TMP/stubs/sudo"
  apply_step run_after_46-network-shares linux "$SETTINGS/ok.toml" > "$TMP/step.sh"
  for rc in 0 1; do
    : > "$TMP/run/calls"
    HOME="$TMP/run" STUB_EXIT="$rc" PATH="$TMP/stubs:$PATH" run --separate-stderr sh "$TMP/step.sh"
    [ "$status" -eq 0 ]
    [ "$stderr" = "network-shares: deprecated; core v2.0.0 drops it with nfsShares and fscache. Carry them in an extension instead (docs/network-shares.md#deprecated)" ]
    [ "$(cat "$TMP/run/calls")" = 'status --quiet' ]
  done
  [ ! -e "$TMP/run/sudo-calls" ]
  run --separate-stderr sh -c "$(apply_step run_after_46-network-shares darwin "$SETTINGS/ok.toml")"
  [ "$status" -eq 0 ]
  [ "$output" = "network-shares: nfsShares in the dotfiles settings are Linux only; skipped on this machine" ]
  [ "$stderr" = "network-shares: deprecated; core v2.0.0 drops it with nfsShares and fscache. Carry them in an extension instead (docs/network-shares.md#deprecated)" ]
}

@test "the operator home apply step says in one stderr line that core v2.0.0 drops it, and renders nothing without operatorHome" {
  # The maintainer's ask: each apply with operatorHome set prints one deprecation line naming the extension path.
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  mkdir -p "$TMP/home/.config"
  local tmpl="$REPO/home/.chezmoiscripts/run_after_61-operator-home.sh.tmpl" want
  want="operator home: deprecated; core v2.0.0 drops operatorHome and its setup. Carry them in an extension instead (docs/operator-home.md#deprecated)"
  printf '[data]\noperatorHome = "%s"\n' "$TMP/none" > "$TMP/chezmoi.toml"
  HOME="$TMP/home" chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template \
    --override-data "{\"chezmoi\":{\"os\":\"linux\",\"workingTree\":\"$TMP/wt\"},\"container\":false,\"installTarget\":\"host\"}" < "$tmpl" > "$TMP/step.sh"
  # Refuse at the helper: a stub keeps the test from cloning, and a failed helper must not fail apply.
  mkdir -p "$TMP/wt/lib"; printf '#!/bin/sh\necho "stub $1" >&2\nexit 1\n' > "$TMP/wt/lib/operator-home.sh"; chmod +x "$TMP/wt/lib/operator-home.sh"
  HOME="$TMP/home" run --separate-stderr sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$stderr" | head -1)" = "$want" ]
  [ "$(printf '%s\n' "$stderr" | sed -n 2p)" = "stub $TMP/none" ] # the real helper would write ~/.local/bin/operator
  [ "$(printf '%s\n' "$stderr" | grep -c 'deprecated')" -eq 1 ]
  printf '[data]\n' > "$TMP/chezmoi.toml"
  run chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template < "$tmpl"
  [ -z "$output" ]
}

@test "the Comfy models apply step adds each comfyui.modelsDirs folder, ~/ expanded, to Comfy's settings and never fails apply" {
  [ -z "$(apply_step run_after_47-comfyui linux "$SETTINGS/minimal.toml")" ]
  odd="$TMP/run/nas models/it's"
  mkdir -p "$odd" "$TMP/run/models-extra" "$TMP/stubs" "$TMP/comfy"
  printf 'schemaVersion = 1\n[comfyui]\nmodelsDirs = ["%s", "~/models-extra"]\n' "$odd" > "$TMP/comfy.toml"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stubs/pgrep"
  chmod +x "$TMP/stubs/pgrep"
  echo '{"modelsDirs":[]}' > "$TMP/comfy/settings.json"
  apply_step run_after_47-comfyui linux "$TMP/comfy.toml" > "$TMP/step.sh"
  ! grep -q 'lib/comfyui-launcher.sh"' "$TMP/step.sh" || false # the launcher fix comes only with comfyui among the workstation apps
  HOME="$TMP/run" DOTFILES_COMFY_SETTINGS="$TMP/comfy/settings.json" PATH="$TMP/stubs:$PATH" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  # Comfy's settings.json modelsDirs: its local default first, then each folder in order
  [ "$(jq -c .modelsDirs "$TMP/comfy/settings.json")" = "$(jq -nc --arg a "$odd" --arg h "$TMP/run" '[$h + "/ComfyUI-Shared/models", $a, $h + "/models-extra"]')" ]
  run sh -c "$(apply_step run_after_47-comfyui darwin "$SETTINGS/ok.toml")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Linux only for now"* ]] || false
}

@test "with comfyui among the workstation apps, the Comfy apply step nests its folders under comfyui.root, ~/ComfyUI by default" {
  apps='"workstationApps":["blender","comfyui"]'
  [ -z "$(apply_step run_after_47-comfyui linux "$SETTINGS/minimal.toml" '"workstationApps":["blender"]')" ]
  [ -z "$(apply_step run_after_47-comfyui darwin "$SETTINGS/minimal.toml" "$apps")" ]
  mkdir -p "$TMP/stubs" "$TMP/comfy"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stubs/pgrep"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/stubs/comfyui-desktop-2"
  chmod +x "$TMP/stubs/pgrep" "$TMP/stubs/comfyui-desktop-2"
  echo '{"telemetryEnabled":true}' > "$TMP/comfy/settings.json"
  apply_step run_after_47-comfyui linux "$SETTINGS/minimal.toml" "$apps" > "$TMP/step.sh"
  grep -q -- "--root '$TMP/run/ComfyUI'" "$TMP/step.sh"
  grep -q 'lib/comfyui-launcher.sh" || true$' "$TMP/step.sh"
  HOME="$TMP/run" XDG_DATA_HOME="$TMP/run/.local/share" DOTFILES_COMFY_LAUNCHER="$TMP/comfy/none.desktop" \
    DOTFILES_COMFY_SETTINGS="$TMP/comfy/settings.json" DOTFILES_COMFY_APP="$TMP/stubs/comfyui-desktop-2" \
    DOTFILES_COMFY_INSTALLATIONS="$TMP/comfy/none.json" PATH="$TMP/stubs:$PATH" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.telemetryEnabled, .installDir, .modelsDirs, .cacheDir]' "$TMP/comfy/settings.json")" = "$(jq -nc --arg r "$TMP/run/ComfyUI" '[true, $r + "/installs", [$r + "/models"], $r + "/cache"]')" ]
  printf 'schemaVersion = 1\n[comfyui]\nroot = "~/AI/Comfy"\n' > "$TMP/root.toml"
  grep -q -- "--root '$TMP/run/AI/Comfy'" <(apply_step run_after_47-comfyui linux "$TMP/root.toml" "$apps")
}

@test "only Bazzite gets Herdr desktop's box launcher and its core wrapper, with hc beside it" {
  local f box_only=".local/libexec/herdr-box/herdr-core .local/libexec/herdr-box/herdr-app .local/libexec/herdr-box/hc"
  run render darwin
  for f in $box_only; do [[ "$output" != *"$f"* ]] || { echo "darwin: $f"; false; }; done
  run render linux
  for f in $box_only; do [[ "$output" != *"$f"* ]] || { echo "linux: $f"; false; }; done
  printf 'sourceDir = "%s"\n\n[data]\nterminal = "ptyxis"\ninstallTarget = "distrobox"\ncontainer = true\n' "$REPO" > "$TMP/chezmoi.toml"
  run render linux
  [ "$status" -eq 0 ]
  for f in $box_only; do [[ "$output" == *"$f"* ]] || { echo "bazzite: $f"; false; }; done
  [ -x "$TMP/linux/.local/libexec/herdr-box/herdr-core" ]
  [ -x "$TMP/linux/.local/libexec/herdr-box/herdr-app" ]
  [ "$(readlink "$TMP/linux/.local/libexec/herdr-box/hc")" = herdr-core ]
}

@test "only Bazzite gets the box's no-mistakes wrapper" {
  local f=.local/libexec/no-mistakes-box/no-mistakes
  run render darwin
  [[ "$output" != *"$f"* ]] || false
  run render linux
  [[ "$output" != *"$f"* ]] || false
  printf 'sourceDir = "%s"\n\n[data]\nterminal = "ptyxis"\ninstallTarget = "distrobox"\ncontainer = true\n' "$REPO" > "$TMP/chezmoi.toml"
  run render linux
  [ "$status" -eq 0 ]
  [[ "$output" == *"$f"* ]] || false
  [ -x "$TMP/linux/$f" ]
}
