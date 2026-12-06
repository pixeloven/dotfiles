#!/usr/bin/env bats

REPO="$BATS_TEST_DIRNAME/.."

# bats test_tags=machine
@test "chezmoi sees source root" {
  run chezmoi source-path
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/Development/dotfiles/home" ]
}

@test "brewfile parses" {
  run brew bundle list --file="$REPO/Brewfile" --all
  [ "$status" -eq 0 ]
  for pkg in font-jetbrains-mono bat git-delta glow chezmoi; do
    grep -qxF "$pkg" <<<"$output"
  done
  # The base is minimal: the voice and aws packages come only from their tool sets.
  for pkg in ffmpeg voiceink awscli pulseaudio whisper.cpp; do
    ! grep -qxF "$pkg" <<<"$output" || { echo "unexpected $pkg in the base"; false; }
  done
  if [ "$(uname -s)" = Darwin ]; then
    grep -qxF ghostty <<<"$output"
    ! grep -qxF xclip <<<"$output" || false
  else
    grep -qxF wl-clipboard <<<"$output"
    grep -qxF xclip <<<"$output"
    ! grep -qxF ghostty <<<"$output" || false
  fi
}

toolsets_list() { # <HOMEBREW_DOTFILES_TOOLS value> : the Brewfile's packages beyond its base list
  env HOMEBREW_DOTFILES_TOOLS="$1" brew bundle list --file="$REPO/Brewfile" --all --taps |
    grep -vxF -f <(env -u HOMEBREW_DOTFILES_TOOLS brew bundle list --file="$REPO/Brewfile" --all --taps) | LC_ALL=C sort
}

@test "brewfile lists no tool without HOMEBREW_DOTFILES_TOOLS, on any OS" {
  local pkg
  run env -u HOMEBREW_DOTFILES_TOOLS brew bundle list --file="$REPO/Brewfile" --all --taps
  [ "$status" -eq 0 ]
  for pkg in $(awk -F '|' '$1 ~ /^tool/ { print $4 }' "$REPO/lib/toolsets.txt" | sed -E 's/(^|[[:space:]])cask:/\1/g; s/@(darwin|linux)([[:space:]]|$)/\2/g') hashicorp/tap siderolabs/tap; do
    ! grep -qxF "$pkg" <<<"$output" || { echo "unexpected $pkg"; false; }
  done
}

@test "brewfile lists each tool's formulae and tap, every tool's for all, and ignores unknown names" {
  [ "$(toolsets_list kubectl,helm,argocd | paste -sd ' ' -)" = "argocd helm kubernetes-cli" ]
  [ "$(toolsets_list talosctl,omnictl | paste -sd ' ' -)" = "siderolabs/tap siderolabs/tap/omnictl siderolabs/tap/talosctl" ]
  [ "$(toolsets_list talosctl | paste -sd ' ' -)" = "siderolabs/tap siderolabs/tap/talosctl" ]
  [ "$(toolsets_list terraform | paste -sd ' ' -)" = "hashicorp/tap hashicorp/tap/terraform" ]
  [ "$(toolsets_list ansible)" = ansible ]
  [ "$(toolsets_list docker)" = docker ]
  [ "$(toolsets_list aws)" = awscli ]
  [ "$(toolsets_list bogus,ansible)" = ansible ]
  # A tool with no Homebrew packages (its set's own script installs it) adds nothing.
  [ -z "$(toolsets_list agent-browser,no-mistakes)" ]
  if [ "$(uname -s)" = Darwin ]; then
    [ "$(toolsets_list ffmpeg,voiceink,pulseaudio,whisper.cpp | paste -sd ' ' -)" = "ffmpeg voiceink" ]
    [ "$(toolsets_list all | wc -l | tr -d ' ')" -eq 13 ]
  else
    [ "$(toolsets_list ffmpeg,voiceink,pulseaudio,whisper.cpp | paste -sd ' ' -)" = "ffmpeg pulseaudio whisper.cpp" ]
    [ "$(toolsets_list all | wc -l | tr -d ' ')" -eq 14 ]
  fi
  [ "$(toolsets_list all)" = "$(toolsets_list "$(awk -F '|' '$1 ~ /^tool/ { gsub(/ /, "", $3); print $3 }' "$REPO/lib/toolsets.txt" | paste -sd , -)")" ]
  ! toolsets_list all | grep -qxF opentofu || false
}

