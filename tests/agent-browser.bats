#!/usr/bin/env bats
# The browser-automation tool set (docs/browser.md): lib/agent-browser.sh (install and drift check), the agent-browser
# lane helper, the dotfiles.zsh defaults and the apply script. Nothing touches a real browser: stub npm and
# chrome-devtools-axi print what they were given, Chrome for Testing is a fake zip served from a file:// URL,
# and HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."
AB="$REPO/home/dot_local/bin/executable_agent-browser"

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/agent-browser-XXXXXXXX")"
  export HOME="$TMP/home" AGENT_BROWSER_OS=linux AGENT_BROWSER_ARCH=x86_64
  unset AGENT_BROWSER_HOME XDG_CONFIG_HOME CHROME_CONFIG_HOME CHROME_DEVTOOLS_AXI_SESSION CHROME_DEVTOOLS_AXI_BROWSER_URL \
    CHROME_DEVTOOLS_AXI_AUTO_CONNECT CHROME_DEVTOOLS_AXI_USER_DATA_DIR CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH \
    CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS CHROME_DEVTOOLS_AXI_MCP_PATH CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS \
    PLAYWRIGHT_MCP_BROWSER PLAYWRIGHT_MCP_EXECUTABLE_PATH PLAYWRIGHT_MCP_CDP_ENDPOINT AGENT_BROWSER_CHROME_DIR
  mkdir -p "$HOME" "$TMP/bin"
  H="$HOME/.local/share/agent-browser"
  PIDS=()
}

teardown() {
  local p
  for p in ${PIDS[@]+"${PIDS[@]}"}; do kill "$p" 2>/dev/null || true; done
  rm -rf "$TMP"
}

# A copy of the repo's lib with its own Chrome for Testing pin: the sha256 of a fake zip served from $TMP/srv.
fake_repo() {
  local zipdir="$TMP/zip/chrome-linux64" sum
  mkdir -p "$TMP/repo/lib" "$zipdir" "$TMP/srv/1.2.3/linux64"
  cp -R "$REPO/lib/agent-browser" "$REPO/lib/agent-browser.sh" "$TMP/repo/lib/"
  printf '#!/bin/sh\necho "Google Chrome for Testing 1.2.3"\n' > "$zipdir/chrome"
  chmod +x "$zipdir/chrome"
  (cd "$TMP/zip" && zip -qr "$TMP/srv/1.2.3/linux64/chrome-linux64.zip" chrome-linux64)
  sum="$(if command -v sha256sum >/dev/null; then sha256sum "$TMP/srv/1.2.3/linux64/chrome-linux64.zip"; else shasum -a 256 "$TMP/srv/1.2.3/linux64/chrome-linux64.zip"; fi | awk '{ print $1 }')"
  printf 'version 1.2.3\nlinux-x86_64 linux64 %s\n' "${1:-$sum}" > "$TMP/repo/lib/agent-browser.txt"
  export AGENT_BROWSER_CFT_URL="file://$TMP/srv"
  # npm: `npm ci` lays out the three tools' bins, and logs each call
  cat > "$TMP/bin/npm" <<'STUB'
#!/bin/sh
echo "npm $*" >> "$HOME/npm-calls"
mkdir -p node_modules/.bin
for b in chrome-devtools-axi chrome-devtools-mcp playwright-cli; do printf '#!/bin/sh\n' > "node_modules/.bin/$b"; chmod +x "node_modules/.bin/$b"; done
STUB
  chmod +x "$TMP/bin/npm"
  export PATH="$TMP/bin:$PATH"
}

