#!/usr/bin/env bats
# The no-mistakes daemon in the Bazzite box (RUNBOOK §9b): the box's no-mistakes wrapper, which every process started
# from the box finds first on PATH, and the box zsh that puts it there. A stub no-mistakes prints the environment it
# was started with; no daemon starts.
REPO="$BATS_TEST_DIRNAME/.."
WRAPPER="$REPO/home/dot_local/libexec/no-mistakes-box/executable_no-mistakes"

setup() {
  TMP="$(mktemp -d)"
  BOX="$TMP/home/.local/libexec/no-mistakes-box"
  mkdir -p "$BOX" "$TMP/home/.local/bin" "$TMP/real"
  cp "$WRAPPER" "$BOX/no-mistakes"
  chmod +x "$BOX/no-mistakes"
  printf '#!/bin/sh\necho "start=${NM_TEST_START_DAEMON-unset} home=${NM_HOME-unset} args=$*"\n' > "$TMP/real/no-mistakes"
  chmod +x "$TMP/real/no-mistakes"
  # As agent-dev lays it out: ~/.local/bin/no-mistakes links to the program.
  ln -s "$TMP/real/no-mistakes" "$TMP/home/.local/bin/no-mistakes"
  touch "$TMP/containerenv"
}
teardown() { rm -rf "$TMP"; }

nm() { # <PATH> [VAR=value...] -- [args...] : `no-mistakes args` as found on that PATH, with only HOME and the settings
  local p="$1"; shift
  local vars=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  env -i HOME="$TMP/home" PATH="$p" "${vars[@]}" /bin/sh -c 'no-mistakes "$@"' no-mistakes "$@"
}

@test "every call gets the detached-daemon switch and the state root, then runs the next no-mistakes on PATH" {
  run nm "$BOX:$TMP/home/.local/bin:/usr/bin:/bin" -- daemon start
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes args=daemon start" ]
}

@test "a caller can't turn the switch off, and an NM_HOME already set wins (Firstmate's per-workspace homes)" {
  run nm "$BOX:$TMP/home/.local/bin:/usr/bin:/bin" NM_TEST_START_DAEMON=0 NM_HOME="$TMP/other" -- axi run
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/other args=axi run" ]
  run nm "$BOX:$TMP/home/.local/bin:/usr/bin:/bin" NM_HOME= -- axi status
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes args=axi status" ]
}

@test "it hands on only to a later no-mistakes: its folder twice, through a link, or a second copy never loops" {
  bats_require_minimum_version 1.5.0 # run -127
  ln -s "$BOX" "$TMP/box-link"
  mkdir -p "$TMP/copy"; cp "$BOX/no-mistakes" "$TMP/copy/no-mistakes"
  run nm "$BOX:$TMP/box-link:$TMP/copy:$BOX:$TMP/home/.local/bin:/usr/bin:/bin" -- runs
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes args=runs" ]
  # A no-mistakes only ahead of it is never run: that one would have been found first.
  run nm "$TMP/real:$BOX:/usr/bin:/bin" -- runs
  [ "$output" = "start=unset home=unset args=runs" ]
  run -127 env -i HOME="$TMP/home" PATH="$TMP/real:$BOX:/usr/bin:/bin" "$BOX/no-mistakes" runs
  [ "$output" = "no-mistakes: no no-mistakes on PATH after $BOX/no-mistakes" ]
}

@test "called by its path from outside its folder, it runs the first no-mistakes on PATH" {
  bats_require_minimum_version 1.5.0 # run -127
  run env -i HOME="$TMP/home" PATH="$TMP/home/.local/bin:/usr/bin:/bin" "$BOX/no-mistakes" daemon status
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes args=daemon status" ]
  run -127 env -i HOME="$TMP/home" PATH=/usr/bin:/bin "$BOX/no-mistakes" daemon status
}

# PATH as the box's zsh leaves it, sourced twice. $1 is the installTarget answer chezmoi renders into
# dotfiles-target.zsh, $2 the container marker file.
zsh_path() {
  local zsh; zsh="$(command -v zsh)" || skip "zsh not installed"
  [ -d "$TMP/home/.config/zsh" ] || { mkdir -p "$TMP/home/.config"; cp -R "$REPO/home/dot_config/zsh" "$TMP/home/.config/zsh"; }
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "{\"installTarget\":\"$1\"}" \
    < "$REPO/home/dot_config/zsh/dotfiles-target.zsh.tmpl" > "$TMP/home/.config/zsh/dotfiles-target.zsh"
  env -u NM_HOME -u NM_TEST_START_DAEMON HOME="$TMP/home" HOMEBREW_PREFIX="$TMP/no-brew" DOTFILES_OSTREE_MARKER="$TMP/no-ostree" \
    DOTFILES_CONTAINER_MARKER="$2" PATH="$TMP/home/.local/bin:/usr/bin:/bin" \
    "$zsh" -f -c 'source ~/.config/zsh/dotfiles.zsh; source ~/.config/zsh/dotfiles.zsh; print -r -- $PATH'
}

@test "box zsh puts the wrapper's folder first on PATH, once" {
  run zsh_path distrobox "$TMP/containerenv"
  [ "$status" -eq 0 ]
  [[ "$output" == "$BOX:"* ]] || false
  [ "$(tr : '\n' <<<"$output" | grep -cxF "$BOX")" -eq 1 ]
}

@test "on the host, with installTarget host, or without the wrapper, PATH doesn't get it" {
  run zsh_path distrobox "$TMP/no-containerenv"
  [[ ":$output:" != *":$BOX:"* ]] || false
  run zsh_path host "$TMP/containerenv"
  [[ ":$output:" != *":$BOX:"* ]] || false
  rm -rf "$BOX"
  run zsh_path distrobox "$TMP/containerenv"
  [ "$status" -eq 0 ]
  [[ ":$output:" != *":$BOX:"* ]] || false
}

# After the 2026-12-07 reboot the first no-mistakes command came from a Firstmate worker, whose launcher passes on
# PATH and NM_HOME but not NM_TEST_START_DAEMON, so no-mistakes installed the daemon as a host systemd unit.
@test "an agent started from the box with only PATH and NM_HOME still starts the daemon detached in the box" {
  run zsh_path distrobox "$TMP/containerenv"
  [ "$status" -eq 0 ]
  local box_path="$output"
  run nm "$box_path" NM_HOME="$TMP/home/.no-mistakes" -- axi run
  [ "$status" -eq 0 ]
  [ "$output" = "start=1 home=$TMP/home/.no-mistakes args=axi run" ]
}
