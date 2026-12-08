#!/usr/bin/env bash
# The agent-tooling tool set's install (docs/agent-dev.md): no-mistakes and treehouse from their vendors' GitHub
# releases, each archive checked against its pinned sha256, and the axi CLIs (gh-axi, tasks-axi, quota-axi,
# lavish-axi) as npm globals of fnm's default Node, at the versions in lib/agent-dev.txt.
#
# Usage: agent-dev.sh ensure|check [tool...]
#   tool    only these tools (a release name or an npm package, as the agent-tooling set's tools in
#           lib/toolsets.txt name them); none means every tool in lib/agent-dev.txt. chezmoi apply and
#           bin/drift pass the ones the toolsets answer turns on, so toolsetsExclude leaves the rest alone.
#   ensure  install each tool that is missing or older than its pin (chezmoi apply runs it when the set is on).
#           A newer copy, from a tool's own update command, is left alone. A release program goes where its
#           vendor's install.sh puts it (no-mistakes in ~/.no-mistakes/bin with a ~/.local/bin link, treehouse
#           in ~/.local/bin), replaced in one move; a running no-mistakes daemon keeps its version until you
#           restart it. npm tools go in with `fnm exec --using=default npm install -g --ignore-scripts`.
#   check   read-only and offline; one drift line per finding, as bin/drift prints them:
#           agent-dev-missing / agent-dev-behind / agent-dev-ahead / agent-dev-shadowed <tab> <target> <tab> <action>
# Exit 0, or 1 when an install failed (check always exits 0).
# Test seams: AGENT_DEV_RELEASE_URL (default https://github.com), AGENT_DEV_OS and AGENT_DEV_ARCH.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TABLE="$REPO/lib/agent-dev.txt"
BASE="${AGENT_DEV_RELEASE_URL:-https://github.com}"
MODE="${1:-}"
[ "$#" -gt 0 ] && shift
ONLY=("$@")
FAILED=0

os="${AGENT_DEV_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
arch="${AGENT_DEV_ARCH:-$(uname -m)}"
case "$arch" in aarch64) arch=arm64 ;; amd64) arch=x86_64 ;; esac
case "$arch" in x86_64) asset_arch=amd64 ;; *) asset_arch="$arch" ;; esac

say() { echo "agent-dev: $*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
wanted() { # <tool> : no tools were named, or this one was
  local t
  [ "${#ONLY[@]}" -eq 0 ] && return 0
  for t in "${ONLY[@]}"; do [ "$t" = "$1" ] && return 0; done
  return 1
}
rows() { # <kind> : the table's lines of that kind, for the tools wanted
  local line name
  while IFS= read -r line; do
    read -r _ name _ <<<"$line"
    if wanted "$name"; then printf '%s\n' "$line"; fi
  done < <(awk -v k="$1" '$1 == k' "$TABLE")
}
sum_for() { awk -v n="$1" -v p="$os-$arch" '$1 == "sha256" && $2 == n && $3 == p { print $4; exit }' "$TABLE"; }
sha256() { if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }
older() { # <a> <b> : a is an earlier version than b
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]
}
version_of() { # <program> : the first x.y.z its --version prints, or nothing
  [ -x "$1" ] || return 0
  "$1" --version </dev/null 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1
}

# --- release programs ---

ensure_link() { # <name> <program> : ~/.local/bin/<name> -> program, unless another copy has that name there
  local bin="$HOME/.local/bin" l
  l="$(readlink "$bin/$1" 2>/dev/null)" || l=""
  if [ "$l" = "$2" ]; then return 0
  elif [ -e "$bin/$1" ] || [ -L "$bin/$1" ]; then say "$bin/$1 is another copy; left alone (the pinned one is $2)"
  else mkdir -p "$bin" && ln -s "$2" "$bin/$1" || FAILED=1
  fi
}

ensure_release() { # <name> <version> <owner/repo> <dir>
  local name="$1" ver="$2" dir="$HOME/$4" dest="$HOME/$4/$1" got sum asset tmp stage was
  was="$(version_of "$dest")"
  if [ -n "$was" ] && ! older "$was" "$ver"; then
    [ "$was" = "$ver" ] || say "$dest is $was, newer than the pin $ver; left alone"
  elif [ -L "$dest" ]; then
    say "$dest is a link to $(readlink "$dest"), not a copy this set installs; left alone (pin $ver)"
  else
    sum="$(sum_for "$name")"
    [ -n "$sum" ] || { say "no $name $ver build is pinned for $os-$arch; skipping it"; return 0; }
    asset="$name-v$ver-$os-$asset_arch.tar.gz"
    tmp="$(mktemp -d)" || { FAILED=1; return; }
    say "downloading $name $ver ($os-$asset_arch)"
    if ! curl -fsSL -o "$tmp/$asset" "$BASE/$3/releases/download/v$ver/$asset"; then
      say "could not fetch $BASE/$3/releases/download/v$ver/$asset"; rm -rf "$tmp"; FAILED=1; return
    fi
    got="$(sha256 "$tmp/$asset")"
    if [ "$got" != "$sum" ]; then
      say "$asset failed its sha256 check (expected $sum, got ${got:-none}); not installing it"; rm -rf "$tmp"; FAILED=1; return
    fi
    if ! tar -xzf "$tmp/$asset" -C "$tmp" "$name" 2>/dev/null || [ ! -f "$tmp/$name" ] || [ -L "$tmp/$name" ]; then
      say "the $asset archive has no $name program"; rm -rf "$tmp"; FAILED=1; return
    fi
    { mkdir -p "$dir" && stage="$(mktemp "$dir/.$name.XXXXXX")"; } || { rm -rf "$tmp"; FAILED=1; return; }
    if cp "$tmp/$name" "$stage" && chmod 755 "$stage" && mv -f "$stage" "$dest"; then
      say "installed $name $ver in $dest"
    else
      rm -f "$stage"; FAILED=1
    fi
    rm -rf "$tmp"
    got="$(version_of "$dest")"
    [ "$got" = "$ver" ] || { say "$dest reports ${got:-no version}, not $ver"; FAILED=1; }
    if [ "$name" = no-mistakes ] && [ -n "$was" ]; then
      say "a running no-mistakes daemon keeps $was until it restarts: run \`no-mistakes daemon restart\` when no pipeline run is active"
    fi
  fi
  [ "$4" = .local/bin ] || [ ! -x "$dest" ] || ensure_link "$name" "$dest"
}