@test "brewfile keeps a versioned formula's @ and drops only another OS's @darwin or @linux entries" {
  local dir="$BATS_TEST_TMPDIR/repo" this=linux other=darwin
  [ "$(uname -s)" = Darwin ] && { this=darwin other=linux; }
  mkdir -p "$dir/lib"
  cp "$REPO/Brewfile" "$dir/Brewfile"
  printf 'set | db | Databases\ntool | db | pg | postgresql@16 python@3.12 openssl@3@%s otheros-only@%s | Postgres\n' "$this" "$other" > "$dir/lib/toolsets.txt"
  run env HOMEBREW_DOTFILES_TOOLS=pg brew bundle list --file="$dir/Brewfile" --formula
  [ "$status" -eq 0 ]
  grep -qxF postgresql@16 <<<"$output"
  grep -qxF python@3.12 <<<"$output"
  grep -qxF openssl@3 <<<"$output"
  ! grep -q otheros-only <<<"$output" || false
}

# The brew script as chezmoi renders it with the given chezmoi data, run with a stub brew that logs
# its calls and the tools variable it sees. $3 is the container marker file (absent unless the
# test creates it).
brew_script() { # <stub-brew-body | none> [data-json] [container-marker]
  local tmp="$BATS_TEST_TMPDIR" data='{}'
  [ -z "${2:-}" ] || data="$2"
  mkdir -p "$tmp/bin"
  chezmoi --source "$REPO" --config "$tmp/none.toml" execute-template --override-data "$data" \
    < "$REPO/home/.chezmoiscripts/run_before_00-brew-bundle.sh.tmpl" > "$tmp/brew-bundle.sh" || return
  if [ "$1" != none ]; then
    printf '#!/bin/sh\necho "$*" >> "%s/calls"\necho "tools=$HOMEBREW_DOTFILES_TOOLS" >> "%s/env"\n%s\n' "$tmp" "$tmp" "$1" > "$tmp/bin/brew"
    chmod +x "$tmp/bin/brew"
  fi
  env HOMEBREW_DOTFILES_TOOLS=inherited DOTFILES_CONTAINER_MARKER="${3:-$tmp/no-containerenv}" PATH="$tmp/bin:/usr/bin:/bin" \
    sh "$tmp/brew-bundle.sh"
}

@test "brew script skips with a message when brew is missing" {
  run brew_script none
  [ "$status" -eq 0 ]
  [[ "$output" == *"brew not found"* ]] || false
}

@test "brew script installs nothing when the Brewfile is satisfied" {
  run brew_script 'exit 0'
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "bundle check --no-upgrade --file=$(cd "$REPO" && pwd)/Brewfile" ]
}

@test "brew script installs when something in the Brewfile is missing" {
  run brew_script 'case "$1 $2" in "bundle check") exit 1 ;; esac'
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p "$BATS_TEST_TMPDIR/calls")" = "bundle --no-upgrade --file=$(cd "$REPO" && pwd)/Brewfile" ]
}

@test "brew script trusts only the chosen tools' tapped formulae, by formula, before bundling" {
  local f; f="$(cd "$REPO" && pwd)/Brewfile"
  run brew_script 'exit 0' '{"toolsets":["cluster-ops","infra-as-code"],"toolsetsExclude":["omnictl"]}'
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$BATS_TEST_TMPDIR/calls")" = "trust --help" ]
  [ "$(sed -n 2p "$BATS_TEST_TMPDIR/calls")" = "trust --formula siderolabs/tap/talosctl hashicorp/tap/terraform" ]
  [ "$(sed -n 3p "$BATS_TEST_TMPDIR/calls")" = "bundle check --no-upgrade --file=$f" ]
}

@test "brew script skips trust on a Homebrew without it, and when no tapped tool is chosen" {
  run brew_script 'case "$1" in trust) [ "$2" = --help ] && exit 1; echo trusted-anyway ;; esac' '{"toolsets":["cluster-ops"]}'
  [ "$status" -eq 0 ]
  [[ "$output" != *trusted-anyway* ]] || false
  ! grep -q -- '--formula' "$BATS_TEST_TMPDIR/calls" || false
  rm -f "$BATS_TEST_TMPDIR/calls"
  run brew_script 'exit 0' '{"toolsets":["cloud"]}'
  [ "$status" -eq 0 ]
  ! grep -q trust "$BATS_TEST_TMPDIR/calls" || false
}

