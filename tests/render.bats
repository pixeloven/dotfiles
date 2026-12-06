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

TOOLSETS_PROMPT="Optional tool sets to install, by job (lib/toolsets.txt; none by default)"
PICK_PROMPT="Untick single tools inside the chosen groups (dotfiles toolsets changes them later)"
TOOLS_PROMPT="Tools to install from the chosen groups (untick the ones to leave out)"
APPS_PROMPT="Workstation apps to install (lib/workstation-apps.tsv; herdr-cli, claude-code and codex by default)"
CLUSTER="cluster-ops: Operate Kubernetes and Talos clusters (group of 5: kubectl, helm, argocd, talosctl, omnictl)"
CLOUD="cloud: Manage AWS cloud accounts from the terminal (one tool: aws, AWS command-line interface)"

set_choices() { # <os> : every set's choice, as the init template builds it from lib/toolsets.txt, joined by /
  awk -F '|' -v other="$([ "$1" = darwin ] && echo linux || echo darwin)" '
    /^[[:space:]]*#/ { next }
    { for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i) }
    $1 == "set" { order[++n] = $2; desc[$2] = $3 }
    $1 == "tool" {
      here = ($4 == ""); m = split($4, p, " ")
      for (i = 1; i <= m; i++) if (p[i] !~ ("@" other "$")) here = 1
      if (here) { c[$2]++; names[$2] = names[$2] (c[$2] > 1 ? ", " : "") $3; one[$2] = $3 ", " $5 }
    }
    END {
      for (i = 1; i <= n; i++) {
        s = order[i]
        printf "%s%s: %s (%s)", (i > 1 ? "/" : ""), s, desc[s], (c[s] == 1 ? "one tool: " one[s] : "group of " c[s] ": " names[s])
      }
    }' "$REPO/lib/toolsets.txt"
}

@test "macOS init asks only about the tool sets, and picks Ghostty and the host" {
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
    run init_config "$os" --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER/$CLOUD"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\ntoolsets = ["cluster-ops", "cloud"]\ntoolsetsExclude = []\n'* ]] || { echo "$os: $output"; false; }
  done
}

@test "each set's choice says what it is for and lists its tools, one tool or a group, on this OS only" {
  local os
  for os in darwin linux; do
    run init_config "$os" --promptMultichoice "$TOOLSETS_PROMPT=$(set_choices "$os")"
    [ "$status" -eq 0 ]
    [[ "$output" == *'toolsets = ["cluster-ops", "infra-as-code", "cloud", "containers", "voice", "browser-automation", "agent-tooling"]'* ]] || { echo "$os: $output"; false; }
  done
  [[ "$(set_choices linux)" == *"/voice: Spoken alerts and push-to-talk dictation (group of 3: ffmpeg, pulseaudio, whisper.cpp)/"* ]] || false
  [[ "$(set_choices darwin)" == *"/voice: Spoken alerts and push-to-talk dictation (group of 2: ffmpeg, voiceink)/"* ]] || false
  # A choice the template doesn't offer is refused, so the labels above are the template's own.
  run init_config linux --promptMultichoice "$TOOLSETS_PROMPT=cluster-ops"
  [ "$status" -ne 0 ]
}

