#!/usr/bin/env bats

REPO="$BATS_TEST_DIRNAME/.."
ZSH_DIR="$REPO/home/dot_config/zsh"
STARSHIP="$REPO/home/dot_config/starship.toml"
SOURCE_SCRIPT="$REPO/home/.chezmoiscripts/run_onchange_after_40-zshrc-source.sh"
LINE='[ -r "$HOME/.config/zsh/dotfiles.zsh" ] && source "$HOME/.config/zsh/dotfiles.zsh"'

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/home/.config"
  cp -R "$ZSH_DIR" "$TMP/home/.config/zsh"
  cp "$STARSHIP" "$TMP/home/.config/starship.toml"
}
teardown() { rm -rf "$TMP"; }

# An interactive zsh in the scratch HOME that sources the tracked config and runs "$1".
in_zsh() {
  HOME="$TMP/home" ZDOTDIR="$TMP/home" STARSHIP_CONFIG="$TMP/home/.config/starship.toml" \
    zsh -i -c "source ~/.config/zsh/dotfiles.zsh; $1" 2>&1 | grep -v "can't change option: zle"
}

@test "zsh files parse" {
  for f in "$ZSH_DIR"/*.zsh; do
    run zsh -n "$f"
    [ "$status" -eq 0 ] || { echo "$f: $output"; false; }
  done
}

# bats test_tags=machine
@test "config loads with every tool wired up" {
  run in_zsh 'bindkey "^R"; bindkey "^T"; alias ls; whence -w z fzf-tab-complete _zsh_autosuggest_start _zsh_highlight _fnm_autoload_hook; print -r -- $ZSH_HIGHLIGHT_STYLES[comment] $PROMPT'
  [[ "$output" == *'"^R" fzf-history-widget'* ]] || false
  [[ "$output" == *'"^T" fzf-file-widget'* ]] || false
  [[ "$output" == *"ls='eza "* ]] || false
  for fn in z fzf-tab-complete _zsh_autosuggest_start _zsh_highlight _fnm_autoload_hook; do
    [[ "$output" == *"$fn: function"* ]] || { echo "missing $fn"; false; }
  done
  [[ "$output" == *'fg=#585b70'* ]] || false
  [[ "$output" == *'starship prompt'* ]] || false
  [[ "$output" != *"not found"* ]] || false
}

# zsh-newuser-install (option 2, as on a fresh Ubuntu) writes a ~/.zshrc that loads the adam1 theme ahead of
# the dotfiles line; its precmd hook redrew adam1's prompt over Starship's before every command.
@test "a promptinit theme loaded before the source line gives way to starship" {
  command -v starship >/dev/null || skip "starship not installed"
  local zsh; zsh="$(command -v zsh)" || skip "zsh not installed"
  printf '%s\n' 'autoload -Uz promptinit' 'promptinit' 'prompt adam1' "$LINE" > "$TMP/home/.zshrc"
  run env -u HISTFILE HOME="$TMP/home" ZDOTDIR="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" STARSHIP_CACHE="$TMP/cache" \
    STARSHIP_CONFIG="$TMP/home/.config/starship.toml" PATH="$(dirname "$(command -v starship)"):/usr/bin:/bin" \
    "$zsh" -i -c 'for f in $precmd_functions; do $f; done; print -r -- "precmd=$precmd_functions"; print -r -- "ps1=$PS1"'
  [[ "$output" == *"precmd=prompt_starship_precmd"* ]] || false
  [[ "$output" != *adam1* ]] || false
  [[ "$output" == *"ps1=\$("*"starship prompt "* ]] || false
}

@test "config still loads when none of the tools are installed" {
  local zsh; zsh="$(command -v zsh)" # on Linux zsh may come only from Homebrew, off the PATH below
  run env -u HISTFILE HOME="$TMP/home" ZDOTDIR="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin \
    "$zsh" -i -c 'source ~/.config/zsh/dotfiles.zsh; echo "rc=$?"; echo "histfile=$HISTFILE"; alias ls || echo no-eza; whence fnm || echo no-fnm'
  [[ "$output" == *"rc=0"* ]] || false
  [[ "$output" == *"histfile=$TMP/home/.zsh_history"* ]] || false
  [[ "$output" == *"no-eza"* ]] || false
  [[ "$output" == *"no-fnm"* ]] || false
  [[ "$output" != *"not found"* ]] || false
}

@test "conf.d drop-ins load in name order: once in a non-interactive shell, last in an interactive one" {
  local zsh; zsh="$(command -v zsh)" || skip "zsh not installed"
  mkdir -p "$TMP/home/.config/zsh/conf.d"
  echo 'typeset -g DROPINS="${DROPINS}b"' > "$TMP/home/.config/zsh/conf.d/20-b.zsh"
  echo 'typeset -g DROPINS="${DROPINS}a"; alias ls=mine' > "$TMP/home/.config/zsh/conf.d/10-a.zsh"
  echo 'DROPINS=never' > "$TMP/home/.config/zsh/conf.d/not-zsh.sh"
  run env HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "dropins=$DROPINS"'
  [ "$output" = "dropins=ab" ]
  run env -u HISTFILE HOME="$TMP/home" ZDOTDIR="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin \
    "$zsh" -i -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "dropins=$DROPINS leak=${_dotfiles_f-unset}"; alias ls'
  [[ "$output" == *"dropins=ab leak=unset"* ]] || false
  [[ "$output" == *"ls=mine"* ]] || false
  rm -r "$TMP/home/.config/zsh/conf.d"
  run env HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "rc=$? dropins=${DROPINS-unset}"'
  [ "$output" = "rc=0 dropins=unset" ]
}

# Infinitary reads INFINITARY_TELEMETRY=0 at start to turn its diagnostics off (getinfinitary docs/sharing.md); a shell
# dotfiles configures hands it that, interactive or not, and leaves a value you set alone.
@test "every shell exports INFINITARY_TELEMETRY=0 unless it is already set" {
  local zsh; zsh="$(command -v zsh)" || skip "zsh not installed"
  run env -u INFINITARY_TELEMETRY HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; /usr/bin/env | grep "^INFINITARY_TELEMETRY="'
  [ "$output" = "INFINITARY_TELEMETRY=0" ]
  run env -u HISTFILE -u INFINITARY_TELEMETRY HOME="$TMP/home" ZDOTDIR="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin \
    "$zsh" -i -c 'source ~/.config/zsh/dotfiles.zsh; /usr/bin/env | grep "^INFINITARY_TELEMETRY="'
  [[ "$output" == *"INFINITARY_TELEMETRY=0"* ]] || false
  run env INFINITARY_TELEMETRY=1 HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" PATH=/usr/bin:/bin \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; /usr/bin/env | grep "^INFINITARY_TELEMETRY="'
  [ "$output" = "INFINITARY_TELEMETRY=1" ]
}

# PATH as dotfiles.zsh leaves it, one dir per line, with a fake Homebrew at $TMP/brew.
# $1 is the starting PATH, $2 the ostree marker file (absent unless the test creates it).
brew_path() {
  local zsh; zsh="$(command -v zsh)"
  mkdir -p "$TMP/brew/bin" "$TMP/brew/sbin"
  HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/brew" DOTFILES_OSTREE_MARKER="${2:-$TMP/no-ostree}" PATH="$1" \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -rl -- $path'
}
lines() { printf '%s\n' "$@"; }

@test "homebrew goes ahead of the system dirs, behind ~/.local/bin" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local h="$TMP/home" b="$TMP/brew"
  run brew_path "$h/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$b/bin"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines "$h/.local/bin" "$b/bin" "$b/sbin" /usr/local/bin /usr/bin /bin /usr/sbin /sbin)" ]
}

@test "homebrew stays behind ~/.local/bin even when ~/.local/bin came after the system dirs" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local h="$TMP/home" b="$TMP/brew"
  run brew_path "$b/bin:/opt/tool/bin:/usr/bin:/bin:$h/.local/bin"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines /opt/tool/bin "$h/.local/bin" "$b/bin" "$b/sbin" /usr/bin /bin)" ]
}

@test "homebrew already ahead of the system dirs stays put (macOS after brew shellenv)" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local start="$TMP/home/.local/bin:$TMP/brew/bin:$TMP/brew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  run brew_path "$start"
  [ "$status" -eq 0 ]
  [ "$output" = "$(tr : '\n' <<<"$start")" ]
}

@test "an image-based host (ostree marker) keeps homebrew last" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local h="$TMP/home" b="$TMP/brew"
  touch "$TMP/ostree-booted"
  run brew_path "$b/bin:$h/.local/bin:/usr/bin:/bin" "$TMP/ostree-booted"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines "$h/.local/bin" /usr/bin /bin "$b/bin" "$b/sbin")" ]
}

@test "homebrew is found when HOMEBREW_PREFIX is unset" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local p found=
  for p in /opt/homebrew /usr/local /home/linuxbrew/.linuxbrew; do [ -x "$p/bin/brew" ] && { found=$p; break; }; done
  [ -n "$found" ] || skip "no Homebrew in a standard prefix"
  run env -u HOMEBREW_PREFIX HOME="$TMP/home" DOTFILES_OSTREE_MARKER="$TMP/no-ostree" PATH=/usr/bin:/bin \
    "$(command -v zsh)" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "prefix=$HOMEBREW_PREFIX"; print -rl -- $path'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "prefix=$found" ]
  [ "$found" = /usr/local ] || [ "${lines[1]}" = "$found/bin" ]
}

# The no-mistakes variables dotfiles.zsh leaves set. $1 is the installTarget answer chezmoi renders
# into dotfiles-target.zsh (none: no such file, as on macOS or before chezmoi init), $2 the
# container marker file.
nm_env() {
  local zsh; zsh="$(command -v zsh)"
  if [ "$1" != none ]; then
    chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "{\"installTarget\":\"$1\"}" \
      < "$ZSH_DIR/dotfiles-target.zsh.tmpl" > "$TMP/home/.config/zsh/dotfiles-target.zsh"
  else
    rm -f "$TMP/home/.config/zsh/dotfiles-target.zsh"
  fi
  env -u NM_HOME -u NM_TEST_START_DAEMON HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" \
    DOTFILES_OSTREE_MARKER="$TMP/no-ostree" DOTFILES_CONTAINER_MARKER="$2" PATH=/usr/bin:/bin \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "start=${NM_TEST_START_DAEMON-unset} home=${NM_HOME-unset} leak=${_dotfiles_install_target-unset}"'
}

@test "installTarget distrobox, inside the box: the no-mistakes daemon runs detached in the box" {
  command -v zsh >/dev/null || skip "zsh not installed"
  touch "$TMP/containerenv"
  run nm_env distrobox "$TMP/containerenv"
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes leak=unset" ]
}

@test "installTarget distrobox, on the host: no-mistakes keeps its managed service" {
  command -v zsh >/dev/null || skip "zsh not installed"
  run nm_env distrobox "$TMP/no-containerenv"
  [ "$status" -eq 0 ]
  [ "$output" = "start=unset home=unset leak=unset" ]
}

@test "installTarget host, or no answer, keeps no-mistakes' managed service even in a container" {
  command -v zsh >/dev/null || skip "zsh not installed"
  touch "$TMP/containerenv"
  local target
  for target in host none; do
    run nm_env "$target" "$TMP/containerenv"
    [ "$status" -eq 0 ]
    [ "$output" = "start=unset home=unset leak=unset" ] || { echo "$target: $output"; false; }
  done
}

# SHELL as dotfiles.zsh leaves it. $1 is the starting SHELL, $2 the login shell a fake getent
# reports for this user ("none": no getent on PATH, as on macOS). PATH holds only the fake getent,
# so the real one never answers.
shell_after() {
  local zsh; zsh="$(command -v zsh)"
  mkdir -p "$TMP/bin"
  rm -f "$TMP/bin/getent"
  if [ "$2" != none ]; then
    printf '#!/bin/sh\n[ "$1 $2" = "passwd %s" ] && echo "%s:x:1000:1000::%s:%s"\n' \
      "$(id -un)" "$(id -un)" "$TMP/home" "$2" > "$TMP/bin/getent"
    chmod +x "$TMP/bin/getent"
  fi
  HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" DOTFILES_OSTREE_MARKER="$TMP/no-ostree" \
    DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv" SHELL="$1" PATH="$TMP/bin" \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "shell=$SHELL"'
}

# EDITOR, VISUAL and SSH_AUTH_SOCK as dotfiles.zsh leaves them. $1 is the installTarget answer, $2 the container
# marker; the rest are VAR=value settings for those three, as distrobox passes the host's in (unset otherwise).
box_env() {
  local zsh target="$1" marker="$2"; zsh="$(command -v zsh)"; shift 2
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "{\"installTarget\":\"$target\"}" \
    < "$ZSH_DIR/dotfiles-target.zsh.tmpl" > "$TMP/home/.config/zsh/dotfiles-target.zsh"
  env -u EDITOR -u VISUAL -u SSH_AUTH_SOCK HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" XDG_RUNTIME_DIR="$TMP/run" \
    DOTFILES_OSTREE_MARKER="$TMP/no-ostree" DOTFILES_CONTAINER_MARKER="$marker" PATH="$TMP/bin:/usr/bin:/bin" "$@" \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; print -r -- "editor=${EDITOR-unset} visual=${VISUAL-unset} sock=${SSH_AUTH_SOCK-unset}"'
}

@test "in the box, an EDITOR or VISUAL that doesn't run there is dropped" {
  command -v zsh >/dev/null || skip "zsh not installed"
  touch "$TMP/containerenv"; mkdir -p "$TMP/bin"
  run box_env distrobox "$TMP/containerenv" EDITOR=/usr/bin/msedit VISUAL="'/no such/editor' --wait" SSH_AUTH_SOCK=/x
  [ "$output" = "editor=unset visual=unset sock=/x" ]
  # A missing path is dropped even when a program of the same name is on the box's PATH.
  printf '#!/bin/sh\n' > "$TMP/bin/msedit"; chmod +x "$TMP/bin/msedit"
  run box_env distrobox "$TMP/containerenv" EDITOR="/usr/bin/msedit --wait" VISUAL=/bin/sh SSH_AUTH_SOCK=/x
  [ "$output" = "editor=unset visual=/bin/sh sock=/x" ]
  # An editor that runs, by name or path, stays as it was.
  run box_env distrobox "$TMP/containerenv" EDITOR=msedit VISUAL="sh -x" SSH_AUTH_SOCK=/x
  [ "$output" = "editor=msedit visual=sh -x sock=/x" ]
}

@test "in the box, an empty SSH_AUTH_SOCK becomes the host session's agent socket when it is there" {
  command -v zsh >/dev/null || skip "zsh not installed"
  command -v python3 >/dev/null || skip "python3 not installed"
  touch "$TMP/containerenv"; mkdir -p "$TMP/run/gcr"
  run box_env distrobox "$TMP/containerenv"
  [ "$output" = "editor=unset visual=unset sock=unset" ]
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TMP/run/gcr/ssh"
  run box_env distrobox "$TMP/containerenv" SSH_AUTH_SOCK=
  [ "$output" = "editor=unset visual=unset sock=$TMP/run/gcr/ssh" ]
  run box_env distrobox "$TMP/containerenv" SSH_AUTH_SOCK=/mine
  [ "$output" = "editor=unset visual=unset sock=/mine" ]
}

@test "on the host, or with installTarget host, EDITOR and SSH_AUTH_SOCK are left alone" {
  command -v zsh >/dev/null || skip "zsh not installed"
  command -v python3 >/dev/null || skip "python3 not installed"
  touch "$TMP/containerenv"; mkdir -p "$TMP/run/gcr"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TMP/run/gcr/ssh"
  run box_env distrobox "$TMP/no-containerenv" EDITOR=/usr/bin/msedit
  [ "$output" = "editor=/usr/bin/msedit visual=unset sock=unset" ]
  run box_env host "$TMP/containerenv" EDITOR=/usr/bin/msedit
  [ "$output" = "editor=/usr/bin/msedit visual=unset sock=unset" ]
}

# A distrobox bakes in SHELL=<basename of the host's shell>, and zsh on Ubuntu never runs the
# /etc/profile.d hook that corrects it; herdr starts each pane from $SHELL, so panes got bash.
@test "a bare SHELL name (distrobox's SHELL=bash) becomes the login shell's absolute path" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local zsh; zsh="$(command -v zsh)"
  run shell_after bash "$zsh"
  [ "$status" -eq 0 ]
  [ "$output" = "shell=$zsh" ]
}

@test "an empty or missing SHELL also becomes the login shell" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local zsh; zsh="$(command -v zsh)"
  run shell_after "" "$zsh"
  [ "$output" = "shell=$zsh" ]
  run shell_after /nonexistent/zsh "$zsh"
  [ "$output" = "shell=$zsh" ]
}

@test "an absolute SHELL that runs is left alone (macOS, plain hosts, a deliberate choice)" {
  command -v zsh >/dev/null || skip "zsh not installed"
  run shell_after /bin/sh "$(command -v zsh)"
  [ "$status" -eq 0 ]
  [ "$output" = "shell=/bin/sh" ]
}

@test "SHELL stays as it was when the login shell can't be looked up or isn't a usable path" {
  command -v zsh >/dev/null || skip "zsh not installed"
  local login
  for login in none zsh /nonexistent/zsh; do
    run shell_after bash "$login"
    [ "$status" -eq 0 ]
    [ "$output" = "shell=bash" ] || { echo "$login: $output"; false; }
  done
}

# Starship prints each config warning once per cache dir, so every check gets a fresh one.
starship_warnings() { STARSHIP_CACHE="$(mktemp -d "$TMP/cache.XXXXXX")" STARSHIP_CONFIG="$1" starship prompt 2>&1 >/dev/null; }

@test "starship config parses with no warnings" {
  run starship_warnings "$STARSHIP"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$(STARSHIP_CONFIG="$STARSHIP" starship print-config palette)" == *'palette = "catppuccin_mocha"'* ]] || false
}

@test "starship check catches a broken config" {
  printf '[directory]\nbogus_key = 1\n' > "$TMP/bad.toml"
  run starship_warnings "$TMP/bad.toml"
  [ -n "$output" ]
}

@test "source line script adds the block to a new ~/.zshrc" {
  HOME="$TMP/home" sh "$SOURCE_SCRIPT"
  [ "$(grep -cxF "$LINE" "$TMP/home/.zshrc")" -eq 1 ]
  grep -qx '# >>> dotfiles >>>.*' "$TMP/home/.zshrc"
  grep -qx '# <<< dotfiles <<<' "$TMP/home/.zshrc"
}

@test "source line script is idempotent and keeps every other line" {
  printf 'export SECRET_KEY=abc\nexport PATH="$HOME/pnpm:$PATH"' > "$TMP/home/.zshrc"
  HOME="$TMP/home" sh "$SOURCE_SCRIPT"
  first="$(cat "$TMP/home/.zshrc")"
  HOME="$TMP/home" sh "$SOURCE_SCRIPT"
  [ "$(cat "$TMP/home/.zshrc")" = "$first" ]
  [ "$(grep -cxF "$LINE" "$TMP/home/.zshrc")" -eq 1 ]
  [ "$(sed -n 1p "$TMP/home/.zshrc")" = 'export SECRET_KEY=abc' ]
  [ "$(sed -n 2p "$TMP/home/.zshrc")" = 'export PATH="$HOME/pnpm:$PATH"' ]
}

@test "source line script repairs an edited block in place" {
  HOME="$TMP/home" sh "$SOURCE_SCRIPT"
  sed -i.bak "s|dotfiles.zsh\" ] && source|nope|" "$TMP/home/.zshrc" && rm "$TMP/home/.zshrc.bak"
  echo 'export AFTER=1' >> "$TMP/home/.zshrc"
  HOME="$TMP/home" sh "$SOURCE_SCRIPT"
  [ "$(grep -cxF "$LINE" "$TMP/home/.zshrc")" -eq 1 ]
  [ "$(grep -c '>>> dotfiles >>>' "$TMP/home/.zshrc")" -eq 1 ]
  ! grep -q nope "$TMP/home/.zshrc"
  [ "$(tail -n 1 "$TMP/home/.zshrc")" = 'export AFTER=1' ]
}

@test "brewfile lists the shell tools" {
  run brew bundle list --file="$REPO/Brewfile" --all
  [ "$status" -eq 0 ]
  for pkg in starship zsh-autosuggestions zsh-syntax-highlighting fzf fzf-tab fd zoxide eza fnm font-jetbrains-mono-nerd-font; do
    grep -qx "$pkg" <<<"$output" || { echo "missing $pkg"; false; }
  done
}

# The box and a Mac otherwise show the same prompt; $container marks the box and renders nothing
# outside a container.
@test "starship prompt starts with the container marker" {
  run python3 -I -c '
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    print(tomllib.load(f)["format"])
' "$STARSHIP"
  [ "$status" -eq 0 ]
  [[ "$output" == '$container$directory'* ]] || false
}

# A macOS or Ubuntu VM (and CI) shows no marker; a distrobox shows "⬢ [<box>]".
@test "starship container marker renders only inside a container" {
  run env STARSHIP_CACHE="$TMP/cache" STARSHIP_CONFIG="$STARSHIP" starship module container
  [ "$status" -eq 0 ]
  if [ -e /run/.containerenv ] || [ -e /.dockerenv ]; then
    [[ "$output" == *'⬢'* ]] || false
  else
    [ -z "$output" ]
  fi
}
