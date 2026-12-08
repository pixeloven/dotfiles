#!/usr/bin/env bats
# The agent-tooling tool set (docs/agent-dev.md): lib/agent-dev.sh (install and drift check) and its apply script.
# Nothing touches the machine's own tools: the releases are fake archives served from a file:// URL, fnm and
# npm are stubs that keep their "globals" under $TMP, and HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/agent-dev-XXXXXXXX")"
  export HOME="$TMP/home" AGENT_DEV_OS=linux AGENT_DEV_ARCH=x86_64 AGENT_DEV_RELEASE_URL="file://$TMP/srv"
  mkdir -p "$HOME" "$TMP/bin" "$TMP/repo/lib"
  cp "$REPO/lib/agent-dev.sh" "$TMP/repo/lib/"
  # fnm runs its command (the stub npm) as if under the default Node; FNM_NO_DEFAULT makes it fail like
  # an fnm with no Node installed. npm keeps its globals in $TMP/npm-root and logs each call.
  cat > "$TMP/bin/fnm" <<'STUB'
#!/bin/sh
[ -z "$FNM_NO_DEFAULT" ] || { echo "error: no default version" >&2; exit 1; }
[ "$1 $2" = "exec --using=default" ] || exit 2
shift 2
exec "$@"
STUB
  cat > "$TMP/bin/npm" <<'STUB'
#!/bin/sh
echo "npm $*" >> "$HOME/npm-calls"
root="$(dirname "$HOME")/npm-root"
case "$1" in
  root) echo "$root" ;;
  install) for a in "$@"; do
      case "$a" in -*|install) ;; *@*) mkdir -p "$root/${a%@*}"; printf '{"version":"%s"}\n' "${a##*@}" > "$root/${a%@*}/package.json" ;; esac
    done ;;
esac
STUB
  chmod +x "$TMP/bin/fnm" "$TMP/bin/npm"
  # The throwaway ~/.local/bin comes before the machine's own, so a real no-mistakes or treehouse never shows.
  export PATH="$TMP/bin:$HOME/.local/bin:$PATH"
  unset FNM_NO_DEFAULT
}

teardown() { rm -rf "$TMP"; }

sum() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }

# release <name> <version> [<sha256>] : a fake release archive for linux-amd64 whose program prints its version,
# and the table lines that pin it (to the archive's own sum unless one is given)
release() {
  local d="$TMP/srv/vendor/$1/releases/download/v$2" a="$1-v$2-linux-amd64.tar.gz" dir=.local/bin
  [ "$1" != no-mistakes ] || dir=.no-mistakes/bin
  mkdir -p "$d" "$TMP/pkg"
  printf '#!/bin/sh\necho "%s version v%s (abc123)"\n' "$1" "$2" > "$TMP/pkg/$1"
  chmod +x "$TMP/pkg/$1"
  tar -czf "$d/$a" -C "$TMP/pkg" "$1"
  printf 'release %s %s vendor/%s %s\nsha256 %s linux-x86_64 %s\n' "$1" "$2" "$1" "$dir" "$1" "${3:-$(sum "$d/$a")}" >> "$TMP/repo/lib/agent-dev.txt"
}

