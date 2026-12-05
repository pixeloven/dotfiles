#!/usr/bin/env bash
# oh-my-zsh, installed once when ~/.oh-my-zsh is missing, at the commit pinned in lib/oh-my-zsh.txt.
# dotfiles.zsh loads it trimmed (no theme, no plugins, no auto-update) when it is there.
#
# Usage: oh-my-zsh.sh ensure
#   It does what oh-my-zsh's installer does with --unattended --keep-zshrc, but at a pinned commit: a
#   shallow git clone of that commit with the installer's git settings, so `omz update` still works. It
#   never writes ~/.zshrc and never changes the login shell. A ~/.oh-my-zsh that exists in any form is
#   left alone. The clone is built beside it and moved into place only once it checks out the pinned commit.
# Exit 0, or 1 when the install failed.
# Test seam: OH_MY_ZSH_REMOTE overrides the table's remote.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TABLE="$REPO/lib/oh-my-zsh.txt"
DEST="$HOME/.oh-my-zsh"

say() { echo "oh-my-zsh: $*" >&2; }
pin() { awk -v k="$1" '$1 == k { print $2; exit }' "$TABLE"; }

[ "${1:-}" = ensure ] || { echo "usage: oh-my-zsh.sh ensure" >&2; exit 2; }
[ -f "$TABLE" ] || { say "no $TABLE"; exit 1; }
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
  [ -r "$DEST/oh-my-zsh.sh" ] || say "$DEST exists but has no oh-my-zsh.sh; left alone (move it away and run dotfiles apply to reinstall)"
  exit 0
fi
command -v git >/dev/null 2>&1 || { say "git not found; skipping oh-my-zsh"; exit 1; }

remote="${OH_MY_ZSH_REMOTE:-$(pin remote)}"
commit="$(pin commit)"
case "$commit" in [0-9a-f]*) ;; *) say "no commit pinned in $TABLE"; exit 1 ;; esac
[ -n "$remote" ] || { say "no remote in $TABLE"; exit 1; }

stage="$(mktemp -d "$HOME/.oh-my-zsh.XXXXXX")" || exit 1
trap 'rm -rf "$stage"' EXIT
say "installing oh-my-zsh ${commit:0:12} in $DEST"
# The installer's own settings (tools/install.sh, setup_ohmyzsh), with the pinned commit for its branch tip.
if ! { git init --quiet "$stage" &&
  git -C "$stage" config core.eol lf &&
  git -C "$stage" config core.autocrlf false &&
  git -C "$stage" config fsck.zeroPaddedFilemode ignore &&
  git -C "$stage" config fetch.fsck.zeroPaddedFilemode ignore &&
  git -C "$stage" config receive.fsck.zeroPaddedFilemode ignore &&
  git -C "$stage" config oh-my-zsh.remote origin &&
  git -C "$stage" config oh-my-zsh.branch master &&
  git -C "$stage" remote add origin "$remote" &&
  git -C "$stage" fetch --quiet --depth=1 origin "$commit" &&
  git -C "$stage" checkout --quiet -b master FETCH_HEAD; } </dev/null; then
  say "could not fetch $remote at $commit; not installing it"; exit 1
fi
got="$(git -C "$stage" rev-parse HEAD 2>/dev/null)" || got=""
if [ "$got" != "$commit" ]; then
  say "the clone is at ${got:-nothing}, not the pinned $commit; not installing it"; exit 1
fi
[ -r "$stage/oh-my-zsh.sh" ] || { say "commit $commit has no oh-my-zsh.sh; not installing it"; exit 1; }
# Another apply may have put it there meanwhile: never replace one.
if [ -e "$DEST" ] || ! mv "$stage" "$DEST"; then say "could not move the clone to $DEST"; exit 1; fi
trap - EXIT
say "installed oh-my-zsh in $DEST; a new zsh loads it"