# An installed tool set under $H: stub chrome-devtools-axi and playwright-cli print their env and args.
fake_install() {
  local d="$H/npm/node_modules/.bin" v
  mkdir -p "$d" "$H/chrome/1.2.3/chrome-linux64" "$H/profile"
  for v in chrome-devtools-axi playwright-cli; do
    cat > "$d/$v" <<STUB
#!/bin/sh
echo "$v \$*"
env | grep -E '^(CHROME_DEVTOOLS_|PLAYWRIGHT_MCP_)' | LC_ALL=C sort
STUB
    chmod +x "$d/$v"
  done
  : > "$d/chrome-devtools-mcp"
  printf '#!/bin/sh\n' > "$H/chrome/1.2.3/chrome-linux64/chrome"
  chmod +x "$H/chrome/1.2.3/chrome-linux64/chrome"
  # the macOS layout too, for dotfiles.zsh, which picks its path from the OS it runs on
  mkdir -p "$H/chrome/1.2.3/chrome-linux64/Google Chrome for Testing.app/Contents/MacOS"
  printf '#!/bin/sh\n' > "$H/chrome/1.2.3/chrome-linux64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  chmod +x "$H/chrome/1.2.3/chrome-linux64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
  ln -s 1.2.3/chrome-linux64 "$H/chrome/current"
  CHROME="$(cd -P "$H/chrome/current" && pwd)/chrome"
}

# Whether agent-browser can read a process's environment here (/proc on Linux, ps eww elsewhere).
env_visible() { [ -r "/proc/$$/environ" ] || ps eww -o command= -p "$$" 2>/dev/null | grep -q 'PATH='; }

# A stand-in bridge for a session: a process with the given environment, recorded in its pid file.
fake_bridge() { # <session> [VAR=value...]
  local s="$1" dir="$HOME/.chrome-devtools-axi"
  shift
  [ "$s" = default ] || dir="$dir/sessions/$s"
  mkdir -p "$dir"
  env "$@" sleep 300 &
  PIDS+=("$!")
  printf '{"pid":%s,"port":1}\n' "$!" > "$dir/bridge.pid"
  sleep 0.2
}

listen() { # a TCP listener on a free loopback port: sets PORT and LISTENER
  python3 -c 'import socket,sys,time
s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(5); print(s.getsockname()[1]); sys.stdout.flush(); time.sleep(300)' > "$TMP/port" &
  LISTENER="$!"
  PIDS+=("$LISTENER")
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$TMP/port" ] && break; sleep 0.2; done
  PORT="$(cat "$TMP/port")"
}

# --- lib/agent-browser.sh ---

