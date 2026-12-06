#!/usr/bin/env bash
# comfyui-launcher.sh : Comfy Desktop's dock icon on an Ubuntu host. Run by
# home/.chezmoiscripts/run_after_47-comfyui.sh.tmpl when comfyui is among the workstation apps.
#
# Comfy's Ubuntu package (comfyui-desktop-2 1.2.2) installs /usr/share/applications/comfyui-desktop-2.desktop
# with StartupWMClass=Comfy Desktop. Its window reports another identity: its package.json has
# productName "Comfy Desktop" and no desktopName, so Electron sets CHROME_DESKTOP to comfy-desktop.desktop
# and uses comfy-desktop as both the Wayland app_id and the X11 WM_CLASS. GNOME can't match that window to
# the launcher, and the dock shows a generic icon while Comfy runs.
#
# The fix is a user launcher with the same name in ~/.local/share/applications, which takes the place of the
# system one: a copy of it with StartupWMClass=comfy-desktop and a first line that marks it as written here.
# Each run refreshes the copy from the system launcher, so an updated package carries over, and writes only
# when something changed. When the system launcher is gone, or already names comfy-desktop, the copy is
# removed. A launcher of that name that this script didn't write is left alone. Only on an Ubuntu host: in a
# container, ~/.local/share/applications is the host's, where /opt/Comfy Desktop doesn't exist.
# Test seams: DOTFILES_OS_RELEASE, DOTFILES_CONTAINER_MARKER (a file that marks a container),
# DOTFILES_COMFY_LAUNCHER (the system launcher).

set -uo pipefail

wmclass=comfy-desktop
marker="# Written by dotfiles (lib/comfyui-launcher.sh): Comfy Desktop's window reports $wmclass. Changes here are replaced."
system="${DOTFILES_COMFY_LAUNCHER:-/usr/share/applications/comfyui-desktop-2.desktop}"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
own="$apps/comfyui-desktop-2.desktop"
say() { echo "comfyui-launcher: $*"; }

os_id="$(sed -n 's/^ID=//p' "${DOTFILES_OS_RELEASE:-/etc/os-release}" 2>/dev/null | tr -d "\"'")"
[ "$os_id" = ubuntu ] || exit 0
if [ -n "${DOTFILES_CONTAINER_MARKER:-}" ]; then [ -e "$DOTFILES_CONTAINER_MARKER" ] && exit 0
elif [ -e /run/.containerenv ] || [ -e /.dockerenv ]; then exit 0; fi

ours() { [ -f "$own" ] && [ "$(head -n 1 "$own")" = "$marker" ]; }
refresh() { command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$apps" 2>/dev/null; return 0; }
remove() { ours || return 0; rm -f "$own" && refresh && say "removed $own ($1)"; }

[ -f "$system" ] || { remove "Comfy Desktop's system launcher is gone"; exit 0; }
if grep -qx "StartupWMClass=$wmclass" "$system"; then remove "the system launcher already names $wmclass"; exit 0; fi
if [ -e "$own" ] && ! ours; then say "$own is not one dotfiles wrote; left alone"; exit 0; fi

# The copy: the marker, then the system launcher with its StartupWMClass set (added to [Desktop Entry]
# when it has none). Other groups, such as desktop actions, are copied as they are.
want="$(printf '%s\n' "$marker"; awk -v cls="StartupWMClass=$wmclass" '
  /^\[/ { if (main && !done) { print cls; done = 1 } main = ($0 == "[Desktop Entry]") }
  main && /^StartupWMClass=/ { if (!done) { print cls; done = 1 } next }
  { print }
  END { if (main && !done) print cls }' "$system")"
[ -f "$own" ] && [ "$(cat "$own")" = "$want" ] && exit 0
if ! { mkdir -p "$apps" && printf '%s\n' "$want" > "$own.dotfiles.tmp" && mv -f "$own.dotfiles.tmp" "$own"; }; then
  rm -f "$own.dotfiles.tmp"; echo "comfyui-launcher: could not write $own" >&2; exit 1
fi
refresh
say "wrote $own (StartupWMClass=$wmclass, so the dock shows Comfy's icon)"
