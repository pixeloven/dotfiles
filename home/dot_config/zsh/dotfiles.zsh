# zsh config — managed by chezmoi (~/Development/dotfiles). See CUSTOMIZE.md.
# Sourced from ~/.zshrc by the one line inside its "dotfiles" marker block; everything else in
# ~/.zshrc stays private. Load order matters: oh-my-zsh (runs compinit) → fzf-tab → fzf →
# zoxide → autosuggestions → syntax highlighting → starship. Each tool is skipped when absent.

# SHELL: the login shell's absolute path. distrobox bakes SHELL=<basename of the host's shell> into
# the box (SHELL=bash on a bash host) and corrects it only in /etc/profile.d, which zsh never reads
# on Ubuntu. herdr, like anything else that starts "$SHELL", then opened bash. Only a SHELL that
# isn't a runnable absolute path is replaced, from getent; macOS and plain hosts keep theirs.
if [[ $SHELL != /* || ! -x $SHELL ]] && (( $+commands[getent] )); then
  _dotfiles_shell=${$(getent passwd $USERNAME 2>/dev/null)##*:}
  [[ $_dotfiles_shell == /* && -x $_dotfiles_shell ]] && export SHELL=$_dotfiles_shell
  unset _dotfiles_shell
fi

# Homebrew: find it (Apple Silicon, Intel, Linux) and put it ahead of the system dirs, so its
# node/git/etc. win over the distro's; ~/.local/bin stays ahead of it. Image-based hosts
# (Bazzite/Silverblue, marked by /run/ostree-booted) keep brew last on purpose. On macOS
# `brew shellenv` already ran, so nothing moves. DOTFILES_OSTREE_MARKER is a test seam.
if [[ -z ${HOMEBREW_PREFIX:-} ]]; then
  for _p in /opt/homebrew /usr/local /home/linuxbrew/.linuxbrew $HOME/.linuxbrew; do
    [[ -x $_p/bin/brew ]] && { eval "$($_p/bin/brew shellenv)"; break; }
  done
  unset _p
fi
if [[ -n ${HOMEBREW_PREFIX:-} && $HOMEBREW_PREFIX != /usr/local ]]; then
  path=(${path:#$HOMEBREW_PREFIX/(bin|sbin)})
  _dotfiles_front=($HOMEBREW_PREFIX/bin $HOMEBREW_PREFIX/sbin)
  if [[ -e ${DOTFILES_OSTREE_MARKER:-/run/ostree-booted} ]]; then
    path+=($_dotfiles_front)
  else
    integer _i=${path[(i)(/usr/local/bin|/usr/bin|/bin|/usr/sbin|/sbin)]}
    if (( ${path[(Ie)$HOME/.local/bin]} > _i )); then
      path=(${path:#$HOME/.local/bin})
      _dotfiles_front=($HOME/.local/bin $_dotfiles_front)
    fi
    path[_i,_i-1]=($_dotfiles_front)
    unset _i
  fi
  unset _dotfiles_front
fi

# no-mistakes when tools install in a distrobox (installTarget = "distrobox", from chezmoi init, in
# dotfiles-target.zsh beside this file) and this shell is in the box: run its daemon in the box, not
# on the host. The box's `systemctl --user` is the host's (distrobox shares /run/user/$UID), so the
# managed service would install a host unit, and the daemon would run the pipeline with the host's
# tools. NM_TEST_START_DAEMON=1 is no-mistakes' escape hatch that skips the service manager and
# starts a detached daemon; there is no supported switch yet. NM_HOME keeps the existing state root,
# so the gate remotes and run history carry over. A launcher can drop those variables (Firstmate's
# workers keep only an allowlist), but not PATH: ~/.local/libexec/no-mistakes-box goes first on it,
# and its no-mistakes sets both for every call (RUNBOOK §9b). DOTFILES_CONTAINER_MARKER is a test seam.
# The same box shell also sets its own environment (docs/workstation-apps.md, "Where things run", R5).
# distrobox passes the host's environment in, and Bazzite's /etc/environment sets EDITOR=/usr/bin/msedit,
# which the box doesn't have: an EDITOR or VISUAL whose program doesn't run here is dropped, so git, crontab
# and the agents fall back to their own default. The host session's SSH agent socket is in the shared
# /run/user/$UID, but a box login doesn't export it: it is exported when SSH_AUTH_SOCK is empty.
_dotfiles_install_target=host
[[ -r ${${(%):-%x}:A:h}/dotfiles-target.zsh ]] && source "${${(%):-%x}:A:h}/dotfiles-target.zsh"
if [[ $_dotfiles_install_target == distrobox && -e ${DOTFILES_CONTAINER_MARKER:-/run/.containerenv} ]]; then
  export NM_TEST_START_DAEMON=1 NM_HOME=$HOME/.no-mistakes
  [[ -x $HOME/.local/libexec/no-mistakes-box/no-mistakes ]] &&
    path=($HOME/.local/libexec/no-mistakes-box ${path:#$HOME/.local/libexec/no-mistakes-box})
  for _dotfiles_v in EDITOR VISUAL; do
    _dotfiles_args=(${(z)${(P)_dotfiles_v}})
    _dotfiles_w=${(Q)_dotfiles_args[1]}
    [[ -n $_dotfiles_w ]] || continue
    if [[ $_dotfiles_w == */* ]]; then [[ -f $_dotfiles_w && -x $_dotfiles_w ]] && continue
    else (( $+commands[$_dotfiles_w] )) && continue; fi
    unset $_dotfiles_v
  done
  _dotfiles_sock=${XDG_RUNTIME_DIR:-/run/user/$UID}/gcr/ssh
  [[ -z ${SSH_AUTH_SOCK:-} && -S $_dotfiles_sock ]] && export SSH_AUTH_SOCK=$_dotfiles_sock
  unset _dotfiles_v _dotfiles_w _dotfiles_args _dotfiles_sock
