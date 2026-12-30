#!/usr/bin/env bash
# DEPRECATED: gone in core v2.0.0 (docs/operator-home.md#deprecated); an extension carries it instead.
# A classic Operator home: a clone of pixeloven/operator at the commit pinned in lib/operator-home.txt,
# and the command that opens it, ~/.local/bin/operator. Needs git and jq.
#
# Usage: operator-home.sh <home>         set up <home> and the command
#        operator-home.sh check <home>   print drift rows (kind, target, action); writes nothing
# A missing <home> is cloned with the persona operator, the crew fence and the Herdr backend. An existing
# one is never written or pulled: its own data/ and state/ belong to the sessions that run in it.
# A folder with data/secondmates.md or .fm-secondmate-home is refused: starting an Operator there would
# reopen its secondmates, or take over one of them.
# The home is built beside <home> and moved into place only when every step passed, so a failed run
# leaves nothing and the next one starts again.
# Exit 0, or 1 when refused or failed (check: always 0).
# Test seam: OPERATOR_HOME_REMOTE overrides the table's remote.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TABLE="$REPO/lib/operator-home.txt"
LAUNCHER="$HOME/.local/bin/operator"
MARK="# Written by dotfiles (lib/operator-home.sh)"
PERSONA=operator

say() { echo "operator home: $*" >&2; }
pin() { awk -v k="$1" '$1 == k { print $2; exit }' "$TABLE"; }
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

refusal() { # why $home can't be this Operator's home, or nothing
  if [ -e "$home/data/secondmates.md" ]; then
    echo "it holds data/secondmates.md, so it is an Operator with secondmates"
  elif [ -e "$home/.fm-secondmate-home" ]; then
    echo "it is a secondmate home"
  elif [ -e "$home" ] && [ ! -x "$home/bin/po-theme.sh" ]; then
    echo "it exists and is not an Operator checkout"
  fi
}

launcher() {
  cat <<LAUNCHER
#!/bin/sh
$MARK; the next run replaces edits.
# Opens Claude Code in one Operator home. Clones of one repository share a treehouse pool, so this Operator
# gets its own root and never takes a work folder another one uses.
home=$(quote "$home")
[ -d "\$home" ] || { echo "operator: no home at \$home; run dotfiles apply" >&2; exit 1; }
# A caller's Firstmate variables would point this session at another home.
unset FM_HOME FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_PROJECTS_OVERRIDE FM_CONFIG_OVERRIDE FM_BACKEND FM_TASK_ID
export TREEHOUSE_ROOT="\$HOME/.treehouse-operator"
cd "\$home" || exit 1
exec claude "\$@"
LAUNCHER
}

foreign_launcher() { # a file at the command's path that this script did not write
  { [ -e "$LAUNCHER" ] || [ -L "$LAUNCHER" ]; } && ! grep -qF "$MARK" "$LAUNCHER" 2>/dev/null
}

launcher_current() { [ -x "$LAUNCHER" ] && [ "$(cat "$LAUNCHER")" = "$(launcher)" ]; }

create() {
  local remote commit stage
  if ! command -v git >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then say "git and jq are needed; not set up"; return 1; fi
  remote="${OPERATOR_HOME_REMOTE:-$(pin remote)}"
  commit="$(pin commit)"
  [ -n "$remote" ] && [ -n "$commit" ] || { say "no remote and commit in $TABLE"; return 1; }
  mkdir -p "$(dirname "$home")" && stage="$(mktemp -d "$(dirname "$home")/.operator-home.XXXXXX")" || return 1
  # shellcheck disable=SC2064  # expand now: stage is local
  trap "rm -rf $(quote "$stage")" EXIT
  say "cloning $remote at ${commit:0:12} into $home"
  GIT_TERMINAL_PROMPT=0 git clone --quiet "$remote" "$stage/home" </dev/null || { say "could not clone $remote"; return 1; }
  git -C "$stage/home" checkout --quiet -B main "$commit" || { say "$remote has no commit $commit"; return 1; }
  ( # The fork's scripts follow these, and a caller's Operator session sets them to its own home.
    unset FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE
    export FM_HOME="$stage/home"
    "$FM_HOME/bin/po-theme.sh" validate "$PERSONA" &&
      mkdir -p "$FM_HOME/config" &&
      echo "$PERSONA" > "$FM_HOME/config/po-theme" &&
      "$FM_HOME/bin/po-theme.sh" apply &&
      "$FM_HOME/bin/po-theme.sh" verify &&
      "$FM_HOME/bin/po-crew.sh" fence "$FM_HOME" &&
      echo herdr > "$FM_HOME/config/backend"
  ) 2>&1 | sed "s|$stage/home|$home|g" >&2 || { say "the home's own setup failed; nothing was installed"; return 1; }
  # Another run may have made it meanwhile: mv would nest the clone inside.
  if [ -e "$home" ] || ! mv "$stage/home" "$home"; then say "could not move the clone to $home"; return 1; fi
  say "set up $home"
}

install_launcher() {
  launcher_current && return 0
  if foreign_launcher; then say "$LAUNCHER is not this script's; move it away and run this again"; return 1; fi
  if ! { mkdir -p "$(dirname "$LAUNCHER")" && launcher > "$LAUNCHER" && chmod +x "$LAUNCHER"; }; then say "could not write $LAUNCHER"; return 1; fi
  say "installed $LAUNCHER"
}

row() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }

check() {
  local why have setup
  why="$(refusal)"
  if [ -n "$why" ]; then
    row operator-refused "$home" "set operatorHome to a new folder: $why"
    return 0
  fi
  setup="$(printf '%q %q' "$REPO/lib/operator-home.sh" "$home")"
  if [ ! -e "$home" ]; then
    row operator-missing "$home" "$setup"
  else
    have="$(head -n 1 "$home/config/po-theme" 2>/dev/null | tr -d '[:space:]')"
    [ "$have" = "$PERSONA" ] ||
      row operator-persona "$home/config/po-theme" "$(printf 'echo %s > %q && FM_HOME=%q %q apply' "$PERSONA" "$home/config/po-theme" "$home" "$home/bin/po-theme.sh")"
  fi
  if foreign_launcher; then
    row operator-launcher "$LAUNCHER" "move it away, then $setup"
  elif ! launcher_current; then
    row operator-launcher "$LAUNCHER" "$setup"
  fi
}

mode=ensure
if [ "${1:-}" = check ]; then mode=check; shift; fi
[ $# -eq 1 ] && [ -n "$1" ] || { echo "usage: operator-home.sh [check] <home>" >&2; exit 2; }
home="${1%/}"
# shellcheck disable=SC2088  # matching a literal ~, not expanding one
case "$home" in "~") home="$HOME" ;; "~/"*) home="$HOME/${home#"~/"}" ;; esac
case "$home" in /*) ;; *) say "$1 is not an absolute or ~/ path"; exit 1 ;; esac

if [ "$mode" = check ]; then check; exit 0; fi
why="$(refusal)"
[ -z "$why" ] || { say "refusing $home: $why"; exit 1; }
[ -e "$home" ] || create || exit 1
install_launcher || exit 1
