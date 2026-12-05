#!/usr/bin/env bash
# The agent-secrets feature's install and drift check (docs/agent-secrets.md): the 1Password CLI at the version
# pinned in lib/agent-secrets.txt, which agent-secret and agent-secret-run run, and the guard rails around it.
#
# Usage: agent-secrets.sh ensure|check [--token-file FILE]
#   ensure  install the pinned op when it is missing or at another version (chezmoi apply runs it while the
#           settings file has an agentSecrets table): this platform's zip from 1Password's download server, kept
#           only if its sha256 matches the pin, its op program in ~/.local/share/agent-secrets/bin, replaced in
#           one move. It never touches the op on PATH (Homebrew's 1password-cli) and never runs op but for
#           --version.
#   check   read-only and offline; one drift line per finding, as bin/drift prints them:
#           agent-secrets-missing  the pinned op isn't installed, or is at another version
#           agent-secrets-guard    a guard hook or deny rule is missing from ~/.claude/settings.json, or the guard
#                                  hook from ~/.codex/hooks.json (when Codex is installed)
#           agent-secrets-token    the token file (FILE, else the one ~/.config/agent-secrets/config.json names)
#                                  is missing, or isn't yours with mode 600 (or 400)
# Exit 0, or 1 when the install failed (check always exits 0).
# Test seams: AGENT_SECRETS_RELEASE_URL (default https://cache.agilebits.com/dist/1P/op2/pkg), AGENT_SECRETS_OS,
# AGENT_SECRETS_ARCH, AGENT_SECRETS_HOME and AGENT_SECRETS_CONFIG (common.sh).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TABLE="$REPO/lib/agent-secrets.txt"
BASE="${AGENT_SECRETS_RELEASE_URL:-https://cache.agilebits.com/dist/1P/op2/pkg}"
MODE="${1:-}"
FAILED=0
# shellcheck disable=SC1091 # the shared library, beside it once applied (tests run it from the repo)
. "$REPO/home/dot_local/libexec/agent-secrets/common.sh"

os="${AGENT_SECRETS_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
arch="${AGENT_SECRETS_ARCH:-$(uname -m)}"
case "$arch" in aarch64) arch=arm64 ;; amd64) arch=x86_64 ;; esac
case "$arch" in x86_64) asset_arch=amd64 ;; *) asset_arch="$arch" ;; esac

say() { echo "agent-secrets: $*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
sha256() { if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }
version_of() { [ -x "$1" ] && "$1" --version </dev/null 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1; }
unpack() { # <zip> <dir> : just the op program
  if have unzip; then unzip -q -o "$1" op -d "$2"
  elif have bsdtar; then bsdtar -xf "$1" -C "$2" op
  elif [ "$os" = darwin ] && have ditto; then ditto -x -k "$1" "$2"
  else say "needs unzip to unpack the 1Password CLI"; return 1
  fi
}

[ -f "$TABLE" ] || { say "no $TABLE"; exit 1; }
ver="$(awk '$1 == "op" { print $2; exit }' "$TABLE")"
sum="$(awk -v p="$os-$arch" '$1 == "sha256" && $2 == p { print $3; exit }' "$TABLE")"
dest="$(as_home)/bin/op"

ensure() {
  local got asset tmp stage
  [ -n "$sum" ] || { say "no 1Password CLI $ver build is pinned for $os-$arch; skipping it"; return 0; }
  got="$(version_of "$dest")"
  [ "$got" != "$ver" ] || return 0
  asset="op_${os}_${asset_arch}_v$ver.zip"
  tmp="$(mktemp -d)" || { FAILED=1; return; }
  say "downloading the 1Password CLI $ver ($os-$asset_arch)"
  if ! curl -fsSL -o "$tmp/$asset" "$BASE/v$ver/$asset"; then
    say "could not fetch $BASE/v$ver/$asset"; rm -rf "$tmp"; FAILED=1; return
  fi
  got="$(sha256 "$tmp/$asset")"
  if [ "$got" != "$sum" ]; then
    say "$asset failed its sha256 check (expected $sum, got ${got:-none}); not installing it"; rm -rf "$tmp"; FAILED=1; return
  fi
  mkdir -p "$tmp/x"
  if ! unpack "$tmp/$asset" "$tmp/x" >/dev/null 2>&1 || [ ! -f "$tmp/x/op" ] || [ -L "$tmp/x/op" ]; then
    say "the $asset archive has no op program"; rm -rf "$tmp"; FAILED=1; return
  fi
  { mkdir -p "$(dirname "$dest")" && stage="$(mktemp "$(dirname "$dest")/.op.XXXXXX")"; } || { rm -rf "$tmp"; FAILED=1; return; }
  if cp "$tmp/x/op" "$stage" && chmod 755 "$stage" && mv -f "$stage" "$dest"; then
    say "installed the 1Password CLI $ver in $dest"
  else
    rm -f "$stage"; FAILED=1
  fi
  rm -rf "$tmp"
  got="$(version_of "$dest")"
  [ "$got" = "$ver" ] || { say "$dest reports ${got:-no version}, not $ver"; FAILED=1; }
}

missing_from() { # <settings json> <fragment> : each owned hook command or deny rule the settings file lacks
  if [ ! -f "$1" ] || ! jq -e . "$1" >/dev/null 2>&1; then
    jq -r '[.hooks[][].hooks[].command, (.permissions.deny // [])[]][]' "$2"
    return
  fi
  jq -r --slurpfile f "$2" '
    . as $s
    | ([$f[0].hooks | to_entries[] | .key as $ev | .value[].hooks[].command
        | select(. as $c | ($s.hooks[$ev] // []) | all(.hooks[]?.command != $c))]
       + (($f[0].permissions.deny // []) - ($s.permissions.deny // [])))[]' "$1"
}

check() {
  local got token problem
  if [ -n "$sum" ]; then
    got="$(version_of "$dest")"
    if [ -z "$got" ]; then emit agent-secrets-missing "1Password CLI $ver ($dest)" "dotfiles apply"
    elif [ "$got" != "$ver" ]; then emit agent-secrets-missing "1Password CLI $got, pin $ver ($dest)" "dotfiles apply"
    fi
  fi
  if have jq; then
    # shellcheck disable=SC2088 # literal ~ labels for humans
    [ -z "$(missing_from "$HOME/.claude/settings.json" "$REPO/lib/agent-secrets-claude.fragment.json")" ] ||
      emit agent-secrets-guard "~/.claude/settings.json op guard hook and deny rules" "dotfiles apply"
    if have codex; then
      # shellcheck disable=SC2088
      [ -z "$(missing_from "$HOME/.codex/hooks.json" "$REPO/lib/agent-secrets-codex.fragment.json")" ] ||
        emit agent-secrets-guard "~/.codex/hooks.json op guard hook" "dotfiles apply"
    fi
  fi
  token="$TOKEN_FILE"
  [ -n "$token" ] || token="$(as_setting tokenFile)" || token=""
  if [ -n "$token" ]; then
    problem="$(as_token_problem "$token")"
    [ -z "$problem" ] || emit agent-secrets-token "$token" "$problem (docs/agent-secrets.md)"
  fi
}

TOKEN_FILE=""
[ "${2:-}" != --token-file ] || TOKEN_FILE="${3:-}"
case "$MODE" in
  ensure) ensure ;;
  check) check; exit 0 ;;
  *) echo "usage: agent-secrets.sh ensure|check [--token-file FILE]" >&2; exit 2 ;;
esac
exit "$FAILED"
