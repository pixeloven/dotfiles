# Host bash on an image-based host whose tools live in the ubuntu-dev box (installTarget = distrobox):
# managed by chezmoi (~/Development/dotfiles). ~/.bashrc sources it from the one line inside its "dotfiles"
# marker block; the host and the box share that ~/.bashrc, and this file does nothing in the box.
# docs/workstation-apps.md, "Where things run": prompts and agents live in the box (R1, R3), and a host shell
# says it is one (R6).
#
# - The agent CLIs re-enter the box. claude, codex and herdr are vendor copies in the shared ~/.local/bin, so
#   the host could run them too: an agent without the box's tools, or a herdr server whose panes can't start
#   the box's zsh. Here each name runs the box's copy instead, through the box's zsh as a box tab would, so
#   the box's environment applies. The vendors' updaters rewrite ~/.local/bin, never this file. bin/drift reads
#   the dotfiles_box_names line.
# - The prompt starts with a yellow "host", so a host tab never passes for a box one.
# DOTFILES_CONTAINER_MARKER is a test seam.

[ -e "${DOTFILES_CONTAINER_MARKER:-/run/.containerenv}" ] && return 0

dotfiles_box=ubuntu-dev
# shellcheck disable=SC2034  # read by bin/drift
dotfiles_box_names='claude codex herdr'

# <name> [args...] : the box's <name>, in the box's interactive login zsh, in this folder
dotfiles_box_run() {
  # shellcheck disable=SC2016  # $0 and $@ belong to the box's zsh
  distrobox enter "$dotfiles_box" -- zsh -lic 'exec "$0" "$@"' "$@"
}
claude() { dotfiles_box_run claude "$@"; }
codex() { dotfiles_box_run codex "$@"; }
herdr() { dotfiles_box_run herdr "$@"; }

dotfiles_host_marker='\[\e[1;33m\]host\[\e[0m\] '
case $- in
  *i*) case "$PS1" in "$dotfiles_host_marker"*) ;; *) PS1="$dotfiles_host_marker${PS1:-\\$ }" ;; esac ;;
esac
