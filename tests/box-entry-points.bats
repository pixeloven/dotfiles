#!/usr/bin/env bats
# Bazzite's ways into the box (docs/workstation-apps.md, "Where things run"): lib/distrobox/entry-points.sh, the
# host bash guard (home/dot_config/bash/dotfiles-host.bash) and the claude-cli:// helper (claude-link), against a
# throwaway HOME and box root. Stub distrobox, distrobox-host-exec, ptyxis, xdg-mime and update-desktop-database
# log their calls; nothing here touches the real home, /etc, host or box.

REPO="$BATS_TEST_DIRNAME/.."
SCRIPT="$REPO/lib/distrobox/entry-points.sh"
GUARD="$REPO/home/dot_config/bash/dotfiles-host.bash"
LINK="$REPO/home/dot_local/libexec/dotfiles/executable_claude-link"

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home" DOTFILES_BOX_ROOT="$TMP/box" DOTFILES_CONTAINER_MARKER="$TMP/containerenv"
  touch "$DOTFILES_CONTAINER_MARKER"
  APPS="$HOME/.local/share/applications"
  mkdir -p "$APPS" "$TMP/box/etc" "$TMP/box/usr/local/bin" "$TMP/bin"
  ln -s /usr/bin/distrobox-host-exec "$TMP/box/usr/local/bin/xdg-open"
  # The host's claude-cli default lives in $TMP/claude-cli; host-exec runs the host command here.
  cat > "$TMP/bin/distrobox-host-exec" <<'STUB'
#!/bin/sh
printf 'host-exec %s\n' "$*" >> "$TMP/calls"
exec "$@"
STUB
  cat > "$TMP/bin/xdg-mime" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "query default") cat "$TMP/claude-cli" 2>/dev/null || true ;;
  "default "*) printf 'xdg-mime %s\n' "$*" >> "$TMP/calls"; echo "$2" > "$TMP/claude-cli" ;;
esac
STUB
  for c in update-desktop-database distrobox ptyxis sudo; do
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "$TMP/calls"\n' "$c" > "$TMP/bin/$c"
  done
  chmod +x "$TMP/bin/"*
  export TMP PATH="$TMP/bin:$PATH"
  printf '# .bashrc\nalias ubuntu=x\n' > "$HOME/.bashrc"
  cat > "$APPS/ubuntu-dev.desktop" <<'DESKTOP'
[Desktop Entry]
Name=Ubuntu-dev
Exec=/usr/bin/distrobox enter  ubuntu-dev
Type=Application
Actions=Remove;

[Desktop Action Remove]
Name=Remove Ubuntu-dev from system
Exec=/usr/bin/distrobox rm  ubuntu-dev
DESKTOP
  : > "$APPS/ubuntu-dev-claude-cli.desktop"
  echo claude-code-url-handler.desktop > "$TMP/claude-cli"
}

teardown() { rm -rf "$TMP"; }

LINE='[ -r "$HOME/.config/bash/dotfiles-host.bash" ] && . "$HOME/.config/bash/dotfiles-host.bash"'

@test "entry points: ~/.bashrc gets the guard's line once, every other line kept" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(head -2 "$HOME/.bashrc")" = $'# .bashrc\nalias ubuntu=x' ]
  [ "$(grep -cxF "$LINE" "$HOME/.bashrc")" -eq 1 ]
  cp "$HOME/.bashrc" "$TMP/before"
  run "$SCRIPT"
  cmp "$HOME/.bashrc" "$TMP/before"
  [[ "$output" != *bashrc* ]] || false
  # An edited block is repaired in place.
  sed -i.bak "s|^\[ -r .*|echo edited|" "$HOME/.bashrc"
  run "$SCRIPT"
  [ "$(grep -cxF "$LINE" "$HOME/.bashrc")" -eq 1 ]
  ! grep -q 'echo edited' "$HOME/.bashrc" || false
}

@test "entry points: distrobox's launcher loses its Remove action and keeps the rest" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$APPS/ubuntu-dev.desktop")" = $'[Desktop Entry]\nName=Ubuntu-dev\nExec=/usr/bin/distrobox enter  ubuntu-dev\nType=Application' ]
  # Another action stays, with its group.
  printf '[Desktop Entry]\nName=U\nActions=Remove;Shell;\n\n[Desktop Action Remove]\nExec=distrobox rm u\n\n[Desktop Action Shell]\nExec=sh\n' > "$APPS/ubuntu-dev.desktop"
  run "$SCRIPT"
  [ "$(cat "$APPS/ubuntu-dev.desktop")" = $'[Desktop Entry]\nName=U\nActions=Shell;\n\n[Desktop Action Shell]\nExec=sh' ]
  cp "$APPS/ubuntu-dev.desktop" "$TMP/before"
  run "$SCRIPT"
  cmp "$APPS/ubuntu-dev.desktop" "$TMP/before"
}