@test "the pins: three npm tools at exact versions, no install scripts, Chrome for Testing for four platforms" {
  local pkg="$REPO/lib/agent-browser/package.json" lock="$REPO/lib/agent-browser/package-lock.json"
  [ "$(jq -r '.dependencies | keys | sort | join(" ")' "$pkg")" = "@playwright/cli chrome-devtools-axi chrome-devtools-mcp" ]
  [ "$(jq '[.dependencies[] | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$") | not)] | length' "$pkg")" -eq 0 ]
  [ "$(jq -n --slurpfile p "$pkg" --slurpfile lock "$lock" '[$p[0].dependencies | to_entries[] | select(.value != $lock[0].packages["node_modules/" + .key].version)] | length')" -eq 0 ]
  [ "$(jq '[.packages[] | select(.hasInstallScript)] | length' "$lock")" -eq 0 ]
  [ "$(jq '[.packages | to_entries[] | select(.key != "" and (.value.integrity | not))] | length' "$lock")" -eq 0 ]
  [[ "$(awk '$1 == "version" { print $2 }' "$REPO/lib/agent-browser.txt")" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || false
  [ "$(grep -cE '^(linux|darwin)-(x86_64|arm64) +[a-z0-9-]+ +[0-9a-f]{64}$' "$REPO/lib/agent-browser.txt")" -eq 4 ]
}

@test "ensure installs the pins, links the tools, makes the profile private, and is a no-op the second time" {
  fake_repo
  run "$TMP/repo/lib/agent-browser.sh" ensure
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'npm ci --ignore-scripts --no-audit --no-fund --no-update-notifier --loglevel=error' "$HOME/npm-calls"
  cmp -s "$REPO/lib/agent-browser/package-lock.json" "$H/npm/package-lock.json"
  [ "$(readlink "$H/chrome/current")" = 1.2.3/chrome-linux64 ]
  [ "$("$H/chrome/current/chrome")" = "Google Chrome for Testing 1.2.3" ]
  [ "$(readlink "$HOME/.local/bin/chrome-devtools-axi")" = "$H/npm/node_modules/.bin/chrome-devtools-axi" ]
  [ "$(readlink "$HOME/.local/bin/playwright-cli")" = "$H/npm/node_modules/.bin/playwright-cli" ]
  [ "$(ls -ld "$H/profile" | cut -c1-10)" = drwx------ ]
  rm "$HOME/npm-calls"
  run "$TMP/repo/lib/agent-browser.sh" ensure
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$HOME/npm-calls" ]
  PATH="$HOME/.local/bin:$PATH" run "$TMP/repo/lib/agent-browser.sh" check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a zip that fails its sha256 check is not installed" {
  fake_repo 0000000000000000000000000000000000000000000000000000000000000000
  run "$TMP/repo/lib/agent-browser.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"chrome-linux64.zip failed its sha256 check"* ]] || false
  [ ! -e "$H/chrome/current" ]
  [ -z "$(ls "$H/chrome/1.2.3")" ]
}

@test "a newer pin replaces the old Chrome for Testing; another chrome-devtools-axi in ~/.local/bin is left alone" {
  fake_repo
  mkdir -p "$H/chrome/1.0.0/chrome-linux64" "$HOME/.local/bin"
  printf '#!/bin/sh\n' > "$HOME/.local/bin/chrome-devtools-axi"
  chmod +x "$HOME/.local/bin/chrome-devtools-axi"
  run "$TMP/repo/lib/agent-browser.sh" ensure
  [ "$status" -eq 0 ]
  [ ! -e "$H/chrome/1.0.0" ]
  [ ! -L "$HOME/.local/bin/chrome-devtools-axi" ]
  [[ "$output" == *"$HOME/.local/bin/chrome-devtools-axi is another copy; left alone"* ]] || false
  PATH="$HOME/.local/bin:$PATH" run "$TMP/repo/lib/agent-browser.sh" check
  [[ "$output" == "browser-shadowed	$HOME/.local/bin/chrome-devtools-axi	"* ]] || { echo "$output"; false; }
}

@test "ensure removes only the bare chrome-devtools-axi SessionStart hook, backing the file up" {
  fake_repo
  mkdir -p "$HOME/.claude" "$HOME/.codex"
  jq -n '{model: "x", hooks: {SessionStart: [
    {matcher: "", hooks: [{type: "command", command: "gh-axi", timeout: 10}]},
    {matcher: "", hooks: [{type: "command", command: "chrome-devtools-axi", timeout: 10}]},
    {matcher: "", hooks: [{type: "command", command: "/opt/node/bin/chrome-devtools-axi"}, {type: "command", command: "keep-me"}]},
    {matcher: "", hooks: [{type: "command", command: "~/.local/bin/agent-browser hook"}]}]}}' > "$HOME/.claude/settings.json"
  cp "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json"
  run "$TMP/repo/lib/agent-browser.sh" check
  [ "$(grep -c '^browser-hook' <<<"$output")" -eq 2 ]
  run "$TMP/repo/lib/agent-browser.sh" ensure
  [ "$status" -eq 0 ]
  for f in "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json"; do
    [ "$(jq -c '[.hooks.SessionStart[].hooks[].command]' "$f")" = '["gh-axi","keep-me","~/.local/bin/agent-browser hook"]' ]
    [ "$(jq -r .model "$f")" = x ]
    ls "$f".bak-* >/dev/null
  done
  run "$TMP/repo/lib/agent-browser.sh" check
  [[ "$output" != *browser-hook* ]] || false
}

@test "check reports a missing install" {
  fake_repo
  run "$TMP/repo/lib/agent-browser.sh" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"browser-missing	chrome-devtools-axi, chrome-devtools-mcp and Playwright CLI"* ]] || false
  [[ "$output" == *"browser-missing	Chrome for Testing 1.2.3 (linux64)	dotfiles apply"* ]] || false
}

# --- agent-browser ---