npm_pin() { printf 'npm %s %s\n' "$1" "$2" >> "$TMP/repo/lib/agent-dev.txt"; }
npm_have() { mkdir -p "$TMP/npm-root/$1"; printf '{"version":"%s"}\n' "$2" > "$TMP/npm-root/$1/package.json"; }
copy() { mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\necho "v%s"\n' "$2" > "$1"; chmod +x "$1"; } # <path> <version>

# --- the committed pins ---

@test "the committed table pins each release for all four platforms, and versions as x.y.z" {
  local t="$REPO/lib/agent-dev.txt" n p
  for n in $(awk '$1 == "release" { print $2 }' "$t"); do
    for p in linux-x86_64 linux-arm64 darwin-x86_64 darwin-arm64; do
      awk -v n="$n" -v p="$p" '$1 == "sha256" && $2 == n && $3 == p && $4 ~ /^[0-9a-f]{64}$/ { f = 1 } END { exit !f }' "$t" || { echo "$n $p"; false; }
    done
  done
  [ "$(awk '$1 == "release" { print $2 }' "$t" | paste -sd ' ' -)" = "no-mistakes treehouse" ]
  [ "$(awk '$1 == "npm" { print $2 }' "$t" | paste -sd ' ' -)" = "gh-axi tasks-axi quota-axi lavish-axi" ]
  ! awk '$1 == "release" || $1 == "npm" { print $3 }' "$t" | grep -vE '^[0-9]+\.[0-9]+\.[0-9]+$' || false
}

# --- ensure ---

@test "named tools: ensure and check touch only those, and skip fnm when no npm tool is named" {
  release no-mistakes 1.2.3
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.0
  npm_pin tasks-axi 0.2.0
  export FNM_NO_DEFAULT=1
  run "$TMP/repo/lib/agent-dev.sh" ensure treehouse
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -x "$HOME/.local/bin/treehouse" ]
  [ ! -e "$HOME/.no-mistakes" ]
  [[ "$output" != *fnm* ]] || false
  unset FNM_NO_DEFAULT
  run "$TMP/repo/lib/agent-dev.sh" ensure treehouse tasks-axi
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'npm install -g --ignore-scripts --no-audit --no-fund --no-update-notifier --loglevel=error tasks-axi@0.2.0' "$HOME/npm-calls"
  run "$TMP/repo/lib/agent-dev.sh" check treehouse tasks-axi
  [ -z "$output" ]
  run "$TMP/repo/lib/agent-dev.sh" check
  [[ "$output" == *$'agent-dev-missing\tno-mistakes '* ]] || false
  [[ "$output" == *$'agent-dev-missing\tgh-axi '* ]] || false
  [[ "$output" != *treehouse* ]] || false
}

@test "ensure installs each release at its pin where its installer puts it, and the npm tools" {
  release no-mistakes 1.2.3
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.0
  npm_pin tasks-axi 0.2.0
  run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$("$HOME/.no-mistakes/bin/no-mistakes" --version)" = "no-mistakes version v1.2.3 (abc123)" ]
  [ "$(readlink "$HOME/.local/bin/no-mistakes")" = "$HOME/.no-mistakes/bin/no-mistakes" ]
  [ -f "$HOME/.local/bin/treehouse" ] && [ ! -L "$HOME/.local/bin/treehouse" ]
  [ "$("$HOME/.local/bin/treehouse" --version)" = "treehouse version v4.5.6 (abc123)" ]
  grep -qx 'npm install -g --ignore-scripts --no-audit --no-fund --no-update-notifier --loglevel=error gh-axi@0.1.0 tasks-axi@0.2.0' "$HOME/npm-calls"
  # A second run finds everything at its pin: no download, no npm install.
  rm -rf "$TMP/srv" "$HOME/npm-calls"
  run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 0 ] && [ -z "$output" ]
  ! grep -q install "$HOME/npm-calls" 2>/dev/null || false
  run "$TMP/repo/lib/agent-dev.sh" check
  [ -z "$output" ]
}

@test "ensure replaces an older copy and leaves a newer one" {
  release no-mistakes 1.2.3
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.5
  npm_pin quota-axi 0.3.0
  copy "$HOME/.no-mistakes/bin/no-mistakes" 1.2.0
  copy "$HOME/.local/bin/treehouse" 4.6.0
  npm_have gh-axi 0.1.4
  npm_have quota-axi 0.3.1
  run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$("$HOME/.no-mistakes/bin/no-mistakes" --version)" = "no-mistakes version v1.2.3 (abc123)" ]
  [[ "$output" == *"no-mistakes daemon restart"* ]] || false
  [ "$("$HOME/.local/bin/treehouse" --version)" = "v4.6.0" ]
  [[ "$output" == *"treehouse is 4.6.0, newer than the pin 4.5.6; left alone"* ]] || false
  grep -q ' gh-axi@0.1.5$' "$HOME/npm-calls"
  ! grep -q quota-axi "$HOME/npm-calls" || false
  [[ "$output" == *"quota-axi is 0.3.1, newer than the pin 0.3.0; left alone"* ]] || false
}

