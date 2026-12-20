#!/usr/bin/env bash
# cli-upgrade: the daily job's program (docs/workstation-apps.md, "Agent CLI upgrades"). lib/workstation-apps.sh
# copies it to ~/.local/libexec/dotfiles/cli-upgrade on apply; it runs in the box, started
# by the host's dotfiles-cli-upgrade.service through distrobox-enter, and upgrades exactly the Homebrew packages
# named on its command line, as formula:<name> or cask:<name>. Homebrew's claude-code@latest and codex casks
# don't update themselves, so nothing else moves them.
# It skips the run, with exit 0, while another Homebrew process of the user is running (an install or the
# apply's brew bundle holds Homebrew's own locks and would make this run fail). It appends to
# ${XDG_STATE_HOME:-~/.local/state}/dotfiles/cli-upgrade.log and exits non-zero when an upgrade fails, so the
# unit shows as failed. Test seams: DOTFILES_CLI_UPGRADE_PROC (the process table; default /proc).
set -u
case "${XDG_STATE_HOME:-}" in /*) state="$XDG_STATE_HOME" ;; *) state="$HOME/.local/state" ;; esac
dir="$state/dotfiles"
log="$dir/cli-upgrade.log"
proc="${DOTFILES_CLI_UPGRADE_PROC:-/proc}"
mkdir -p "$dir" || { echo "cli-upgrade: cannot create $dir" >&2; exit 1; }
# Keeps one generation: a daily job that logs Homebrew's output would otherwise grow without bound.
if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 262144 ]; then mv -f "$log" "$log.1"; fi
note() { printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*" >> "$log"; }

formulae=() casks=()
for a in "$@"; do
  name="${a#*:}"
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._@+-]*$ ]] || { echo "cli-upgrade: bad package: $a" >&2; exit 2; }
  case "$a" in formula:*) formulae+=("$name") ;; cask:*) casks+=("$name") ;; *) echo "cli-upgrade: use formula:<name> or cask:<name>: $a" >&2; exit 2 ;; esac
done
[ "$#" -gt 0 ] || { echo "cli-upgrade: usage: cli-upgrade formula:<name> | cask:<name>..." >&2; exit 2; }

brew_busy() { # the pid of another Homebrew process of this user, if one runs: brew itself, its bash script or its ruby
  local d args pid
  for d in "$proc"/[0-9]*; do
    [ -O "$d" ] || continue
    pid="${d##*/}"; [ "$pid" != "$$" ] || continue
    args="$(tr '\0' '\n' < "$d/cmdline" 2>/dev/null | head -n 16)" || continue
    # argv[0] named brew, argv[1] a path to brew (`bash .../bin/brew ...`; `grep brew` isn't one), or its ruby
    # entry point anywhere in argv
    if awk 'NR == 1 || (NR == 2 && index($0, "/")) { n = split($0, p, "/"); if (p[n] == "brew") found = 1 } /\/brew\.rb$/ { found = 1 } END { exit !found }' <<<"$args"; then
      printf '%s' "$pid"; return 0
    fi
  done
  return 1
}

if pid="$(brew_busy)"; then note "skipped: another Homebrew process is running (pid $pid)"; exit 0; fi

brew="$(command -v brew || true)"
[ -n "$brew" ] || [ ! -x /home/linuxbrew/.linuxbrew/bin/brew ] || brew=/home/linuxbrew/.linuxbrew/bin/brew
[ -n "$brew" ] || { note "failed: Homebrew not found"; echo "cli-upgrade: Homebrew not found" >&2; exit 1; }
export HOMEBREW_NO_ENV_HINTS=1

rc=0
# The job maintains only the selected CLIs: Homebrew would otherwise also upgrade their installed dependents and
# clean up the whole prefix every 30 days.
export HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 HOMEBREW_NO_INSTALL_CLEANUP=1
upgrade() { # <formula|cask> <name>... : those already installed; dotfiles apply installs the missing ones
  local kind="$1" have=() n inv flags=()
  shift
  # One inventory per kind. A failed probe is logged and fails the run: it must not read as "nothing installed".
  inv="$("$brew" list "--$kind" 2>>"$log")" || { note "failed: brew list --$kind exited $?"; rc=1; return 0; }
  for n in "$@"; do
    # A cask's claude-code@latest channel is also met by the unversioned claude-code cask, which is then the one
    # to upgrade: its channel is never switched here (lib/workstation-apps.sh brew_installed does the same).
    if grep -qxF -- "$n" <<<"$inv"; then have+=("$n")
    elif [ "$kind" = cask ] && grep -qxF -- "${n%@*}" <<<"$inv"; then have+=("${n%@*}")
    else note "skipped $kind $n: not installed (dotfiles apply installs it)"; fi
  done
  [ "${#have[@]}" -gt 0 ] || return 0
  # --greedy: a cask that updates itself or tracks @latest is otherwise left out of an upgrade
  [ "$kind" != cask ] || flags=(--greedy)
  note "brew upgrade --$kind${flags[*]:+ ${flags[*]}} ${have[*]}"
  "$brew" upgrade "--$kind" ${flags[@]+"${flags[@]}"} "${have[@]}" >> "$log" 2>&1 || { note "failed: brew upgrade --$kind exited $?"; rc=1; }
}
note "start"
[ "${#formulae[@]}" -eq 0 ] || upgrade formula "${formulae[@]}"
[ "${#casks[@]}" -eq 0 ] || upgrade cask "${casks[@]}"
note "done (exit $rc)"
exit "$rc"
