#!/usr/bin/env bash
# The browser-automation tool set's install (docs/browser.md): chrome-devtools-axi, chrome-devtools-mcp and Playwright CLI
# at the versions in lib/agent-browser/package-lock.json, and Chrome for Testing at the version in
# lib/agent-browser.txt, under ~/.local/share/agent-browser, for the agent lane that the agent-browser
# command and dotfiles.zsh set up.
#
# Usage: agent-browser.sh ensure|check
#   ensure  install what is missing or not at its pin (chezmoi apply runs it when the browser-automation set is on):
#           `npm ci --ignore-scripts` of the lockfile into <home>/npm; this platform's Chrome for Testing zip,
#           kept only if its sha256 matches the pin, into <home>/chrome/<version> with <home>/chrome/current
#           pointing at it; the agent profile folder <home>/profile (mode 700); chrome-devtools-axi and
#           playwright-cli links in ~/.local/bin where nothing else has that name. It also removes the bare `chrome-devtools-axi`
#           SessionStart hook that `chrome-devtools-axi setup hooks` puts in ~/.claude/settings.json and
#           ~/.codex/hooks.json (backing the file up first): it shows whatever browser the default session
#           is attached to. The managed `agent-browser hook` replaces it.
#   check   read-only and offline; one drift line per finding, as bin/drift prints them:
#           browser-missing / browser-shadowed / browser-hook <tab> <target> <tab> <suggested action>
# Exit 0, or 1 when an install failed (check always exits 0).
# AGENT_BROWSER_HOME moves the install (default ~/.local/share/agent-browser); agent-browser and dotfiles.zsh
# read it too. Test seams: AGENT_BROWSER_CFT_URL (the Chrome for Testing download base), AGENT_BROWSER_OS
# and AGENT_BROWSER_ARCH.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
H="${AGENT_BROWSER_HOME:-$HOME/.local/share/agent-browser}"
CFT_URL="${AGENT_BROWSER_CFT_URL:-https://storage.googleapis.com/chrome-for-testing-public}"
TABLE="$REPO/lib/agent-browser.txt"
LOCK="$REPO/lib/agent-browser/package-lock.json"
MODE="${1:-}"
FAILED=0

os="${AGENT_BROWSER_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
arch="${AGENT_BROWSER_ARCH:-$(uname -m)}"
case "$arch" in aarch64) arch=arm64 ;; amd64) arch=x86_64 ;; esac

say() { echo "agent-browser: $*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }

version="$(awk '$1 == "version" { print $2; exit }' "$TABLE")"
read -r platform sum <<<"$(awk -v k="$os-$arch" '$1 == k { print $2, $3; exit }' "$TABLE")"
case "$os" in
  darwin) exe_rel="Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" ;;
  *) exe_rel="chrome" ;;
esac
axi_bin="$H/npm/node_modules/.bin/chrome-devtools-axi"
pw_bin="$H/npm/node_modules/.bin/playwright-cli"
mcp_js="$H/npm/node_modules/.bin/chrome-devtools-mcp"

npm_current() { cmp -s "$LOCK" "$H/npm/package-lock.json" && [ -x "$axi_bin" ] && [ -x "$pw_bin" ] && [ -f "$mcp_js" ]; }
chrome_current() {
  [ -n "$platform" ] && [ -x "$H/chrome/$version/chrome-$platform/$exe_rel" ] &&
    [ "$(readlink "$H/chrome/current" 2>/dev/null)" = "$version/chrome-$platform" ]
}

sha256() { if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }
unpack() { # <zip> <dir> : keep symlinks and modes (the macOS app bundle needs both)
  if [ "$os" = darwin ] && have ditto; then ditto -x -k "$1" "$2"
  elif have unzip; then unzip -q "$1" -d "$2"
  elif have bsdtar; then bsdtar -xf "$1" -C "$2"
  else say "needs unzip to unpack Chrome for Testing"; return 1
  fi
}

ensure_npm() {
  local stage
  npm_current && return 0
  have npm || { say "npm not found (install Node with fnm, RUNBOOK); skipping chrome-devtools-axi, chrome-devtools-mcp and Playwright CLI"; FAILED=1; return; }
  { mkdir -p "$H" && stage="$(mktemp -d "$H/.npm.XXXXXX")"; } || { FAILED=1; return; }
  cp "$REPO/lib/agent-browser/package.json" "$LOCK" "$stage/" || { rm -rf "$stage"; FAILED=1; return; }
  say "npm ci: chrome-devtools-axi, chrome-devtools-mcp and Playwright CLI at the versions in lib/agent-browser/package-lock.json"
  if (cd "$stage" && npm ci --ignore-scripts --no-audit --no-fund --no-update-notifier --loglevel=error) </dev/null >/dev/null &&
    [ -x "$stage/node_modules/.bin/chrome-devtools-axi" ] && [ -x "$stage/node_modules/.bin/playwright-cli" ] && [ -f "${stage}${mcp_js#"$H/npm"}" ]; then
    rm -rf "$H/.npm.old" && { [ ! -e "$H/npm" ] || mv "$H/npm" "$H/.npm.old"; } && mv "$stage" "$H/npm" || FAILED=1
    rm -rf "$H/.npm.old"
  else
    say "failed: npm ci in $stage"; rm -rf "$stage"; FAILED=1
  fi
}

