#!/usr/bin/env bats
# The document portal's D-Bus guard (docs/workstation-apps.md, R5): what the file says, where it is installed,
# and that a private bus can't activate the portal through it. The activation test runs a throwaway dbus-daemon
# on a scratch socket with scratch service dirs only; it never touches the session bus, a portal or /run/user.

REPO="$BATS_TEST_DIRNAME/.."
GUARD="$REPO/home/dot_local/share/dbus-1/services/org.freedesktop.portal.Documents.service"

setup() { TMP="$(mktemp -d)"; }
teardown() {
  [ -n "${BUS_PID:-}" ] && kill "$BUS_PID" 2>/dev/null
  rm -rf "$TMP"
}

@test "the guard fails a private bus's activation and keeps the session bus's systemd unit" {
  grep -qxF '[D-BUS Service]' "$GUARD"
  grep -qxF 'Name=org.freedesktop.portal.Documents' "$GUARD"
  grep -qxF 'Exec=/bin/false' "$GUARD"
  grep -qxF 'SystemdService=xdg-document-portal.service' "$GUARD"
  [ "$(grep -c '^Exec=' "$GUARD")" -eq 1 ]
}

@test "the guard is installed only on Bazzite (Linux, installTarget = distrobox)" {
  local os target ignored
  for os in linux darwin; do
    for target in distrobox host ''; do
      ignored="$(chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
        --override-data "{\"chezmoi\":{\"os\":\"$os\"},\"installTarget\":\"$target\"}" < "$REPO/home/.chezmoiignore")"
      if [ "$os/$target" = linux/distrobox ]; then
        ! grep -qx '.local/share/dbus-1' <<<"$ignored" || { echo "$os/$target"; false; }
      else
        grep -qx '.local/share/dbus-1' <<<"$ignored" || { echo "$os/$target"; false; }
      fi
    done
  done
}

@test "a private bus that finds the guard first can't start the portal it would otherwise start" {
  command -v dbus-daemon >/dev/null && command -v dbus-send >/dev/null || skip "dbus-daemon and dbus-send needed"
  mkdir -p "$TMP/guard" "$TMP/system"
  cp "$GUARD" "$TMP/guard/"
  # A stand-in for the stock service file: it records that it ran.
  printf '#!/bin/sh\ntouch "%s/portal-ran"\nsleep 1\n' "$TMP" > "$TMP/portal"; chmod +x "$TMP/portal"
  printf '[D-BUS Service]\nName=org.freedesktop.portal.Documents\nExec=%s/portal\nSystemdService=xdg-document-portal.service\n' \
    "$TMP" > "$TMP/system/org.freedesktop.portal.Documents.service"
  activate() { # <service dir>... : a scratch bus with only these dirs, first one first; activate the portal on it
    local dirs="" d
    for d; do dirs="$dirs<servicedir>$d</servicedir>"; done
    cat > "$TMP/bus.conf" <<CONF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig><type>session</type><listen>unix:path=$TMP/bus</listen><auth>EXTERNAL</auth>$dirs
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy>
</busconfig>
CONF
    dbus-daemon --config-file="$TMP/bus.conf" --nofork --nopidfile & BUS_PID=$!
    for _ in $(seq 50); do [ -S "$TMP/bus" ] && break; sleep 0.1; done
    run dbus-send --bus="unix:path=$TMP/bus" --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
      org.freedesktop.DBus.StartServiceByName string:org.freedesktop.portal.Documents uint32:0
    kill "$BUS_PID"; wait "$BUS_PID" 2>/dev/null || true; BUS_PID=""; rm -f "$TMP/bus"
  }
  activate "$TMP/guard" "$TMP/system"
  [ "$status" -ne 0 ]
  [[ "$output" == *Spawn.ChildExited* ]] || false
  [ ! -e "$TMP/portal-ran" ]
  # Without the guard the same bus starts the stand-in: the scratch bus does activate.
  activate "$TMP/system"
  for _ in $(seq 50); do [ -e "$TMP/portal-ran" ] && break; sleep 0.1; done
  [ -e "$TMP/portal-ran" ]
}