@test "the agent lane: pinned Chrome for Testing, the agent profile, pinned MCP, idle timeout, no usage statistics" {
  fake_install
  CHROME_DEVTOOLS_AXI_BROWSER_URL=ws://127.0.0.1:9222/devtools/browser/x CHROME_DEVTOOLS_AXI_AUTO_CONNECT=1 \
    PLAYWRIGHT_MCP_CDP_ENDPOINT=http://127.0.0.1:9222 run "$AB" open https://example.com
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chrome-devtools-axi open https://example.com" ]
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=$CHROME"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_USER_DATA_DIR=$H/profile"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_MCP_PATH=$H/npm/node_modules/.bin/chrome-devtools-mcp"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=1800000"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS=1"* ]] || false
  [[ "$output" != *BROWSER_URL* && "$output" != *AUTO_CONNECT* && "$output" != *CDP_ENDPOINT* ]] || false
  CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=60000 run "$AB" pages
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=60000"* ]] || false
}

@test "a named session gets a throwaway profile, since one profile serves one browser" {
  fake_install
  CHROME_DEVTOOLS_AXI_SESSION=task-1 run "$AB" pages
  [ "$status" -eq 0 ]
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=$CHROME"* ]] || false
  [[ "$output" != *USER_DATA_DIR* ]] || false
}

@test "attaching to your own Chrome is off by default and when the settings file says false" {
  fake_install
  run "$AB" personal pages
  [ "$status" -eq 3 ]
  [[ "$output" == *"[browser] personalChrome = true"* ]] || false
  printf 'personalChrome=false\n' > "$TMP/settings"
  AGENT_BROWSER_CONFIG="$TMP/settings" run "$AB" personal pages
  [ "$status" -eq 3 ]
  AGENT_BROWSER_CONFIG="$TMP/settings" run "$AB" exec --personal -- true
  [ "$status" -eq 3 ]
}

@test "personal on Linux: the ws:// endpoint from the Flatpak's DevToolsActivePort, in the personal session" {
  local dir="$HOME/.var/app/com.google.Chrome/config/google-chrome"
  fake_install
  printf 'personalChrome=true\n' > "$TMP/settings"
  export AGENT_BROWSER_CONFIG="$TMP/settings"
  run "$AB" personal pages
  [ "$status" -eq 3 ]
  [[ "$output" == *"chrome://inspect/#remote-debugging"* ]] || false
  listen
  mkdir -p "$dir"
  printf '%s\n/devtools/browser/abc-123\n' "$PORT" > "$dir/DevToolsActivePort"
  CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=/x CHROME_DEVTOOLS_AXI_USER_DATA_DIR=/y run "$AB" personal pages
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chrome-devtools-axi pages" ]
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_BROWSER_URL=ws://127.0.0.1:$PORT/devtools/browser/abc-123"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_SESSION=personal"* ]] || false
  [[ "$output" != *EXECUTABLE_PATH* && "$output" != *USER_DATA_DIR* ]] || false
  # a file left by a Chrome that has quit points at a port nothing listens on
  kill "$LISTENER"; wait "$LISTENER" 2>/dev/null || true
  run "$AB" personal pages
  [ "$status" -eq 3 ]
}

@test "personal on macOS: auto-connect, in the personal session" {
  fake_install
  printf 'personalChrome=true\n' > "$TMP/settings"
  AGENT_BROWSER_OS=darwin AGENT_BROWSER_CONFIG="$TMP/settings" CHROME_DEVTOOLS_AXI_BROWSER_URL=ws://x run "$AB" personal pages
  [ "$status" -eq 0 ]
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_AUTO_CONNECT=1"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_SESSION=personal"* ]] || false
  [[ "$output" != *BROWSER_URL* ]] || false
}

@test "the agent lane and the hook refuse a session whose bridge is attached to a running browser" {
  env_visible || skip "this OS doesn't show a process's environment"
  fake_install
  fake_bridge default CHROME_DEVTOOLS_AXI_BROWSER_URL=ws://127.0.0.1:9222/devtools/browser/x
  run "$AB" open https://example.com
  [ "$status" -eq 3 ]
  [[ "$output" == *'the "default" session'*"is attached to a running browser"* ]] || false
  run "$AB" hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"its page isn't shown"* ]] || false
  [[ "$output" != *"chrome-devtools-axi "* || "$output" == *"chrome-devtools-axi: "* ]] || false
  run "$AB" status
  [[ "$output" == *'session "default": bridge attached to a running browser'* ]] || false
  # stop still goes through, so the bridge can be ended
  run "$AB" stop
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chrome-devtools-axi stop" ]
  CHROME_DEVTOOLS_AXI_SESSION=other run "$AB" pages
  [ "$status" -eq 0 ]
  fake_bridge auto CHROME_DEVTOOLS_AXI_AUTO_CONNECT=1
  CHROME_DEVTOOLS_AXI_SESSION=auto run "$AB" pages
  [ "$status" -eq 3 ]
}