@test "unticking single tools is optional, offered only for a chosen group, and saved as toolsetsExclude" {
  local os
  for os in darwin linux; do
    # Not asked to pick: every tool of the chosen sets.
    run init_config "$os" --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER/$CLOUD" --promptBool "$PICK_PROMPT=false"
    [[ "$output" == *$'\ntoolsetsExclude = []\n'* ]] || { echo "$os: $output"; false; }
    run init_config "$os" --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER/$CLOUD" --promptBool "$PICK_PROMPT=true" \
      --promptMultichoice "$TOOLS_PROMPT=kubectl (cluster-ops): Kubernetes command-line client/talosctl (cluster-ops): Talos Linux node and cluster CLI"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'\ntoolsets = ["cluster-ops", "cloud"]\ntoolsetsExclude = ["helm", "argocd", "omnictl"]\n'* ]] || { echo "$os: $output"; false; }
  done
  # cloud is one tool, so it has nothing to untick: aws is never a choice.
  run init_config linux --promptMultichoice "$TOOLSETS_PROMPT=$CLOUD" --promptBool "$PICK_PROMPT=true" \
    --promptMultichoice "$TOOLS_PROMPT=aws (cloud): AWS command-line interface"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cloud"]\ntoolsetsExclude = []\n'* ]] || false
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
    # A tool sets answer here would show up as cluster-ops alone; the legacy seed must win.
    run re_init "$os" $'terminal = "ptyxis"\ninstallTarget = "host"\nopsTools = true' \
      --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER"
    [ "$status" -eq 0 ]
    [[ "$output" == *$'toolsets = ["cluster-ops", "infra-as-code", "cloud", "containers", "voice", "browser-automation", "agent-tooling"]\ntoolsetsExclude = []\n'* ]] || { echo "$os: $output"; false; }
    [[ "$output" != *"opsTools ="* ]] || false
    run re_init "$os" $'terminal = "ptyxis"\ninstallTarget = "host"\nopsTools = false' \
      --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER"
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
  run re_init linux 'toolsetsExclude = []' --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER" --promptBool "$PICK_PROMPT=true" \
    --promptMultichoice "$TOOLS_PROMPT=kubectl (cluster-ops): Kubernetes command-line client/talosctl (cluster-ops): Talos Linux node and cluster CLI/omnictl (cluster-ops): Sidero Omni management CLI"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cluster-ops"]\ntoolsetsExclude = ["helm", "argocd"]\n'* ]] || false
  run re_init linux 'toolsetsExclude = ["kubectl"]' --promptMultichoice "$TOOLSETS_PROMPT=$CLUSTER" --promptBool "$PICK_PROMPT=false"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\ntoolsets = ["cluster-ops"]\ntoolsetsExclude = []\n'* ]] || false
}

@test "re-init keeps the keys set by hand" {
  run re_init darwin $'agentPlugins = false\noperatorPersona = "operator"\noperatorHome = "~/Development/operator"'
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nagentPlugins = false'* ]] || false
  [[ "$output" == *$'\noperatorPersona = "operator"'* ]] || false
  [[ "$output" == *$'\noperatorHome = "~/Development/operator"'* ]] || false
  run init_config darwin
  [[ "$output" != *agentPlugins* ]] || false
  [[ "$output" != *operator* ]] || false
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
    [[ "$output" == *'workstationApps = ["herdr-cli", "claude-code", "codex"]'* ]] || { echo "$os: $output"; false; }
  done
  run init_config darwin --promptMultichoice "$APPS_PROMPT=blender"
  [[ "$output" == *'workstationApps = ["blender"]'* ]] || false
  run re_init linux 'workstationApps = ["herdr-cli", "codex", "blender"]'
  [ "$status" -eq 0 ]
  [[ "$output" == *'workstationApps = ["herdr-cli", "codex", "blender"]'* ]] || false
  # An earlier answer of none stays none; the new defaults never reach an existing machine.
  run re_init linux 'workstationApps = []' --promptMultichoice "$APPS_PROMPT=codex"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nworkstationApps = []\n'* ]] || false
}

@test "workstation init choices come from the app catalog" {
  local ids want
  ids="$(awk -F '|' '!/^#/ && NF && !seen[$1]++ {print $1}' "$REPO/lib/workstation-apps.tsv")"
  want="$(sed 's/.*/"&"/' <<<"$ids" | paste -sd , - | sed 's/,/, /g')"
  run init_config linux --promptMultichoice "$APPS_PROMPT=$(paste -sd / - <<<"$ids")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"workstationApps = [$want]"* ]] || false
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

@test "the Comfy models apply step adds each comfyui.modelsDirs folder, ~/ expanded, to Comfy's settings and never fails apply" {
  [ -z "$(apply_step run_after_47-comfyui linux "$SETTINGS/minimal.toml")" ]
  odd="$TMP/run/nas models/it's"
  mkdir -p "$odd" "$TMP/run/models-extra" "$TMP/stubs" "$TMP/comfy"
  printf 'schemaVersion = 1\n[comfyui]\nmodelsDirs = ["%s", "~/models-extra"]\n' "$odd" > "$TMP/comfy.toml"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/stubs/pgrep"
  chmod +x "$TMP/stubs/pgrep"
  echo '{"modelsDirs":[]}' > "$TMP/comfy/settings.json"
  apply_step run_after_47-comfyui linux "$TMP/comfy.toml" > "$TMP/step.sh"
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
  HOME="$TMP/run" DOTFILES_COMFY_SETTINGS="$TMP/comfy/settings.json" DOTFILES_COMFY_APP="$TMP/stubs/comfyui-desktop-2" \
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