fi
unset _dotfiles_install_target

# Herdr desktop in the box (Bazzite: ~/.local/libexec/herdr-box exists only there, docs/workstation-apps.md). Its
# herdr-core there runs hc with a private runtime dir, so hc keeps its core and terminals in the box instead of
# starting them as host systemd units. That folder goes first on the box's PATH: a box `hc` that finds no core starts
# one in the box too, never on the host. The core's terminals (panes and the agent menu's commands, which Herdr runs
# in an interactive zsh) inherit the private dir; they get the real one back here, with the Wayland display hc left
# out. DOTFILES_CONTAINER_MARKER is a test seam.
if [[ -x $HOME/.local/libexec/herdr-box/herdr-core && -e ${DOTFILES_CONTAINER_MARKER:-/run/.containerenv} ]]; then
  path=($HOME/.local/libexec/herdr-box ${path:#$HOME/.local/libexec/herdr-box})
  if [[ -n ${HERDR_BOX_RUNTIME_DIR:-} && $XDG_RUNTIME_DIR == $HERDR_BOX_RUNTIME_DIR/herdr-box ]]; then
    export XDG_RUNTIME_DIR=$HERDR_BOX_RUNTIME_DIR
    [[ -z ${WAYLAND_DISPLAY:-} && -n ${HERDR_BOX_WAYLAND_DISPLAY:-} ]] && export WAYLAND_DISPLAY=$HERDR_BOX_WAYLAND_DISPLAY
  fi
  unset HERDR_BOX_RUNTIME_DIR HERDR_BOX_WAYLAND_DISPLAY
fi

# Browser tool set (docs/browser.md): once its pinned install is in place, chrome-devtools-axi defaults to the
# agent lane: Chrome for Testing with its own profile, headless (axi's default), the pinned chrome-devtools-mcp
# instead of `npx chrome-devtools-mcp@latest`, a 30-minute bridge idle timeout and chrome-devtools-mcp's usage
# statistics off. Playwright CLI (and a Playwright MCP that a project turns on) gets Chromium on that same Chrome
# for Testing, so it never picks the installed Chrome. A value already set wins. Nothing here attaches to your
# own Chrome: `agent-browser personal` does that per command, where the settings file allows it.
_dotfiles_ab=${AGENT_BROWSER_HOME:-$HOME/.local/share/agent-browser}
if [[ -f $_dotfiles_ab/npm/node_modules/.bin/chrome-devtools-mcp ]]; then
  export CHROME_DEVTOOLS_AXI_MCP_PATH=${CHROME_DEVTOOLS_AXI_MCP_PATH:-$_dotfiles_ab/npm/node_modules/.bin/chrome-devtools-mcp}
  export CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=${CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS:-1800000}
  export CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS=${CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS:-1}
  _dotfiles_ab_exe=$_dotfiles_ab/chrome/current/chrome
  [[ $OSTYPE == darwin* ]] && _dotfiles_ab_exe="$_dotfiles_ab/chrome/current/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  if [[ -x $_dotfiles_ab_exe ]]; then
    export CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=${CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH:-${_dotfiles_ab_exe:A}}
    export CHROME_DEVTOOLS_AXI_USER_DATA_DIR=${CHROME_DEVTOOLS_AXI_USER_DATA_DIR:-$_dotfiles_ab/profile}
    export PLAYWRIGHT_MCP_BROWSER=${PLAYWRIGHT_MCP_BROWSER:-chromium}
    export PLAYWRIGHT_MCP_EXECUTABLE_PATH=${PLAYWRIGHT_MCP_EXECUTABLE_PATH:-${_dotfiles_ab_exe:A}}
  fi
  unset _dotfiles_ab_exe
fi
unset _dotfiles_ab

# Infinitary (docs/workstation-apps.md, "Infinitary"): diagnostics off when it starts from a shell, as its managed
# menu launcher does on Linux. A value already set wins.
export INFINITARY_TELEMETRY=${INFINITARY_TELEMETRY:-0}

# Drop-ins: every ~/.config/zsh/conf.d/*.zsh, in name order, so an extension (docs/extensions.md) or you can
# add shell config without editing this file. A non-interactive shell sources them here; an interactive
# one at the very end, after the prompt and plugins, so a drop-in can change anything set below.
if [[ ! -o interactive ]]; then
  for _dotfiles_f in ${${(%):-%x}:A:h}/conf.d/*.zsh(N); do source "$_dotfiles_f"; done
  unset _dotfiles_f
  return 0
fi

_dotfiles_brew="${HOMEBREW_PREFIX:-/opt/homebrew}"
_dotfiles_dir="${${(%):-%x}:A:h}"

# oh-my-zsh, trimmed: no theme, no plugins, no auto-update. It runs compinit.
if [[ -r "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]]; then
  export ZSH="$HOME/.oh-my-zsh"
  ZSH_THEME=""
  plugins=()
  zstyle ':omz:update' mode disabled
  source "$ZSH/oh-my-zsh.sh"
else
  autoload -Uz compinit && compinit
fi

# History: large, shared between sessions, no duplicates; a leading space keeps a command out.
HISTFILE=${HISTFILE:-$HOME/.zsh_history}
HISTSIZE=100000
SAVEHIST=100000
setopt extended_history share_history hist_ignore_all_dups hist_ignore_space hist_reduce_blanks hist_verify

# Completion: case-insensitive, coloured; fzf-tab draws the menu.
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
zstyle ':completion:*' menu no
zstyle ':completion:*:descriptions' format '[%d]'
zstyle ':completion:*:git-checkout:*' sort false

# fzf colours: Catppuccin Mocha (https://github.com/catppuccin/fzf). fd lists files and folders.
export FZF_DEFAULT_OPTS="\
--color=bg+:#313244,bg:#1e1e2e,spinner:#f5e0dc,hl:#f38ba8 \
--color=fg:#cdd6f4,header:#f38ba8,info:#cba6f7,pointer:#f5e0dc \
--color=marker:#b4befe,fg+:#cdd6f4,prompt:#cba6f7,hl+:#f38ba8 \
--color=selected-bg:#45475a,border:#6c7086,label:#cdd6f4"
if (( $+commands[fd] )); then
  export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
  export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
  export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
fi
export FZF_CTRL_T_OPTS="--preview 'bat --color=always --style=numbers --line-range=:200 {} 2>/dev/null'"
export FZF_ALT_C_OPTS="--preview 'eza --tree --level=2 --color=always --icons=auto {} 2>/dev/null'"

# fzf-tab: fuzzy Tab menu with previews, in the fzf colours above. Needs compinit first.
if [[ -r "$_dotfiles_brew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh" ]] && (( $+commands[fzf] )); then
  source "$_dotfiles_brew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh"
  zstyle ':fzf-tab:*' use-fzf-default-opts yes
  zstyle ':fzf-tab:*' switch-group '<' '>'
  zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always --icons=auto $realpath'
  zstyle ':fzf-tab:complete:__zoxide_z:*' fzf-preview 'eza -1 --color=always --icons=auto $realpath'
fi

# fzf: Ctrl+R history, Ctrl+T files, Alt+C folders.
(( $+commands[fzf] )) && source <(fzf --zsh)

# zoxide: z <part of a path> jumps there, zi picks interactively.
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"

# fnm: Node versions, switching on cd when a folder has .node-version or .nvmrc.
(( $+commands[fnm] )) && eval "$(fnm env --use-on-cd --shell zsh)"

# eza: ls with icons (JetBrainsMono Nerd Font), git status and tree.
if (( $+commands[eza] )); then
  alias ls='eza --icons=auto --group-directories-first'
  alias l='eza -l --git --icons=auto --group-directories-first'
  alias ll='eza -l --git --icons=auto --group-directories-first'
  alias la='eza -la --git --icons=auto --group-directories-first'
  alias lt='eza --tree --level=2 --icons=auto --git-ignore'
fi

# zsh-autosuggestions: grey ghost text from history, → accepts.
if [[ -r "$_dotfiles_brew/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]; then
  ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#6c7086'
  ZSH_AUTOSUGGEST_STRATEGY=(history completion)
  source "$_dotfiles_brew/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
fi

# zsh-syntax-highlighting with Catppuccin's theme; the theme goes first, the plugin last.
if [[ -r "$_dotfiles_brew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]]; then
  source "$_dotfiles_dir/catppuccin_mocha-zsh-syntax-highlighting.zsh"
  source "$_dotfiles_brew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
fi

# Starship prompt (~/.config/starship.toml). A ~/.zshrc from zsh's first-run helper (zsh-newuser-install,
# as on a fresh Ubuntu) loads a promptinit theme such as adam1, whose precmd hook redraws its own prompt
# before every command and hides Starship's: `prompt off` drops that theme and its hooks first.
if (( $+commands[starship] )); then
  (( $+functions[prompt] && $+prompt_themes )) && prompt off
  eval "$(starship init zsh)"
fi

# Drop-ins (above), last.
for _dotfiles_f in $_dotfiles_dir/conf.d/*.zsh(N); do source "$_dotfiles_f"; done

unset _dotfiles_brew _dotfiles_dir _dotfiles_f