@test "ensure refuses an archive whose sha256 doesn't match the pin" {
  release treehouse 4.5.6 0000000000000000000000000000000000000000000000000000000000000000
  run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed its sha256 check"* ]] || false
  [ ! -e "$HOME/.local/bin/treehouse" ]
}

@test "ensure leaves another copy's ~/.local/bin name and a linked program alone" {
  release no-mistakes 1.2.3
  release treehouse 4.5.6
  copy "$HOME/.local/bin/no-mistakes" 0.9.0
  mkdir -p "$TMP/elsewhere"
  copy "$TMP/elsewhere/treehouse" 4.0.0
  ln -s "$TMP/elsewhere/treehouse" "$HOME/.local/bin/treehouse"
  run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -x "$HOME/.no-mistakes/bin/no-mistakes" ]
  [ "$("$HOME/.local/bin/no-mistakes" --version)" = "v0.9.0" ]
  [[ "$output" == *"$HOME/.local/bin/no-mistakes is another copy; left alone"* ]] || false
  [ "$(readlink "$HOME/.local/bin/treehouse")" = "$TMP/elsewhere/treehouse" ]
  [[ "$output" == *"is a link to $TMP/elsewhere/treehouse"* ]] || false
}

@test "ensure skips a platform with no pinned build, and the npm tools without fnm's default Node" {
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.0
  export FNM_NO_DEFAULT=1
  AGENT_DEV_OS=darwin run "$TMP/repo/lib/agent-dev.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"no treehouse 4.5.6 build is pinned for darwin-x86_64"* ]] || false
  [[ "$output" == *"fnm has no default Node"* ]] || false
  [ ! -e "$HOME/.local/bin/treehouse" ] && [ ! -e "$HOME/npm-calls" ]
}

# --- check ---

@test "check reports missing, behind and ahead, and a copy ahead of the pinned one on PATH" {
  release no-mistakes 1.2.3
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.5
  npm_pin tasks-axi 0.2.0
  npm_pin lavish-axi 0.4.0
  copy "$HOME/.local/bin/treehouse" 4.5.0
  npm_have gh-axi 0.1.6
  npm_have tasks-axi 0.1.9
  run "$TMP/repo/lib/agent-dev.sh" check
  [ "$status" -eq 0 ]
  [[ "$output" == *$'agent-dev-missing\tno-mistakes 1.2.3 ('"$HOME"$'/.no-mistakes/bin/no-mistakes)\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-dev-behind\ttreehouse 4.5.0, pin 4.5.6 ('"$HOME"$'/.local/bin/treehouse)\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-dev-ahead\tgh-axi 0.1.6, pin 0.1.5 (npm -g)\tbump it in lib/agent-dev.txt, or leave it'* ]] || false
  [[ "$output" == *$'agent-dev-behind\ttasks-axi 0.1.9, pin 0.2.0 (npm -g)\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-dev-missing\tlavish-axi 0.4.0 (npm -g)\tdotfiles apply'* ]] || false
  # A treehouse earlier on PATH than the pinned one
  copy "$HOME/.local/bin/treehouse" 4.5.6
  copy "$TMP/bin/treehouse" 4.5.6
  run "$TMP/repo/lib/agent-dev.sh" check
  [[ "$output" == *$'agent-dev-shadowed\t'"$TMP/bin/treehouse"$'\tremove that copy'* ]] || false
  [[ "$output" != *"treehouse 4.5"* ]] || false
}

