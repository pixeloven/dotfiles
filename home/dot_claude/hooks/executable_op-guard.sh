#!/usr/bin/env bash
# op-guard.sh: the agent-secrets PreToolUse hook for Claude Code and Codex (docs/agent-secrets.md). It reads the
# hook's JSON on stdin and blocks (exit 2, the reason on stderr) a tool call that would put a 1Password secret
# value into the session, or write to 1Password other than through agent-secret:
#
#   op read                                  op run --no-masking, and --reveal or --no-masking anywhere
#   setting or exporting OP_RUN_NO_MASKING, or OP_FORMAT=json (op's environment spellings of --no-masking and
#   --format json), other than OP_FORMAT=json as a prefix to an op command that prints no values
#   op item get with --fields, --otp or JSON  op document get, and op inject, without --out-file
#   op item create|edit|delete|move|share     op document create|edit|delete
#   reading the service account's token file (a Bash command naming it, or Claude Code's Read tool)
#
# Commands are split the way a shell would: on ; & | && || newlines, ( ) and $( ) and backticks, inside double
# quotes too; quoted text is one word, comments and here-document bodies are skipped, and sudo, env, xargs, eval,
# bash -c, op run --, agent-secret-run -- and the host wrappers (distrobox-host-exec, host-spawn, flatpak-spawn --host)
# are looked through. It is a guard rail against reveals by habit or
# mistake, not a sandbox: a command can always hide what it runs (a script file, a variable, another language).
# Exit 0 to allow, 2 to block. Test seam: AGENT_SECRETS_CONFIG (the settings, for the token file's path).
set -uo pipefail

block() { printf 'op-guard: blocked: %s\n' "$1" >&2; exit 2; }

# Shell text on stdin -> one line per word ("W<tab>word") and one "S" per command boundary.
tokenize() {
  awk '
    function flush() { if (has || tok != "") { gsub(/\n/, ";", tok); printf "W\t%s\n", tok }; tok = ""; has = 0 }
    function sep() { flush(); print "S" }
    BEGIN { RS = "\001" }
    {
      s = $0; n = length(s); tok = ""; has = 0; st = "N"; depth = 0; nh = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (st == "S") { if (c == "\047") st = "N"; else tok = tok c; continue }
        if (st == "D") {
          if (c == "\\") { i++; tok = tok substr(s, i, 1); continue }
          if (c == "\"") { st = "N"; continue }
          if (c == "$" && substr(s, i + 1, 1) == "(") { i++; sep(); stk[++depth] = "D"; st = "N"; continue }
          if (c == "`") { sep(); stk[++depth] = "DB"; st = "N"; continue }
          tok = tok c; continue
        }
        if (c == "\\") { i++; c = substr(s, i, 1); if (c != "\n") { tok = tok c; has = 1 }; continue }
        if (c == "\047") { st = "S"; has = 1; continue }
        if (c == "\"") { st = "D"; has = 1; continue }
        if (c == "#" && tok == "" && !has) { while (i < n && substr(s, i + 1, 1) != "\n") i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == "(") { i++; sep(); stk[++depth] = "N"; continue }
        if (c == "$" && substr(s, i + 1, 1) == "{") {
          j = index(substr(s, i), "}"); if (j == 0) j = n - i + 1
          tok = tok substr(s, i, j); i += j - 1; continue
        }
        if (c == "`") {
          sep()
          if (depth > 0 && stk[depth] == "DB") { depth--; st = "D" }
          else if (depth > 0 && stk[depth] == "B") depth--
          else stk[++depth] = "B"
          continue
        }
        if (c == "(") { sep(); stk[++depth] = "P"; continue }
        if (c == ")") {
          sep()
          if (depth > 0 && stk[depth] != "B" && stk[depth] != "DB") { if (stk[depth] == "D") st = "D"; depth-- }
          continue
        }
        if (c == "<" && substr(s, i + 1, 2) == "<<") { flush(); i += 2; continue }
        if (c == "<" && substr(s, i + 1, 1) == "<") {
          # a here-document: note its delimiter, and skip its body after this line
          flush(); i++; strip = 0
          if (substr(s, i + 1, 1) == "-") { strip = 1; i++ }
          while (i < n && (substr(s, i + 1, 1) == " " || substr(s, i + 1, 1) == "\t")) i++
          d = ""
          while (i < n) {
            c = substr(s, i + 1, 1)
            if (c ~ /[ \t\n;&|<>()]/) break
            if (c != "\047" && c != "\"" && c != "\\") d = d c
            i++
          }
          if (d != "") { hd[++nh] = d; hs[nh] = strip }
          continue
        }
        if (c == "\n") {
          sep()
          for (k = 1; k <= nh; k++) {
            while (i < n) {
              rest = substr(s, i + 1); e = index(rest, "\n")
              if (e == 0) { line = rest; e = length(rest) } else line = substr(rest, 1, e - 1)
              i += e
              if (hs[k]) sub(/^\t+/, "", line)
              if (line == hd[k]) break
            }
          }
          nh = 0
          continue
        }
        if (c == ";" || c == "&" || c == "|" || c == "{" || c == "}") { sep(); continue }
        if (c == "<" || c == ">" || c == " " || c == "\t") { flush(); continue }
        tok = tok c
      }
      sep()
    }'
}