@test "entry points: claude-cli links point at the box launcher, from the host, once" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/claude-cli")" = ubuntu-dev-claude-cli.desktop ]
  grep -qx 'host-exec xdg-mime default ubuntu-dev-claude-cli.desktop x-scheme-handler/claude-cli' "$TMP/calls"
  : > "$TMP/calls"
  run "$SCRIPT"
  ! grep -q 'xdg-mime default' "$TMP/calls" || false
}

@test "entry points: in the box, web links open the host's browser through distrobox's xdg-open shim" {
  printf '[Added Associations]\ntext/plain=gedit.desktop;\n\n[Default Applications]\nx-scheme-handler/http=chatgpt.desktop\ntext/html=chatgpt.desktop\n' > "$TMP/box/etc/xdg-mimeapps.list"
  mkdir -p "$TMP/box/etc/xdg"; mv "$TMP/box/etc/xdg-mimeapps.list" "$TMP/box/etc/xdg/mimeapps.list"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  entry="$TMP/box/usr/local/share/applications/dotfiles-host-browser.desktop"
  grep -qx 'Exec=/usr/local/bin/xdg-open %u' "$entry"
  grep -qx 'MimeType=x-scheme-handler/http;x-scheme-handler/https;' "$entry"
  grep -qx 'NoDisplay=true' "$entry"
  [ "$(cat "$TMP/box/etc/xdg/mimeapps.list")" = '[Added Associations]
text/plain=gedit.desktop;

[Default Applications]
x-scheme-handler/http=dotfiles-host-browser.desktop;
x-scheme-handler/https=dotfiles-host-browser.desktop;
text/html=chatgpt.desktop' ]
  # Nothing to change: nothing is written, and no sudo.
  : > "$TMP/calls"
  run "$SCRIPT"
  [[ "$output" != *wrote* ]] || false
  ! grep -q '^sudo' "$TMP/calls" || false
  # The host's own defaults are never touched.
  ! grep -q 'x-scheme-handler/http' "$TMP/calls" || false
}

@test "entry points: a box without distrobox's xdg-open shim keeps its own web link default" {
  rm "$TMP/box/usr/local/bin/xdg-open"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'no distrobox xdg-open shim'* ]] || false
  [ ! -e "$TMP/box/etc/xdg/mimeapps.list" ]
}

@test "entry points: on the host only the shared home is changed" {
  rm "$DOTFILES_CONTAINER_MARKER"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -qxF "$LINE" "$HOME/.bashrc"
  ! grep -q Remove "$APPS/ubuntu-dev.desktop" || false
  [ "$(cat "$TMP/claude-cli")" = claude-code-url-handler.desktop ]
  [ ! -e "$TMP/box/etc/xdg/mimeapps.list" ]
}

@test "entry points render only on Linux with installTarget distrobox" {
  local os target out
  for os in linux darwin; do
    for target in distrobox host; do
      out="$(chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
        --override-data "{\"chezmoi\":{\"os\":\"$os\"},\"installTarget\":\"$target\"}" \
        < "$REPO/home/.chezmoiscripts/run_after_48-box-entry-points.sh.tmpl")"
      if [ "$os/$target" = linux/distrobox ]; then
        [[ "$out" == *'/lib/distrobox/entry-points.sh"'* ]] || { echo "$os/$target: $out"; false; }
      else
        [ -z "$out" ] || { echo "$os/$target: $out"; false; }
      fi
    done
  done
}

# A bash with the guard sourced, as host bash gets it from ~/.bashrc; $1 runs after it.
host_bash() { bash --norc --noprofile -c ". \"$GUARD\"; $1"; }