@test "check looks past the box's no-mistakes wrapper on PATH, not past a copy behind it" {
  release no-mistakes 1.2.3
  run "$TMP/repo/lib/agent-dev.sh" ensure no-mistakes
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # In the Bazzite box, zsh puts the wrapper first on PATH; it runs the next no-mistakes (RUNBOOK §9b).
  copy "$HOME/.local/libexec/no-mistakes-box/no-mistakes" 0.0.1
  PATH="$HOME/.local/libexec/no-mistakes-box:$PATH" run "$TMP/repo/lib/agent-dev.sh" check no-mistakes
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  copy "$TMP/bin/no-mistakes" 1.2.3
  PATH="$HOME/.local/libexec/no-mistakes-box:$PATH" run "$TMP/repo/lib/agent-dev.sh" check no-mistakes
  [ "$output" = $'agent-dev-shadowed\t'"$TMP/bin/no-mistakes"$'\tremove that copy so the pinned '"$HOME"'/.no-mistakes/bin/no-mistakes runs' ]
}

@test "check never downloads or installs" {
  release treehouse 4.5.6
  npm_pin gh-axi 0.1.0
  run "$TMP/repo/lib/agent-dev.sh" check
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/bin/treehouse" ]
  ! grep -q install "$HOME/npm-calls" 2>/dev/null || false
}

# --- the apply script and the toolsets command ---

@test "the apply script runs only with the agent-tooling set on, and only in the box for a distrobox target" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  local t="$REPO/home/.chezmoiscripts/run_after_64-agent-dev.sh.tmpl" out all
  render_step() { chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "$1" < "$t"; }
  all="'no-mistakes' 'treehouse' 'gh-axi' 'tasks-axi' 'quota-axi' 'lavish-axi'"
  [ -z "$(render_step '{"toolsets":["browser-automation"]}')" ]
  [ -z "$(render_step '{"opsTools":false}')" ]
  out="$(render_step '{"toolsets":["agent-tooling"],"installTarget":"host"}')"
  [[ "$out" == *"lib/agent-dev.sh\" ensure $all"* ]] || false
  [[ "$out" != *containerenv* ]] || false
  [ -n "$(render_step '{"opsTools":true}')" ]
  # The old name agent-dev still turns it on.
  [ "$(render_step '{"toolsets":["agent-dev"],"installTarget":"host"}')" = "$out" ]
  # toolsetsExclude leaves single tools out; with all of them out, the script is empty.
  [[ "$(render_step '{"toolsets":["agent-tooling"],"toolsetsExclude":["treehouse","gh-axi"]}')" == *"ensure 'no-mistakes' 'tasks-axi' 'quota-axi' 'lavish-axi'"* ]] || false
  [ -z "$(render_step '{"toolsets":["agent-tooling"],"toolsetsExclude":["no-mistakes","treehouse","gh-axi","tasks-axi","quota-axi","lavish-axi"]}')" ]
  render_step '{"toolsets":["agent-tooling"],"installTarget":"distrobox"}' > "$TMP/step.sh"
  DOTFILES_CONTAINER_MARKER="$TMP/no-box" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the agent-tooling tool set installs in the box"* ]] || false
  ! command -v shellcheck >/dev/null || shellcheck "$TMP/step.sh"
}

@test "the agent-tooling set's tools are the tools lib/agent-dev.txt pins" {
  [ "$(awk -F '|' '$1 ~ /^tool/ && $2 ~ / agent-tooling / { gsub(/ /, "", $3); print $3 }' "$REPO/lib/toolsets.txt" | paste -sd ' ' -)" = \
    "$(awk '$1 == "release" || $1 == "npm" { print $2 }' "$REPO/lib/agent-dev.txt" | paste -sd ' ' -)" ]
}

@test "toolsets lists the agent-tooling tools as having no Homebrew packages" {
  TOOLSETS_REPO="$REPO" TOOLSETS_OS=linux run "$REPO/home/dot_local/libexec/dotfiles/executable_toolsets" list
  [[ "$output" == *"agent-tooling      Command-line tools for agent development work (group of 6)"* ]] || false
  [[ "$output" == *"  no-mistakes      "*"[no Homebrew packages; docs: docs/agent-dev.md]"* ]] || false
}
