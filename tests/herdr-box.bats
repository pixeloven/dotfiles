#!/usr/bin/env bats
# Herdr desktop in the Bazzite box (docs/workstation-apps.md): the herdr-core wrapper that keeps hc's core and
# terminals in the box, the launcher the host menu starts, and the box zsh that gives terminals the real runtime dir.
# A stub hc prints the environment it was started with; nothing real starts.
REPO="$BATS_TEST_DIRNAME/.."
CORE="$REPO/home/dot_local/libexec/herdr-box/executable_herdr-core"
APP="$REPO/home/dot_local/libexec/herdr-box/executable_herdr-app"

setup() {
  TMP="$(mktemp -d)"
  mkdir -p "$TMP/bin" "$TMP/run/user"
  touch "$TMP/containerenv"
  printf '#!/bin/sh\necho "xdg=$XDG_RUNTIME_DIR real=$HERDR_BOX_RUNTIME_DIR wayland=$HERDR_BOX_WAYLAND_DISPLAY args=$*"\n' > "$TMP/hc"
  printf '#!/bin/sh\necho "SHELL=$SHELL args=$*"\n' > "$TMP/app"
  printf '#!/bin/sh\necho "distrobox-enter $*"\n' > "$TMP/bin/distrobox-enter"
  printf '#!/bin/sh\necho "brian:x:1000:1000::/home/brian:/bin/sh"\n' > "$TMP/bin/getent"
  chmod +x "$TMP/hc" "$TMP/app" "$TMP/bin/"*
}
teardown() { rm -rf "$TMP"; }

core() { # <marker> <XDG_RUNTIME_DIR> [args...]
  local marker="$1" rt="$2"; shift 2
  env DOTFILES_CONTAINER_MARKER="$marker" DOTFILES_HERDR_CORE="$TMP/hc" XDG_RUNTIME_DIR="$rt" WAYLAND_DISPLAY=wayland-0 \
    PATH="$TMP/bin:/usr/bin:/bin" sh "$CORE" "$@"
}

@test "in the box, hc gets a private runtime dir without systemd's socket, and the real one to hand back" {
  mkdir -p "$TMP/run/user/systemd"; : > "$TMP/run/user/systemd/private"
  run core "$TMP/containerenv" "$TMP/run/user" server status
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=$TMP/run/user/herdr-box real=$TMP/run/user wayland=wayland-0 args=server status" ]
  [ "$(ls -ld "$TMP/run/user/herdr-box" | cut -c1-10)" = drwx------ ]
  [ ! -e "$TMP/run/user/herdr-box/systemd/private" ]
}

@test "called again from inside the private dir (the core restarting itself), it doesn't nest" {
  mkdir -p "$TMP/run/user/herdr-box"
  run core "$TMP/containerenv" "$TMP/run/user/herdr-box" connect
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=$TMP/run/user/herdr-box real=$TMP/run/user wayland=wayland-0 args=connect" ]
  [ ! -e "$TMP/run/user/herdr-box/herdr-box" ]
}

@test "on the host it re-enters the box" {
  run core "$TMP/no-containerenv" "$TMP/run/user" server stop
  [ "$status" -eq 0 ]
  [ "$output" = "distrobox-enter -n ubuntu-dev -- $CORE server stop" ]
}

@test "the box launcher starts Herdr with the box's login shell, not the host's bash" {
  run env SHELL=bash DOTFILES_HERDR_APP="$TMP/app" PATH="$TMP/bin:/usr/bin:/bin" sh "$APP" --flag
  [ "$status" -eq 0 ]
  [ "$output" = "SHELL=/bin/sh args=--flag" ]
}

# The box's zsh, with or without the wrapper and the container marker, after a core started a terminal in "$1".
box_zsh() { # <XDG_RUNTIME_DIR> <marker> [with-wrapper]
  local zsh; zsh="$(command -v zsh)" || skip "zsh not installed"
  mkdir -p "$TMP/home/.config"; cp -R "$REPO/home/dot_config/zsh" "$TMP/home/.config/zsh"
  if [ -n "${3:-}" ]; then mkdir -p "$TMP/home/.local/libexec/herdr-box"; cp "$CORE" "$TMP/home/.local/libexec/herdr-box/herdr-core"
    chmod +x "$TMP/home/.local/libexec/herdr-box/herdr-core"; fi
  env -u WAYLAND_DISPLAY HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" DOTFILES_OSTREE_MARKER="$TMP/no-ostree" \
    DOTFILES_CONTAINER_MARKER="$2" XDG_RUNTIME_DIR="$1" HERDR_BOX_RUNTIME_DIR=/run/user/1000 HERDR_BOX_WAYLAND_DISPLAY=wayland-0 \
    PATH=/usr/bin:/bin "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; source ~/.config/zsh/dotfiles.zsh
      print -r -- "xdg=$XDG_RUNTIME_DIR wayland=${WAYLAND_DISPLAY-unset} marker=${HERDR_BOX_RUNTIME_DIR-unset} path1=$path[1] n=${#${(@M)path:#*herdr-box}}"'
}

@test "box zsh in a Herdr terminal: the real runtime dir and Wayland display come back, the wrapper leads PATH once" {
  run box_zsh /run/user/1000/herdr-box "$TMP/containerenv" with-wrapper
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=/run/user/1000 wayland=wayland-0 marker=unset path1=$TMP/home/.local/libexec/herdr-box n=1" ]
}

@test "box zsh outside Herdr keeps its runtime dir, and still puts the wrapper first" {
  run box_zsh /run/user/1000 "$TMP/containerenv" with-wrapper
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=/run/user/1000 wayland=unset marker=unset path1=$TMP/home/.local/libexec/herdr-box n=1" ]
}

@test "without the wrapper (macOS, Ubuntu, the Bazzite host) the shell is left as it is" {
  run box_zsh /run/user/1000/herdr-box "$TMP/containerenv"
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=/run/user/1000/herdr-box wayland=unset marker=/run/user/1000 path1=$TMP/no-brew/bin n=0" ]
  run box_zsh /run/user/1000/herdr-box "$TMP/no-containerenv" with-wrapper
  [ "$status" -eq 0 ]
  [ "$output" = "xdg=/run/user/1000/herdr-box wayland=unset marker=/run/user/1000 path1=$TMP/no-brew/bin n=0" ]
}
