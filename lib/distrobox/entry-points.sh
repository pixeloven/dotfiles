#!/usr/bin/env bash
# Bazzite (installTarget = distrobox): make every way in land in the ubuntu-dev box, and keep its launcher safe
# (docs/workstation-apps.md, "Where things run"). Runs from chezmoi apply in the box, on every apply, and writes
# only what differs from what it wants:
# 1. distrobox's own ubuntu-dev.desktop in the host's app grid: its "Remove Ubuntu-dev from system" action
#    (distrobox rm) goes, so one right-click can't destroy the box. distrobox writes the file again when it
#    builds the box; the next apply removes the action again.
# 2. claude-cli:// links: the host's default becomes the box launcher chezmoi writes
#    (ubuntu-dev-claude-cli.desktop), so a link starts the box's Claude Code, never the host's. Claude Code's
#    own claude-code-url-handler.desktop stays: while it is there, Claude Code doesn't take the link back.
# 3. Web links from box programs: GIO and xdg-mime in the box can't see the host's browser (a Flatpak), so
#    they picked an app in the box that registers for http and https (ChatGPT). The box's own /etc/xdg
#    defaults now name a box-only launcher that runs distrobox's xdg-open shim, which opens the host's default
#    browser. The host's defaults, in the shared ~/.config/mimeapps.list, are not changed.
# Outside a box it does only 1 (the shared home); 2 and 3 need the box's distrobox-host-exec and /etc.
# Test seams: DOTFILES_CONTAINER_MARKER, DOTFILES_BOX_ROOT (prefix for the box's /etc and /usr/local).
set -eu
box=ubuntu-dev
root="${DOTFILES_BOX_ROOT:-}"
in_box=false
[ ! -e "${DOTFILES_CONTAINER_MARKER:-/run/.containerenv}" ] || in_box=true
apps="$HOME/.local/share/applications"

on_host() { if $in_box; then (cd "$HOME" && distrobox-host-exec "$@"); else "$@"; fi; }
say() { echo "dotfiles: $*"; }

# 1. No "Remove" action on distrobox's launcher for the box.
launcher() {
  local f="$apps/$box.desktop" tmp
  [ -f "$f" ] && grep -q '^\[Desktop Action Remove\]' "$f" || return 0
  tmp="$(mktemp "$f.XXXXXX")"
  awk '
    /^\[/ { drop = ($0 == "[Desktop Action Remove]") }
    drop { next }
    /^Actions=/ {
      n = split(substr($0, 9), a, ";"); out = ""
      for (i = 1; i <= n; i++) if (a[i] != "" && a[i] != "Remove") out = out a[i] ";"
      if (out == "") next
      $0 = "Actions=" out
    }
    { print }' "$f" > "$tmp"
  # A blank line the dropped group leaves at the end goes too.
  awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] == "") n--; for (i = 1; i <= n; i++) print l[i] }' "$tmp" > "$f"
  rm -f "$tmp"
  say "removed the Remove action from $f (it ran distrobox rm $box)"
}

# 2. claude-cli:// opens the box's Claude Code.
claude_links() {
  local want="$box-claude-cli.desktop" have
  [ -f "$apps/$want" ] || return 0
  have="$(on_host xdg-mime query default x-scheme-handler/claude-cli 2>/dev/null || true)"
  [ "$have" = "$want" ] && return 0
  on_host update-desktop-database "$apps" >/dev/null 2>&1 || true
  on_host xdg-mime default "$want" x-scheme-handler/claude-cli || { echo "dotfiles: couldn't point claude-cli:// links at $want" >&2; return 0; }
  say "claude-cli:// links open the box's Claude Code ($want; was ${have:-none})"
}

# 3. In the box, http and https open the host's browser.
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/root-steps.sh
. "$here/../root-steps.sh"
as_root() { if [ "$(id -u)" = 0 ] || [ -w "$root/etc" ]; then "$@"; else sudo "$@"; fi; }
put() { # <dest> <content file> : write it world-readable when its content differs
  [ -f "$1" ] && cmp -s "$1" "$2" && return 0
  if [ "$(id -u)" != 0 ] && [ ! -w "$root/etc" ] && ! root_ok; then root_defer "in the box: $here/entry-points.sh"; return 0; fi
  (umask 022; as_root mkdir -p "$(dirname "$1")")
  as_root install -m 0644 "$2" "$1"
  say "wrote $1"
}
browser() {
  local shim="$root/usr/local/bin/xdg-open" entry="dotfiles-host-browser.desktop" list tmp
  case "$(readlink "$shim" 2>/dev/null || true)" in
    */distrobox-host-exec) ;;
    *) echo "dotfiles: no distrobox xdg-open shim at /usr/local/bin/xdg-open in this box; web links from box apps keep the box's own default" >&2; return 0 ;;
  esac
  tmp="$(mktemp -d)"
  cat > "$tmp/entry" <<'ENTRY'
[Desktop Entry]
Type=Application
Name=Host browser
Comment=Opens web links from the box in the host's default browser, through distrobox's xdg-open
NoDisplay=true
TryExec=/usr/local/bin/xdg-open
Exec=/usr/local/bin/xdg-open %u
MimeType=x-scheme-handler/http;x-scheme-handler/https;
ENTRY
  # The box's system-wide defaults: below the shared ~/.config/mimeapps.list, whose browser (a host Flatpak)
  # isn't in the box, so this one is the first installed default the box finds. Other lines stay.
  list="$root/etc/xdg/mimeapps.list"
  if [ -f "$list" ]; then cp "$list" "$tmp/list"; else : > "$tmp/list"; fi
  awk -v e="$entry" '
    function ours() { print "x-scheme-handler/http=" e ";"; print "x-scheme-handler/https=" e ";"; done = 1 }
    /^\[/ { if (in_def && !done) ours(); in_def = ($0 == "[Default Applications]") }
    in_def && /^x-scheme-handler\/https?=/ { next }
    { print }
    in_def && /^\[Default Applications\]$/ { ours() }
    END { if (!done) { if (NR) print ""; print "[Default Applications]"; ours() } }' "$tmp/list" > "$tmp/list.new"
  put "$root/usr/local/share/applications/$entry" "$tmp/entry"
  put "$list" "$tmp/list.new"
  rm -rf "$tmp"
}

launcher
if $in_box; then
  claude_links
  browser
fi