NOMASK="--no-masking (or OP_RUN_NO_MASKING) prints secret values into this session. Use op run (or agent-secret-run) with masking on"
FORMATJSON="OP_FORMAT=json makes op item get print field values into this session. Leave op's output format at its default"
TOKEN_FILE=""
if command -v jq >/dev/null 2>&1; then
  TOKEN_FILE="$(jq -r '.tokenFile // empty' "${AGENT_SECRETS_CONFIG:-$HOME/.config/agent-secrets/config.json}" 2>/dev/null)" || TOKEN_FILE=""
fi

is_token_file() { # <word> : the word names the token file (as an absolute path, ~/..., $HOME/... or ${HOME}/...)
  local w="$1"
  [ -n "$TOKEN_FILE" ] || return 1
  # shellcheck disable=SC2088,SC2016 # the literal spellings a command uses, matched as text
  case "$w" in
    "~/"*) w="$HOME/${w#\~/}" ;;
    '$HOME/'*) w="$HOME/${w#\$HOME/}" ;;
    '${HOME}/'*) w="$HOME/${w#\$\{HOME\}/}" ;;
  esac
  [ "$w" = "$TOKEN_FILE" ]
}

check_text() { # <shell text> <depth> : prints the reason to block, or nothing
  local depth="$2" line r words=()
  [ "$depth" -le 4 ] || return 0
  while IFS= read -r line; do
    if [ "$line" = S ]; then
      if [ "${#words[@]}" -gt 0 ]; then
        r="$(check_words "$depth" "${words[@]}")"
        [ -z "$r" ] || { printf '%s\n' "$r"; return 0; }
      fi
      words=()
    else
      words+=("${line#W	}")
    fi
  done < <(printf '%s\n' "$1" | tokenize)
}

check_words() { # <depth> <word>... : one simple command
  local depth="$1" w base envjson="${envjson:-0}" setjson=0
  shift
  for w in "$@"; do
    if is_token_file "$w"; then
      case "${1##*/}" in chmod|ls|stat|test|\[) ;; *)
        echo "this command reads the agents' service account token file ($TOKEN_FILE). Use agent-secret or agent-secret-run, which read it for you"
        return ;;
      esac
    fi
  done
  while [ "$#" -gt 0 ]; do
    w="$1" base="${1##*/}"
    if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      case "$w" in
        OP_RUN_NO_MASKING=*) echo "$NOMASK"; return ;;
        OP_FORMAT=json|OP_FORMAT=JSON) envjson=1 setjson=1 ;;
      esac
      shift; continue
    fi
    case "$w" in if|then|else|elif|do|while|until|'!') shift; continue ;; esac
    case "$base" in
      sudo|doas|env|command|builtin|exec|nohup|nice|time|xargs|stdbuf|caffeinate|unbuffer|timeout)
        shift
        while [ "$#" -gt 0 ] && [[ "$1" == -* ]]; do
          case "$1" in -u|-g|-n|-C|-D|-p|-h|-r|-t|-U|-S|-I|-L|-P|-s|-k) shift ;; esac
          [ "$#" -gt 0 ] && shift
        done
        if [ "$base" = timeout ] && [ "$#" -gt 0 ]; then shift; fi
        continue ;;
      distrobox-host-exec|host-spawn|flatpak-spawn)
        # the wrappers that run a command on the host from a container or a Flatpak sandbox
        shift
        while [ "$#" -gt 0 ] && [[ "$1" == -* ]]; do
          w=""
          case "$1" in --env=*) w="${1#--env=}" ;; --env) w="${2:-}" ;; esac
          case "$w" in
            OP_RUN_NO_MASKING=*) echo "$NOMASK"; return ;;
            OP_FORMAT=json|OP_FORMAT=JSON) envjson=1 setjson=1 ;;
          esac
          case "$1" in
            --) shift; break ;;
            -cwd|--cwd|-env|--env|--unset-env|--directory|--forward-fd|--app-path|--usr-path|--sandbox-expose|--sandbox-expose-ro|--sandbox-expose-path|--sandbox-expose-path-ro|--sandbox-flag) shift ;;
          esac
          [ "$#" -gt 0 ] && shift
        done
        continue ;;
      bash|sh|zsh|dash|ksh|fish)
        shift
        while [ "$#" -gt 0 ] && [[ "$1" == -* ]]; do
          if [[ "$1" =~ ^-[A-Za-z]*c[A-Za-z]*$ ]]; then
            [ "$#" -lt 2 ] || check_text "$2" $((depth + 1))
            return
          fi
          shift
        done
        return ;;
      eval) shift; check_text "$*" $((depth + 1)); return ;;
      export|declare|typeset|readonly|local)
        for w in "$@"; do
          case "$w" in
            OP_RUN_NO_MASKING|OP_RUN_NO_MASKING=*) echo "$NOMASK"; return ;;
            OP_FORMAT|OP_FORMAT=json|OP_FORMAT=JSON) echo "$FORMATJSON"; return ;;
          esac
        done
        return ;;
      agent-secret-run)
        shift
        while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done
        [ "$#" -gt 0 ] && shift
        continue ;;
      op) shift; check_op "$depth" "$@"; return ;;
      *) return ;;
    esac
  done
  [ "$setjson" -eq 0 ] || echo "$FORMATJSON"
}

