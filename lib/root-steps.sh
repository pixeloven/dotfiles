# shellcheck shell=sh
# Root steps during an apply (sourced; POSIX sh). A step that needs root runs when it can: as root, with sudo that
# doesn't need a password, or with a terminal where a working sudo can ask for one. Otherwise, as when an agent runs
# dotfiles apply with no terminal, the step is skipped instead of failing the apply, and the command to run yourself is
# printed and added to $DOTFILES_ROOT_STEPS, which dotfiles apply lists in its summary (docs/workstation-apps.md,
# "Steps that need root").
root_ok() { # true when a root step can run here
  [ "$(id -u)" = 0 ] && return 0
  command -v sudo >/dev/null 2>&1 || return 1
  sudo -n true 2>/dev/null && return 0
  # sudo -V asks for no password, and fails when sudo can't run at all, such as when it isn't setuid root.
  [ -t 0 ] && sudo -V >/dev/null 2>&1
}
root_defer() { # <command> : a skipped root step; prints it and records it once for the apply's summary
  echo "dotfiles: skipped a step that needs root, which sudo can't give here without a password; run it yourself: $1" >&2
  [ -n "${DOTFILES_ROOT_STEPS:-}" ] || return 0
  grep -qxF -- "$1" "$DOTFILES_ROOT_STEPS" 2>/dev/null || printf '%s\n' "$1" >> "$DOTFILES_ROOT_STEPS"
}