@test "host guard: claude, codex and herdr re-enter the box through its zsh, with their arguments" {
  rm "$DOTFILES_CONTAINER_MARKER"
  run host_bash 'type -t claude codex herdr; herdr --session "a b"; claude -p hi'
  [ "$status" -eq 0 ]
  [ "$output" = $'function\nfunction\nfunction' ]
  [ "$(sed -n 1p "$TMP/calls")" = 'distrobox enter ubuntu-dev -- zsh -lic exec "$0" "$@" herdr --session a b' ]
  [ "$(sed -n 2p "$TMP/calls")" = 'distrobox enter ubuntu-dev -- zsh -lic exec "$0" "$@" claude -p hi' ]
}

@test "host guard: in the box it defines nothing, so the real programs run" {
  run host_bash 'declare -F claude codex herdr dotfiles_box_run; echo "ps1=$PS1"'
  [ "$output" = 'ps1=' ]
}

@test "host guard: an interactive host prompt starts with host, once" {
  rm "$DOTFILES_CONTAINER_MARKER"
  run bash --norc --noprofile -i -c "PS1='\$ '; . \"$GUARD\"; . \"$GUARD\"; printf '%s\n' \"\$PS1\"" 2>/dev/null
  [ "$(tail -1 <<<"$output")" = '\[\e[1;33m\]host\[\e[0m\] $ ' ]
  # A non-interactive shell keeps its prompt.
  run host_bash 'echo "ps1=$PS1"'
  [ "$output" = 'ps1=' ]
}

@test "the names drift checks are the ones the guard defines" {
  names="$(sed -n "s/^dotfiles_box_names='\(.*\)'$/\1/p" "$GUARD")"
  [ "$names" = 'claude codex herdr' ]
  for n in $names; do grep -q "^$n() " "$GUARD"; done
}

@test "claude-link on the host hands the link to the box's Claude Code with itself as the terminal" {
  rm "$DOTFILES_CONTAINER_MARKER"
  local self; self="$(cd "$(dirname "$LINK")" && pwd)/$(basename "$LINK")"
  run "$LINK" 'claude-cli://open?q=hi'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/calls")" = "distrobox enter ubuntu-dev -- zsh -lic TERMINAL=\"\$0\" exec claude --handle-uri \"\$1\" $self claude-cli://open?q=hi" ]
  run "$LINK" a b
  [ "$status" -eq 2 ]
}

@test "claude-link in the box opens a host Ptyxis window that runs the program in the box, in its folder" {
  mkdir -p "$TMP/work dir"
  run sh -c 'cd "$1" && "$2" -e /opt/claude --deep-link-origin --prefill=aGk' _ "$TMP/work dir" "$LINK"
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$TMP/calls")" = "host-exec ptyxis -- distrobox enter ubuntu-dev -- zsh -lic cd -- \"\$0\" && exec \"\$@\" $TMP/work dir /opt/claude --deep-link-origin --prefill=aGk" ]
  [ "$(sed -n 2p "$TMP/calls")" = "ptyxis -- distrobox enter ubuntu-dev -- zsh -lic cd -- \"\$0\" && exec \"\$@\" $TMP/work dir /opt/claude --deep-link-origin --prefill=aGk" ]
}

@test "the claude-cli launcher calls claude-link and renders only on Bazzite" {
  run chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template < "$REPO/home/dot_local/share/applications/ubuntu-dev-claude-cli.desktop.tmpl"
  grep -qxF "Exec=\"$HOME/.local/libexec/dotfiles/claude-link\" %u" <<<"$output"
  grep -qxF 'MimeType=x-scheme-handler/claude-cli;' <<<"$output"
  grep -qxF 'NoDisplay=true' <<<"$output"
  # Elsewhere it isn't installed (home/.chezmoiignore).
  local os target ignored
  for os in linux darwin; do
    for target in distrobox host; do
      ignored="$(chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
        --override-data "{\"chezmoi\":{\"os\":\"$os\"},\"installTarget\":\"$target\"}" < "$REPO/home/.chezmoiignore")"
      if [ "$os/$target" = linux/distrobox ]; then
        ! grep -qx '.local/share/applications/ubuntu-dev-claude-cli.desktop' <<<"$ignored" || { echo "$os/$target"; false; }
      else
        grep -qx '.local/share/applications/ubuntu-dev-claude-cli.desktop' <<<"$ignored" || { echo "$os/$target"; false; }
        grep -qx '.local/libexec/dotfiles/claude-link' <<<"$ignored" || { echo "$os/$target"; false; }
        grep -qx '.config/bash/dotfiles-host.bash' <<<"$ignored" || { echo "$os/$target"; false; }
      fi
    done
  done
}
