# shellcheck shell=bash
# Shared by agent-secret, agent-secret-run and lib/agent-secrets.sh (docs/agent-secrets.md): where the pinned
# 1Password CLI and the settings live, the token file check, and running op as the agent service account.
# Test seams: AGENT_SECRETS_CONFIG (the settings, default ~/.config/agent-secrets/config.json), AGENT_SECRETS_HOME
# (the install, default ~/.local/share/agent-secrets) and AGENT_SECRETS_OP (the op program).

as_config() { printf '%s\n' "${AGENT_SECRETS_CONFIG:-$HOME/.config/agent-secrets/config.json}"; }
as_home() { printf '%s\n' "${AGENT_SECRETS_HOME:-$HOME/.local/share/agent-secrets}"; }
as_op() { printf '%s\n' "${AGENT_SECRETS_OP:-$(as_home)/bin/op}"; }

as_setting() { # <key> : writeVault or tokenFile from the settings chezmoi writes, or nothing
  command -v jq >/dev/null 2>&1 || return 1
  jq -er --arg k "$1" '.[$k] | select(type == "string" and length > 0)' "$(as_config)" 2>/dev/null
}

as_mode_owner() { # <file> : its permission bits and owner uid, as "600 1000" (GNU stat, then BSD stat)
  stat -c '%a %u' "$1" 2>/dev/null || stat -f '%Lp %u' "$1" 2>/dev/null
}

as_token_problem() { # <file> : nothing when the token file is usable, else one sentence saying what is wrong
  local f="$1" mo mode owner
  [ -L "$f" ] && { echo "$f is a symlink; put the token file itself there"; return; }
  [ -e "$f" ] || { echo "no token file at $f; place the service account token there by hand, mode 600"; return; }
  [ -f "$f" ] || { echo "$f is not a regular file"; return; }
  mo="$(as_mode_owner "$f")" || { echo "could not read the mode of $f"; return; }
  read -r mode owner <<<"$mo"
  [ "$owner" = "$(id -u)" ] || { echo "$f belongs to another user; it must be yours, mode 600"; return; }
  case "$mode" in 600|400) ;; *) echo "$f has mode $mode, so others can read it; run chmod 600 $f"; return ;; esac
  [ -s "$f" ] || echo "$f is empty; place the service account token there"
}

as_run_op() { # <token file> <op arguments>... : op as the service account, with no other 1Password sign-in around it
  local f="$1" tok="" v op
  shift
  op="$(as_op)"
  [ -x "$op" ] || { echo "no pinned 1Password CLI at $op; run dotfiles apply" >&2; return 1; }
  IFS= read -r tok < "$f" || [ -n "$tok" ] || { echo "could not read the token from $f" >&2; return 1; }
  tok="${tok%$'\r'}"
  [ -n "$tok" ] || { echo "$f is empty; place the service account token there" >&2; return 1; }
  (
    # A Connect server or a signed-in account would win over the service account, and OP_RUN_NO_MASKING or
    # OP_FORMAT would print values; drop them for this op only.
    for v in $(compgen -e); do
      case "$v" in OP_SESSION_*|OP_CONNECT_HOST|OP_CONNECT_TOKEN|OP_ACCOUNT|OP_RUN_NO_MASKING|OP_FORMAT) unset "$v" ;; esac
    done
    OP_SERVICE_ACCOUNT_TOKEN="$tok"
    export OP_SERVICE_ACCOUNT_TOKEN
    exec "$op" "$@"
  )
}