@test "the hook shows the agent lane's home view when the bridge launched its own browser, and nothing when not installed" {
  run "$AB" hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  env_visible || skip "this OS doesn't show a process's environment"
  fake_install
  fake_bridge default CHROME_DEVTOOLS_AXI_USER_DATA_DIR=/x
  run "$AB" hook
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "chrome-devtools-axi " ]
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_DESCRIPTION=Agent browser: Chrome for Testing"* ]] || false
  [[ "$output" == *"CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=$CHROME"* ]] || false
}

@test "setup hooks and update are refused: the hook is managed and the tools are pinned" {
  fake_install
  run "$AB" setup hooks
  [ "$status" -eq 2 ]
  [[ "$output" == *"managed by dotfiles"* ]] || false
  run "$AB" update
  [ "$status" -eq 2 ]
  [[ "$output" == *"lib/agent-browser/package-lock.json"* ]] || false
}

@test "playwright runs Playwright CLI on the pinned Chrome for Testing and never attaches" {
  fake_install
  PLAYWRIGHT_MCP_CDP_ENDPOINT=http://127.0.0.1:9222 run "$AB" playwright open https://example.com
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "playwright-cli open https://example.com" ]
  [[ "$output" == *"PLAYWRIGHT_MCP_BROWSER=chromium"* ]] || false
  [[ "$output" == *"PLAYWRIGHT_MCP_EXECUTABLE_PATH=$CHROME"* ]] || false
  [[ "$output" != *CDP_ENDPOINT* ]] || false
  for args in "attach --cdp=chrome" "open --cdp http://127.0.0.1:9222" "open --extension" "open --endpoint x" \
    "open --profile $HOME/.config/google-chrome" "open --profile=$HOME/.var/app/com.google.Chrome/config/google-chrome"; do
    # shellcheck disable=SC2086
    run "$AB" playwright $args
    [ "$status" -eq 3 ] || { echo "$args: $output"; false; }
  done
  mkdir -p "$TMP/proj/.playwright"
  echo '{"browser":{"cdpEndpoint":"http://127.0.0.1:9222"}}' > "$TMP/proj/.playwright/cli.config.json"
  run sh -c "cd '$TMP/proj' && '$AB' playwright open https://example.com"
  [ "$status" -eq 3 ]
  [[ "$output" == *".playwright/cli.config.json attaches to a running browser"* ]] || false
}

@test "env prints the agent lane; status names the pins and the personal setting; exec runs any command" {
  fake_install
  run "$AB" env
  [ "$status" -eq 0 ]
  [[ "$output" == *"export CHROME_DEVTOOLS_AXI_USER_DATA_DIR=$H/profile"* ]] || false
  [[ "$output" == *"export PLAYWRIGHT_MCP_BROWSER=chromium"* ]] || false
  run "$AB" status
  [[ "$output" == *"personal Chrome: not allowed on this machine"* ]] || false
  [[ "$output" == *'session "default": bridge not running'* ]] || false
  run "$AB" exec -- sh -c 'echo "$CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH"'
  [ "$output" = "$CHROME" ]
}

@test "nothing installed: every lane says how to get it" {
  run "$AB" pages
  [ "$status" -eq 1 ]
  [[ "$output" == *"toolsets on browser-automation"* ]] || false
}

@test "--help prints the header comment" {
  run "$AB" --help
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "agent-browser: run chrome-devtools-axi"* ]] || false
  [[ "$output" != *"set -uo"* ]] || false
}

# --- dotfiles.zsh, the apply script, the settings file ---