check_op() { # <depth> <op's arguments>...
  local depth="$1" a reveal=0 nomask=0 fields=0 json="${envjson:-0}" out=0 subs=() rest=()
  shift
  while [ "$#" -gt 0 ]; do
    a="$1"
    shift
    case "$a" in
      --) rest=("$@"); break ;;
      --reveal|--reveal=*) reveal=1 ;;
      --no-masking|--no-masking=*) nomask=1 ;;
      --fields|--fields=*|--field|--field=*|--otp|--otp=*) fields=1 ;;
      --format=json|--format=JSON) json=1 ;;
      --format) [ "${1:-}" != json ] && [ "${1:-}" != JSON ] || json=1; [ "$#" -eq 0 ] || shift ;;
      -o|--out-file) out=1; [ "$#" -eq 0 ] || shift ;;
      -o?*|--out-file=*) out=1 ;;
      --account|--config|--session|--encoding|--vault|--in-file|-i|--file-mode|--env-file|--environment|--categories|--tags|--title|--url|--category)
        [ "$#" -eq 0 ] || shift ;;
      -*) ;;
      *) subs+=("$a") ;;
    esac
  done
  local s1="${subs[0]:-}" s2="${subs[1]:-}"
  local write="agents write to 1Password only through agent-secret (generate, or store with the value piped in), which uses the agents' vault and prints only the new item's ID"
  if [ "$reveal" -eq 1 ]; then echo "--reveal prints secret values into this session. Refer to the secret as op://vault/item/field and resolve it with agent-secret-run"; return; fi
  if [ "$nomask" -eq 1 ]; then echo "$NOMASK"; return; fi
  case "$s1" in
    read) echo "op read prints a secret value into this session. Pass the op://vault/item/field reference to the command that needs it, through agent-secret-run -- <command>, or op inject -o <file>"; return ;;
    inject) [ "$out" -eq 1 ] || echo "op inject without --out-file prints the resolved secrets into this session. Write them to a file with -o <file> (mode 600), or use agent-secret-run"; return ;;
    item|items)
      case "$s2" in
        get) [ "$fields" -eq 0 ] && [ "$json" -eq 0 ] || echo "op item get with --fields, --otp or JSON output prints field values into this session. op item get without them shows the item with its secrets concealed; use op://vault/item/field references for the values" ;;
        create|edit|delete|move|share) echo "$write" ;;
      esac
      return ;;
    document|documents)
      case "$s2" in
        get) [ "$out" -eq 1 ] || echo "op document get prints the document into this session. Save it with --out-file <file> instead" ;;
        create|edit|delete) echo "$write" ;;
      esac
      return ;;
    run) [ "${#rest[@]}" -eq 0 ] || check_words "$depth" "${rest[@]}"; return ;;
  esac
}

input="$(cat)"
if ! command -v jq >/dev/null 2>&1 || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$input"; then
  # Without jq, or with input that isn't the hook's JSON, fall back to a plain search of the whole payload.
  if grep -Eq '(^|[^A-Za-z0-9_./-])op[[:space:]]+(read|inject)([[:space:]]|$)|--reveal|--no-masking|(^|[^A-Za-z0-9_])OP_RUN_NO_MASKING=|export[[:space:]]+OP_RUN_NO_MASKING' <<<"$input"; then
    block "this looks like a 1Password command that prints secret values (op read, op inject, --reveal or --no-masking)"
  fi
  exit 0
fi

tool="$(jq -r '.tool_name // empty' <<<"$input")"
case "$tool" in
  Bash|"")
    cmd="$(jq -r '.tool_input.command // empty | if type == "array" then join(" ") else tostring end' <<<"$input")"
    [ -n "$cmd" ] || exit 0
    reason="$(check_text "$cmd" 0)"
    [ -z "$reason" ] || block "$reason"
    ;;
  Read)
    file="$(jq -r '.tool_input.file_path // empty' <<<"$input")"
    if [ -n "$file" ] && is_token_file "$file"; then
      block "this is the agents' service account token file. Use agent-secret or agent-secret-run, which read it for you"
    fi
    ;;
esac
exit 0