brew_sets() { # <data-json> : the HOMEBREW_DOTFILES_TOOLS the brew script passes to brew
  rm -f "$BATS_TEST_TMPDIR/env"
  brew_script 'case "$1 $2" in "bundle check") exit 1 ;; esac' "$1" >/dev/null && sort -u "$BATS_TEST_TMPDIR/env"
}

@test "brew script passes the chosen sets' tools joined by commas, never an inherited value" {
  [ "$(brew_sets '{"toolsets":["cluster-ops","infra-as-code"]}')" = "tools=kubectl,helm,argocd,talosctl,omnictl,terraform,ansible" ]
  [ "$(brew_sets '{"toolsets":[]}')" = "tools=" ]
  [ "$(brew_sets '{}')" = "tools=" ]
  # Unknown names (and ones a shell would read) are dropped.
  [ "$(brew_sets '{"toolsets":["bogus","cloud","x;y"]}')" = "tools=aws" ]
}

@test "brew script leaves out the tools toolsetsExclude names" {
  [ "$(brew_sets '{"toolsets":["cluster-ops"],"toolsetsExclude":["argocd","omnictl"]}')" = "tools=kubectl,helm,talosctl" ]
  [ "$(brew_sets '{"toolsets":["cloud"],"toolsetsExclude":["aws"]}')" = "tools=" ]
  # An exclusion for a set that is off changes nothing.
  [ "$(brew_sets '{"toolsets":["cloud"],"toolsetsExclude":["kubectl"]}')" = "tools=aws" ]
}

@test "brew script maps the old set names to the tools they always had" {
  [ "$(brew_sets '{"toolsets":["kubernetes","terraform"]}')" = "tools=kubectl,helm,argocd,terraform" ]
  [ "$(brew_sets '{"toolsets":["talos"]}')" = "tools=talosctl,omnictl" ]
  [ "$(brew_sets '{"toolsets":["ansible","aws","containers","voice"]}')" = "tools=ansible,aws,docker,ffmpeg,voiceink,pulseaudio,whisper.cpp" ]
  [ "$(brew_sets '{"toolsets":["kubernetes","talos"]}')" = "$(brew_sets '{"toolsets":["cluster-ops"]}')" ]
  [ "$(brew_sets '{"toolsets":["kubernetes"],"toolsetsExclude":["helm"]}')" = "tools=kubectl,argocd" ]
}

@test "brew script follows opsTools until init replaces it with toolsets: true is every tool, false none" {
  [ "$(brew_sets '{"opsTools":true}')" = "$(brew_sets '{"toolsets":["cluster-ops","infra-as-code","cloud","containers","voice","browser-automation","agent-tooling"]}')" ]
  [[ "$(brew_sets '{"opsTools":true}')" == "tools=kubectl,"*",lavish-axi" ]] || false
  [ "$(brew_sets '{"opsTools":false}')" = "tools=" ]
  [ "$(brew_sets '{"opsTools":true,"toolsets":["ansible"]}')" = "tools=ansible" ]
}

@test "installTarget host installs wherever chezmoi runs" {
  run brew_script 'exit 0' '{"installTarget":"host"}'
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/calls" ]
}

@test "installTarget distrobox installs nothing outside a container" {
  run brew_script 'exit 0' '{"installTarget":"distrobox"}'
  [ "$status" -eq 0 ]
  [ "$output" = "dotfiles: installTarget is distrobox and this is the host; skipping the Brewfile (run dotfiles apply in the box)" ]
  [ ! -e "$BATS_TEST_TMPDIR/calls" ]
}

@test "installTarget distrobox installs inside the container" {
  touch "$BATS_TEST_TMPDIR/containerenv"
  run brew_script 'exit 0' '{"installTarget":"distrobox"}' "$BATS_TEST_TMPDIR/containerenv"
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/calls" ]
}

@test "the distrobox file builds ubuntu-dev on the shared home, with the NVIDIA GPU" {
  run python3 -I -c '
import configparser, sys
ini = configparser.ConfigParser(strict=True, interpolation=None)
with open(sys.argv[1]) as f:
    ini.read_file(f)
box = ini["ubuntu-dev"]
print(ini.sections(), box["nvidia"], "home" in box)
' "$REPO/lib/distrobox/ubuntu-dev.ini"
  [ "$status" -eq 0 ]
  [ "$output" = "['ubuntu-dev'] true False" ]
}
