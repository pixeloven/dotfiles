#!/usr/bin/env bats
# lib/comfyui-launcher.sh: on an Ubuntu host, a user copy of Comfy Desktop's launcher whose StartupWMClass
# names the class its window reports (comfy-desktop), so GNOME's dock shows Comfy's icon. It runs in a
# throwaway HOME, with a scratch os-release, container marker and system launcher.

REPO="$BATS_TEST_DIRNAME/.."
CMD="$REPO/lib/comfyui-launcher.sh"

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home" XDG_DATA_HOME="$TMP/home/.local/share"
  export DOTFILES_OS_RELEASE="$TMP/os-release" DOTFILES_CONTAINER_MARKER="$TMP/no-containerenv"
  export DOTFILES_COMFY_LAUNCHER="$TMP/usr/comfyui-desktop-2.desktop"
  OWN="$XDG_DATA_HOME/applications/comfyui-desktop-2.desktop"
  mkdir -p "$HOME" "$TMP/usr"
  printf 'NAME="Ubuntu"\nID=ubuntu\nID_LIKE=debian\n' > "$DOTFILES_OS_RELEASE"
  # The launcher as Comfy's package (comfyui-desktop-2 1.2.2) installs it.
  cat > "$DOTFILES_COMFY_LAUNCHER" <<'EOF'
[Desktop Entry]
Name=Comfy Desktop
Exec=/bin/sh -c '"/opt/Comfy Desktop/comfyui-desktop-2" $(unshare -Ur true 2>/dev/null || echo --no-sandbox) "$@"' _ %U
Terminal=false
Type=Application
Icon=comfyui-desktop-2
StartupWMClass=Comfy Desktop
Comment=Comfy Desktop
MimeType=x-scheme-handler/comfy;
Categories=AudioVideo;Graphics;3DGraphics;
EOF
}
teardown() { rm -rf "$TMP"; }

@test "script passes bash -n" {
  run bash -n "$CMD"
  [ "$status" -eq 0 ]
}

@test "on an Ubuntu host it writes a copy of the launcher with StartupWMClass=comfy-desktop" {
  run "$CMD"
  [ "$status" -eq 0 ]
  [[ "$output" == *"wrote $OWN"* ]] || false
  [[ "$(head -n 1 "$OWN")" == '# Written by dotfiles'* ]] || false
  # Every other line is the system launcher's, in order.
  diff <(tail -n +2 "$OWN") <(sed 's/^StartupWMClass=.*/StartupWMClass=comfy-desktop/' "$DOTFILES_COMFY_LAUNCHER")
  [ "$(grep -c '^StartupWMClass=' "$OWN")" -eq 1 ]
}

@test "a second run changes nothing and says nothing" {
  "$CMD"
  before="$(stat -c %Y "$OWN" 2>/dev/null || stat -f %m "$OWN")"; cp "$OWN" "$TMP/first"
  sleep 1
  run "$CMD"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$OWN" "$TMP/first"
  [ "$(stat -c %Y "$OWN" 2>/dev/null || stat -f %m "$OWN")" = "$before" ]
}

@test "an updated system launcher is carried over to the copy" {
  "$CMD"
  sed -i.bak 's|^Comment=.*|Comment=Comfy Desktop, updated|' "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  [[ "$output" == *"wrote $OWN"* ]] || false
  grep -qx 'Comment=Comfy Desktop, updated' "$OWN"
  grep -qx 'StartupWMClass=comfy-desktop' "$OWN"
}

@test "a launcher with no StartupWMClass gets one in [Desktop Entry], not in its actions" {
  printf '[Desktop Entry]\nName=Comfy Desktop\nExec=comfy\n\n[Desktop Action new]\nName=New\nExec=comfy --new\n' > "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  [ "$status" -eq 0 ]
  [ "$(tail -n +2 "$OWN")" = "$(printf '[Desktop Entry]\nName=Comfy Desktop\nExec=comfy\n\nStartupWMClass=comfy-desktop\n[Desktop Action new]\nName=New\nExec=comfy --new')" ]
}

@test "nothing is written off Ubuntu, in a container, or without the system launcher" {
  printf 'ID=fedora\n' > "$DOTFILES_OS_RELEASE"
  run "$CMD"
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$OWN" ]
  printf 'ID=ubuntu\n' > "$DOTFILES_OS_RELEASE"
  touch "$TMP/containerenv"
  DOTFILES_CONTAINER_MARKER="$TMP/containerenv" run "$CMD"
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$OWN" ]
  rm "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$OWN" ]
}

@test "its copy is removed once the system launcher is gone or names comfy-desktop itself" {
  "$CMD"
  sed -i.bak 's/^StartupWMClass=.*/StartupWMClass=comfy-desktop/' "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  [[ "$output" == *"removed $OWN"* ]] || false
  [ ! -e "$OWN" ]
  cp "$DOTFILES_COMFY_LAUNCHER.bak" "$DOTFILES_COMFY_LAUNCHER"
  "$CMD"
  rm "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  [[ "$output" == *"removed $OWN"* ]] || false
  [ ! -e "$OWN" ]
}

@test "a launcher of that name that dotfiles didn't write is left alone" {
  mkdir -p "$(dirname "$OWN")"
  printf '[Desktop Entry]\nName=My Comfy\n' > "$OWN"
  cp "$OWN" "$TMP/mine"
  run "$CMD"
  [ "$status" -eq 0 ]
  [[ "$output" == *"not one dotfiles wrote; left alone"* ]] || false
  cmp "$OWN" "$TMP/mine"
  rm "$DOTFILES_COMFY_LAUNCHER"
  run "$CMD"
  cmp "$OWN" "$TMP/mine"
}