ensure_chrome() {
  local tmp stage dir zip got d
  [ -n "$platform" ] || { say "Chrome for Testing has no build for $os-$arch; the agent lane needs a Chrome of its own here"; return; }
  dir="$H/chrome/$version/chrome-$platform"
  if [ ! -x "$dir/$exe_rel" ]; then
    zip="chrome-$platform.zip"
    tmp="$(mktemp -d)" || { FAILED=1; return; }
    say "downloading Chrome for Testing $version ($platform)"
    if ! curl -fsSL -o "$tmp/$zip" "$CFT_URL/$version/$platform/$zip"; then
      say "could not fetch $CFT_URL/$version/$platform/$zip"; rm -rf "$tmp"; FAILED=1; return
    fi
    got="$(sha256 "$tmp/$zip")"
    if [ "$got" != "$sum" ]; then
      say "$zip failed its sha256 check (expected $sum, got ${got:-none}); not installing it"; rm -rf "$tmp"; FAILED=1; return
    fi
    { mkdir -p "$H/chrome/$version" && stage="$(mktemp -d "$H/chrome/.unpack.XXXXXX")"; } || { rm -rf "$tmp"; FAILED=1; return; }
    if unpack "$tmp/$zip" "$stage" && [ -x "$stage/chrome-$platform/$exe_rel" ]; then
      rm -rf "$dir" && mv "$stage/chrome-$platform" "$dir" || FAILED=1
    else
      say "the $zip archive has no chrome-$platform/$exe_rel"; FAILED=1
    fi
    rm -rf "$tmp" "$stage"
    [ -x "$dir/$exe_rel" ] || return
  fi
  ln -sfn "$version/chrome-$platform" "$H/chrome/current" || { FAILED=1; return; }
  for d in "$H"/chrome/*/; do # older versions; a browser still running from one keeps its open files
    d="${d%/}"
    case "${d##*/}" in "$version"|current) ;; *) rm -rf "$d" ;; esac
  done
  # Checked where it will run: a missing system library shows here, not at an agent's first command.
  if ! "$dir/$exe_rel" --version >/dev/null 2>&1; then
    say "Chrome for Testing $version is installed but does not start here; on Debian or Ubuntu, install the libraries listed in $dir/deb.deps"
    FAILED=1
  fi
}

ensure_profile() { mkdir -p "$H/profile" && chmod 700 "$H/profile" || FAILED=1; }

ensure_link() { # <target> : ~/.local/bin/<its name> -> the pinned copy, unless another copy has that name there
  local bin="$HOME/.local/bin" name="${1##*/}" l
  [ -x "$1" ] || return 0
  l="$(readlink "$bin/$name" 2>/dev/null)" || l=""
  if [ -n "$l" ] && [ "${l#"$H"/}" != "$l" ]; then
    [ "$l" = "$1" ] || ln -sfn "$1" "$bin/$name" || FAILED=1
  elif [ -e "$bin/$name" ] || [ -L "$bin/$name" ]; then
    say "$bin/$name is another copy; left alone (the pinned one is $1)"
  else
    mkdir -p "$bin" && ln -s "$1" "$bin/$name" || FAILED=1
  fi
}

BARE='def bare: (.command? // "") | test("^([^ ]*/)?chrome-devtools-axi$");'
bare_hook() { [ -f "$1" ] && jq -e "$BARE [.hooks.SessionStart[]?.hooks[]? | select(bare)] | length > 0" "$1" >/dev/null 2>&1; }
retire_hook() { # <settings file> : drop the bare chrome-devtools-axi SessionStart hook, keeping everything else
  local tmp
  bare_hook "$1" || return 0
  tmp="$(mktemp "$1.XXXXXX")" || { FAILED=1; return; }
  if jq "$BARE .hooks.SessionStart |= map(.hooks |= map(select(bare | not)) | select((.hooks | length) > 0))" "$1" > "$tmp"; then
    { cp -p "$1" "$1.bak-$(date +%Y%m%d%H%M%S)" && mv "$tmp" "$1"; } || { rm -f "$tmp"; FAILED=1; return; }
    say "removed the bare chrome-devtools-axi SessionStart hook from $1; the managed agent-browser hook replaces it"
  else
    rm -f "$tmp"; FAILED=1
  fi
}

ensure() {
  ensure_npm
  ensure_chrome
  ensure_profile
  ensure_link "$axi_bin"
  ensure_link "$pw_bin"
  if have jq; then
    retire_hook "$HOME/.claude/settings.json"
    retire_hook "$HOME/.codex/hooks.json"
  fi
}

check() {
  local p
  npm_current || emit browser-missing "chrome-devtools-axi, chrome-devtools-mcp and Playwright CLI (lib/agent-browser/package-lock.json)" "dotfiles apply"
  [ -z "$platform" ] || chrome_current || emit browser-missing "Chrome for Testing $version ($platform)" "dotfiles apply"
  p="$(command -v chrome-devtools-axi 2>/dev/null)" || p=""
  if [ -n "$p" ] && [ -x "$axi_bin" ] && [ "$(readlink "$p" 2>/dev/null)" != "$axi_bin" ]; then
    emit browser-shadowed "$p" "remove that copy (npm uninstall -g chrome-devtools-axi) so the pinned one in ~/.local/bin runs"
  fi
  for p in "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json"; do
    bare_hook "$p" && emit browser-hook "$p" "dotfiles apply (removes the bare chrome-devtools-axi SessionStart hook)"
  done
  return 0
}

[ -n "$version" ] || { say "no version in $TABLE"; exit 1; }
case "$MODE" in
  ensure) ensure ;;
  check) check; exit 0 ;;
  *) echo "usage: agent-browser.sh ensure|check" >&2; exit 2 ;;
esac
exit "$FAILED"