@test "dotfiles.zsh sets the agent lane defaults only once the install is there, and a value already set wins" {
  local zsh; zsh="$(command -v zsh)" || skip "no zsh"
  run env HOME="$HOME" PATH=/usr/bin:/bin "$zsh" -c "source '$REPO/home/dot_config/zsh/dotfiles.zsh'; env | grep -E '^(CHROME_DEVTOOLS|PLAYWRIGHT_MCP)' || echo none"
  [ "$output" = none ]
  fake_install
  # dotfiles.zsh resolves symlinks (${exe:A}), so expect the physical path of the binary for this OS
  local exe="$CHROME" app="$H/chrome/current/Google Chrome for Testing.app/Contents/MacOS"
  [ "$(uname -s)" != Darwin ] || exe="$(cd -P "$app" && pwd)/Google Chrome for Testing"
  run env HOME="$HOME" PATH=/usr/bin:/bin CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=5000 "$zsh" -c "source '$REPO/home/dot_config/zsh/dotfiles.zsh'; env | grep -E '^(CHROME_DEVTOOLS|PLAYWRIGHT_MCP)' | LC_ALL=C sort"
  [ "$output" = "CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH=$exe
CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS=5000
CHROME_DEVTOOLS_AXI_MCP_PATH=$H/npm/node_modules/.bin/chrome-devtools-mcp
CHROME_DEVTOOLS_AXI_USER_DATA_DIR=$H/profile
CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS=1
PLAYWRIGHT_MCP_BROWSER=chromium
PLAYWRIGHT_MCP_EXECUTABLE_PATH=$exe" ]
}

@test "the apply script runs only with the browser-automation set on, and only in the box for a distrobox target" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  local t="$REPO/home/.chezmoiscripts/run_after_63-agent-browser.sh.tmpl" out
  render_step() { chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "$1" < "$t"; }
  [ -z "$(render_step '{"toolsets":["kubernetes"]}')" ]
  [ -z "$(render_step '{"opsTools":false}')" ]
  [ -z "$(render_step '{"toolsets":["browser-automation"],"toolsetsExclude":["agent-browser"]}')" ]
  out="$(render_step '{"toolsets":["browser-automation"],"installTarget":"host"}')"
  [[ "$out" == *'lib/agent-browser.sh" ensure'* ]] || false
  [[ "$out" != *containerenv* ]] || false
  [ -n "$(render_step '{"opsTools":true}')" ]
  # The old name browser still turns it on.
  [ "$(render_step '{"toolsets":["browser"],"installTarget":"host"}')" = "$out" ]
  render_step '{"toolsets":["browser-automation"],"installTarget":"distrobox"}' > "$TMP/step.sh"
  DOTFILES_CONTAINER_MARKER="$TMP/no-box" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the browser-automation tool set installs in the box"* ]] || false
  ! command -v shellcheck >/dev/null || shellcheck "$TMP/step.sh"
}

@test "the agent-browser settings file carries personalChrome from the dotfiles settings file" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  local t="$REPO/home/dot_config/agent-browser/settings.tmpl"
  run chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "{\"dotfilesSettingsFile\":\"$TMP/none.toml\"}" < "$t"
  [ "$status" -eq 0 ]
  [ "$(grep -v '^#' <<<"$output")" = "personalChrome=false" ]
  run chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "{\"dotfilesSettingsFile\":\"$REPO/tests/fixtures/settings/ok.toml\"}" < "$t"
  [ "$(grep -v '^#' <<<"$output")" = "personalChrome=true" ]
}

@test "toolsets lists browser-automation as one tool, with no Homebrew packages, naming what it bundles" {
  TOOLSETS_REPO="$REPO" TOOLSETS_OS=linux run "$REPO/home/dot_local/libexec/dotfiles/executable_toolsets" list
  [[ "$output" == *"browser-automation A private, pinned browser for agents to drive (one tool)"* ]] || false
  [[ "$output" == *"  agent-browser    Bundle of chrome-devtools-axi, chrome-devtools-mcp, Playwright CLI and Chrome for Testing [no Homebrew packages; docs: docs/browser.md]"* ]] || false
}