path_past_box() { # PATH without the box's no-mistakes wrapper folder, which runs the next no-mistakes on PATH (RUNBOOK §9b)
  local d out="" IFS=:
  for d in $PATH; do [ "$d" = "$HOME/.local/libexec/no-mistakes-box" ] || out="${out:+$out:}$d"; done
  printf '%s' "$out"
}

check_release() { # <name> <version> <owner/repo> <dir>
  local name="$1" ver="$2" dest="$HOME/$4/$1" got p
  [ -n "$(sum_for "$name")" ] || return 0
  got="$(version_of "$dest")"
  if [ -z "$got" ]; then emit agent-dev-missing "$name $ver ($dest)" "dotfiles apply"; return 0
  elif older "$got" "$ver"; then emit agent-dev-behind "$name $got, pin $ver ($dest)" "dotfiles apply"
  elif [ "$got" != "$ver" ]; then emit agent-dev-ahead "$name $got, pin $ver ($dest)" "bump it in lib/agent-dev.txt, or leave it"
  fi
  p="$(PATH="$(path_past_box)"; command -v "$name" 2>/dev/null)" || p=""
  if [ -n "$p" ] && [ "$p" != "$dest" ] && ! { [ "$p" = "$HOME/.local/bin/$name" ] && [ "$(readlink "$p" 2>/dev/null)" = "$dest" ]; }; then
    emit agent-dev-shadowed "$p" "remove that copy so the pinned $dest runs"
  fi
}

# --- npm globals of fnm's default Node ---

fnm_npm() { fnm exec --using=default npm "$@"; }
npm_root() { have fnm && fnm_npm root -g </dev/null 2>/dev/null; }
npm_version() { # <npm root> <package>
  [ -n "$1" ] && [ -f "$1/$2/package.json" ] && jq -r '.version // empty' "$1/$2/package.json" 2>/dev/null
}

ensure_npm() {
  local root pkg ver got want=()
  if ! have fnm; then say "fnm not found (it comes with the Brewfile); skipping the axi CLIs"; FAILED=1; return; fi
  if ! root="$(npm_root)" || [ -z "$root" ]; then
    say "fnm has no default Node (fnm install 22 && fnm default 22, RUNBOOK); skipping the axi CLIs"; FAILED=1; return
  fi
  while read -r _ pkg ver; do
    got="$(npm_version "$root" "$pkg")"
    if [ -n "$got" ] && ! older "$got" "$ver"; then
      [ "$got" = "$ver" ] || say "$pkg is $got, newer than the pin $ver; left alone"
    else
      want+=("$pkg@$ver")
    fi
  done < <(rows npm)
  [ "${#want[@]}" -gt 0 ] || return 0
  say "npm install -g ${want[*]} (fnm's default Node)"
  fnm_npm install -g --ignore-scripts --no-audit --no-fund --no-update-notifier --loglevel=error "${want[@]}" </dev/null >/dev/null ||
    { say "failed: npm install -g ${want[*]}"; FAILED=1; }
}

check_npm() {
  local root pkg ver got
  root="$(npm_root)" || root=""
  while read -r _ pkg ver; do
    got="$(npm_version "$root" "$pkg")"
    if [ -z "$got" ]; then
      if [ -n "$root" ]; then emit agent-dev-missing "$pkg $ver (npm -g)" "dotfiles apply"
      else emit agent-dev-missing "$pkg $ver (npm -g)" "fnm install 22 && fnm default 22, then dotfiles apply"
      fi
    elif older "$got" "$ver"; then emit agent-dev-behind "$pkg $got, pin $ver (npm -g)" "dotfiles apply"
    elif [ "$got" != "$ver" ]; then emit agent-dev-ahead "$pkg $got, pin $ver (npm -g)" "bump it in lib/agent-dev.txt, or leave it"
    fi
  done < <(rows npm)
}

[ -f "$TABLE" ] || { say "no $TABLE"; exit 1; }
case "$MODE" in
  ensure)
    while read -r _ name ver repo dir; do ensure_release "$name" "$ver" "$repo" "$dir"; done < <(rows release)
    [ -z "$(rows npm)" ] || ensure_npm # fnm and Node only matter when an npm tool is wanted
    ;;
  check)
    while read -r _ name ver repo dir; do check_release "$name" "$ver" "$repo" "$dir"; done < <(rows release)
    [ -z "$(rows npm)" ] || check_npm
    exit 0
    ;;
  *) echo "usage: agent-dev.sh ensure|check [tool...]" >&2; exit 2 ;;
esac
exit "$FAILED"
