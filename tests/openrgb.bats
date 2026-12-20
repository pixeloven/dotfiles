#!/usr/bin/env bats
# OpenRGB on the Bazzite PC (docs/workstation-apps.md, OpenRGB). Intent: after a resume the OpenRGB server scans the RAM
# sticks again, because the first scan after a power-off misses them (the captain's cold-boot report). The real
# resume and the RAM are not reached here; the stubs stand in for dbus-monitor and systemctl.

REPO="$BATS_TEST_DIRNAME/.."
WATCH="$REPO/home/dot_local/libexec/dotfiles/executable_openrgb-resume-watch"

setup() { TMP="$(mktemp -d)"; mkdir "$TMP/stub"; export PATH="$TMP/stub:$PATH" LOG="$TMP/log"; }
teardown() { rm -rf "$TMP"; }

stub() { printf '#!/bin/sh\n%s\n' "$2" > "$TMP/stub/$1"; chmod +x "$TMP/stub/$1"; }

@test "the watcher restarts the server when the PC wakes, not when it goes to sleep" {
  # dbus-monitor prints a signal's boolean on its own line.
  stub dbus-monitor 'printf "signal member=PrepareForSleep\n   boolean true\nsignal member=PrepareForSleep\n   boolean false\n"'
  stub systemctl 'echo "systemctl $*" >> "$LOG"'
  OPENRGB_RESUME_DELAY=0 run "$WATCH"
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "systemctl --user restart openrgb-server.service" ]
}

@test "going to sleep alone restarts nothing" {
  stub dbus-monitor 'printf "   boolean true\n"'
  stub systemctl 'echo x >> "$LOG"'
  OPENRGB_RESUME_DELAY=0 run "$WATCH"
  [ "$status" -eq 0 ]
  [ ! -e "$LOG" ]
}

@test "the watcher restarts the server once per wake" {
  stub dbus-monitor 'for i in 1 2; do printf "   boolean true\n   boolean false\n"; done'
  stub systemctl 'echo x >> "$LOG"'
  OPENRGB_RESUME_DELAY=0 run "$WATCH"
  [ "$(wc -l < "$LOG")" -eq 2 ]
}

@test "the units and the watcher are installed only on Bazzite (Linux, installTarget = distrobox)" {
  local os target ignored f
  for os in linux darwin; do
    for target in distrobox host ''; do
      ignored="$(chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
        --override-data "{\"chezmoi\":{\"os\":\"$os\"},\"installTarget\":\"$target\"}" < "$REPO/home/.chezmoiignore")"
      for f in .config/systemd .local/libexec/dotfiles/openrgb-resume-watch; do
        if [ "$os/$target" = linux/distrobox ]; then
          ! grep -qx "$f" <<<"$ignored" || { echo "$os/$target $f"; false; }
        else
          grep -qx "$f" <<<"$ignored" || { echo "$os/$target $f"; false; }
        fi
      done
    done
  done
}

@test "the server unit runs OpenRGB's own server and both units start at login" {
  local d="$REPO/home/dot_config/systemd/user"
  grep -qx 'ExecStart=/usr/bin/flatpak run org.openrgb.OpenRGB --server --noautoconnect' "$d/openrgb-server.service"
  grep -qx 'ExecStart=%h/.local/libexec/dotfiles/openrgb-resume-watch' "$d/openrgb-resume.service"
  grep -qx 'WantedBy=default.target' "$d/openrgb-server.service"
  grep -qx 'WantedBy=default.target' "$d/openrgb-resume.service"
}
