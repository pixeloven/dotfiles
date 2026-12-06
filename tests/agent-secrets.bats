#!/usr/bin/env bats
# The agent-secrets feature (docs/agent-secrets.md): the agent-secret wrapper, agent-secret-run, the op guard hook,
# the pinned 1Password CLI's install and drift check, and the apply steps that merge the guard rails.
# Nothing here runs the real op or reads a real token: op is a stub that logs its arguments, stdin and
# environment, the release zips are fakes served from a file:// URL, and HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."
WRAPPER="$REPO/home/dot_local/bin/executable_agent-secret"
RUNNER="$REPO/home/dot_local/bin/executable_agent-secret-run"
GUARD="$REPO/home/dot_claude/hooks/executable_op-guard.sh"
ID=abcdefghijklmnopqrstuvwxyz

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/agent-secrets-XXXXXXXX")"
  export HOME="$TMP/home"
  mkdir -p "$HOME/.config/agent-secrets" "$TMP/bin"
  TOKEN="$HOME/.config/agent-secrets/op-sa-token"
  printf 'ops_fake-token-for-tests\n' > "$TOKEN"
  chmod 600 "$TOKEN"
  export AGENT_SECRETS_CONFIG="$HOME/.config/agent-secrets/config.json"
  jq -n --arg t "$TOKEN" '{writeVault: "Example Agents", tokenFile: $t}' > "$AGENT_SECRETS_CONFIG"
  # The stub op: logs each argument on its own line, its stdin and its OP_ environment, then answers as op would,
  # with the whole item (value included) as JSON. `op run ... -- cmd` runs cmd.
  cat > "$TMP/bin/op" <<'STUB'
#!/bin/sh
log="$(dirname "$0")/../op"
printf '%s\n' "$@" > "$log-argv"
env | grep '^OP_' | sort > "$log-env"
if [ "$1" = run ]; then
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done
  shift
  exec "$@"
fi
cat > "$log-stdin"
[ -z "$STUB_OP_FAIL" ] || { echo "[ERROR] stub failure" >&2; exit 1; }
printf '{"id":"%s","vault":{"name":"Example Agents"},"fields":[{"id":"password","value":"S3CRET-FROM-OP"}]}\n' "${STUB_OP_ID-abcdefghijklmnopqrstuvwxyz}"
STUB
  chmod +x "$TMP/bin/op"
  export AGENT_SECRETS_OP="$TMP/bin/op"
  unset STUB_OP_FAIL STUB_OP_ID OP_SERVICE_ACCOUNT_TOKEN
}

teardown() { rm -rf "$TMP"; }

argv() { cat "$TMP/op-argv"; }

# --- agent-secret ---

@test "generate creates a password in the configured vault and prints only the item ID" {
  run "$WRAPPER" generate --title "CI deploy key"
  [ "$status" -eq 0 ]
  [ "$output" = "$ID" ]
  [ "$(argv)" = "item
create
--vault=Example Agents
--format=json
--category=password
--title=CI deploy key
--generate-password=letters,digits,symbols,32" ]
  # The token reaches op through its environment only, and op reads nothing on stdin.
  grep -qxF 'OP_SERVICE_ACCOUNT_TOKEN=ops_fake-token-for-tests' "$TMP/op-env"
  ! grep -q ops_fake "$TMP/op-argv" || false
  [ ! -s "$TMP/op-stdin" ]
}

@test "generate takes a recipe, a login's username, a URL and tags" {
  run "$WRAPPER" generate --title=svc --category login --username bot@example.com --recipe letters,digits,20 --url https://example.com --tags agents,ci
  [ "$status" -eq 0 ]
  [ "$output" = "$ID" ]
  grep -qxF -- '--generate-password=letters,digits,20' "$TMP/op-argv"
  grep -qxF -- '--category=login' "$TMP/op-argv"
  grep -qxF -- '--url=https://example.com' "$TMP/op-argv"
  grep -qxF -- '--tags=agents,ci' "$TMP/op-argv"
  grep -qxF 'username=bot@example.com' "$TMP/op-argv"
}

@test "store reads the value from stdin and hands it to op only inside the JSON template on its stdin" {
  run sh -c "printf 'hunter2-value\n' | '$WRAPPER' store --title 'DB password'"
  [ "$status" -eq 0 ]
  [ "$output" = "$ID" ]
  [ "$(argv)" = "item
create
--vault=Example Agents
--format=json
-" ]
  ! grep -rq hunter2 "$TMP/op-argv" "$TMP/op-env" || false
  # one trailing newline is dropped
  [ "$(jq -c . "$TMP/op-stdin")" = '{"category":"PASSWORD","fields":[{"id":"password","type":"CONCEALED","purpose":"PASSWORD","label":"password","value":"hunter2-value"}],"title":"DB password"}' ]
}

@test "store makes login and api-credential items, with the username as a plain field" {
  run sh -c "printf 'pw' | '$WRAPPER' store --title t --category login --username alice"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.category, [.fields[] | [.id, .type, .value]]]' "$TMP/op-stdin")" = '["LOGIN",[["username","STRING","alice"],["password","CONCEALED","pw"]]]' ]
  run sh -c "printf 'key-123' | '$WRAPPER' store --title t --category api-credential"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.category, [.fields[] | [.id, .type, .value]]]' "$TMP/op-stdin")" = '["API_CREDENTIAL",[["credential","CONCEALED","key-123"]]]' ]
}

@test "store --file reads the value from a file, keeping inner newlines" {
  printf 'line1\nline2\n' > "$TMP/value"
  run "$WRAPPER" store --title cert --file "$TMP/value" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "$ID" ]
  [ "$(jq -r '.fields[0].value' "$TMP/op-stdin")" = $'line1\nline2' ]
  ! grep -q line1 "$TMP/op-argv" || false
}

@test "a value never goes on the command line, and the vault is never chosen there" {
  for a in --value --password --secret --credential; do
    run "$WRAPPER" store --title t "$a" hunter2
    [ "$status" -eq 2 ] || { echo "$a: $output"; false; }
    [[ "$output" == *"never goes on the command line"* ]] || false
  done
  run "$WRAPPER" generate --title t --vault Private
  [ "$status" -eq 2 ]
  [[ "$output" == *"there is no --vault"* ]] || false
  [ ! -e "$TMP/op-argv" ]
}

@test "only generate and store exist, and usage errors exit 2 before op runs" {
  for v in read get list delete edit ""; do
    run "$WRAPPER" $v --title t
    [ "$status" -eq 2 ] || { echo "verb '$v': $status $output"; false; }
  done
  run "$WRAPPER" generate
  [[ "$output" == *"--title is required"* ]] || false
  run "$WRAPPER" generate --title t --category api-credential
  [[ "$output" == *"generate makes a password or login item"* ]] || false
  run "$WRAPPER" generate --title t --username bob
  [[ "$output" == *"--username needs --category login"* ]] || false
  run "$WRAPPER" generate --title t --recipe 'letters;rm'
  [ "$status" -eq 2 ]
  run "$WRAPPER" generate --title $'a\nb'
  [ "$status" -eq 2 ]
  run sh -c "printf '' | '$WRAPPER' store --title t"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no value to store"* ]] || false
  run sh -c "printf '\n' | '$WRAPPER' store --title t"
  [ "$status" -eq 2 ]
  [ ! -e "$TMP/op-argv" ]
  run "$WRAPPER" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"agent-secret generate --title TITLE"* ]] || false
}

@test "it refuses to run unless the token file is yours, a plain file, and mode 600 or 400" {
  chmod 644 "$TOKEN"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"has mode 644"*"chmod 600"* ]] || false
  chmod 400 "$TOKEN"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 0 ]
  chmod 600 "$TOKEN"
  mv "$TOKEN" "$TOKEN.real"
  ln -s "$TOKEN.real" "$TOKEN"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"is a symlink"* ]] || false
  rm "$TOKEN"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"no token file at $TOKEN"* ]] || false
  : > "$TOKEN"
  chmod 600 "$TOKEN"
  run "$WRAPPER" generate --title t
  [[ "$output" == *"is empty"* ]] || false
}

@test "it refuses to run without the settings: no write vault, or no config at all" {
  jq -n --arg t "$TOKEN" '{tokenFile: $t}' > "$AGENT_SECRETS_CONFIG"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"agentSecrets.writeVault"* ]] || false
  rm "$AGENT_SECRETS_CONFIG"
  run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [ ! -e "$TMP/op-argv" ]
}

@test "op's reply never leaves the wrapper: a failure or a reply without an ID prints no value" {
  STUB_OP_FAIL=1 run sh -c "printf 'v' | '$WRAPPER' store --title t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not create the item"* ]] || false
  [[ "$output" != *S3CRET* ]] || false
  STUB_OP_ID="" run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"had no item ID"* ]] || false
  [[ "$output" != *S3CRET* ]] || false
}

@test "op runs as the service account alone: Connect and signed-in account variables are dropped" {
  OP_CONNECT_HOST=http://connect OP_CONNECT_TOKEN=c OP_SESSION_my=s OP_ACCOUNT=my run "$WRAPPER" generate --title t
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/op-env")" = "OP_SERVICE_ACCOUNT_TOKEN=ops_fake-token-for-tests" ]
}

@test "op's environment spellings of --no-masking and --format never reach the pinned op" {
  OP_RUN_NO_MASKING=true OP_FORMAT=json run "$RUNNER" --env-file .env -- true
  [ "$status" -eq 0 ]
  ! grep -Eq '^OP_(RUN_NO_MASKING|FORMAT)=' "$TMP/op-env"
  OP_RUN_NO_MASKING=true OP_FORMAT=json run "$WRAPPER" generate --title t
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/op-env")" = "OP_SERVICE_ACCOUNT_TOKEN=ops_fake-token-for-tests" ]
}

@test "without the pinned op it says to run dotfiles apply" {
  AGENT_SECRETS_OP="$TMP/none/op" run "$WRAPPER" generate --title t
  [ "$status" -eq 1 ]
  [[ "$output" == *"no pinned 1Password CLI"*"dotfiles apply"* ]] || false
}

# --- agent-secret-run ---

@test "agent-secret-run is op run with the token from the file, and the command never sees the token" {
  run "$RUNNER" --env-file .env -- sh -c 'echo "token=${OP_SERVICE_ACCOUNT_TOKEN:-unset} ref=$REF"'
  [ "$status" -eq 0 ]
  [ "$output" = "token=unset ref=" ]
  [ "$(head -n 3 "$TMP/op-argv")" = "run
--env-file=.env
--" ]
  grep -qxF 'OP_SERVICE_ACCOUNT_TOKEN=ops_fake-token-for-tests' "$TMP/op-env"
  run "$RUNNER" -- sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "agent-secret-run refuses --no-masking, a missing command and a bad token file" {
  run "$RUNNER" --no-masking -- printenv
  [ "$status" -eq 2 ]
  [[ "$output" == *"--no-masking"*"refused"* ]] || false
  run "$RUNNER" printenv
  [ "$status" -eq 2 ]
  run "$RUNNER" --
  [ "$status" -eq 2 ]
  chmod 640 "$TOKEN"
  run "$RUNNER" -- true
  [ "$status" -eq 1 ]
  [[ "$output" == *"has mode 640"* ]] || false
  [ ! -e "$TMP/op-argv" ]
}

# --- the guard hook ---

guard() { # <tool> <json input> : run the hook as Claude Code or Codex would
  jq -cn --arg t "$1" --arg c "$2" 'if $t == "Read" then {tool_name: $t, tool_input: {file_path: $c}} else {tool_name: $t, tool_input: {command: $c}} end' | "$GUARD"
}

@test "the guard blocks commands that print or write secrets, with the reason on stderr and exit 2" {
  local c
  while IFS= read -r c; do
    run guard Bash "$c"
    [ "$status" -eq 2 ] || { echo "allowed: $c"; false; }
    [[ "$output" == "op-guard: blocked: "* ]] || false
  done <<'EOF'
op read op://vault/item/password
cd /srv && op read "op://vault/item/password" > /tmp/x
X="$(op read op://v/i/f)" ./deploy
echo `op read op://v/i/f`
op --account example read op://v/i/f
op --cache read op://v/i/f
op --cache=false read op://v/i/f
op --cache item get db --fields password
op --cache inject -i t
op --cache item create --title x
/usr/local/bin/op read op://v/i/f
sudo -u root op read op://v/i/f
env -u HOME OP_X=1 op read op://v/i/f
timeout 5 op read op://v/i/f
xargs -n1 op read < refs.txt
distrobox-host-exec op read op://v/i/f
distrobox-host-exec -v -Y op read op://v/i/f
host-spawn op read op://v/i/f
host-spawn -no-pty -cwd /srv -env TERM,HOME op read op://v/i/f
host-spawn --cwd=/srv op inject -i app.tpl
flatpak-spawn --host op read op://v/i/f
flatpak-spawn --host --directory /srv --env OP_X=1 --watch-bus op read op://v/i/f
flatpak-spawn --host --env=OP_X=1 --directory=/srv -- op item get db --fields password
sudo host-spawn op read op://v/i/f
flatpak-spawn --host --env=OP_FORMAT=json op item get db
flatpak-spawn --host --env OP_RUN_NO_MASKING=1 op run -- ./x
bash -lc "op read op://v/i/f"
sh -c 'true; op inject -i app.tpl'
eval "op read op://v/i/f"
for r in a b; do op read "$r"; done
(op read op://v/i/f)
op item get db --fields password
op item get db --fields=label=password
op item get db --otp
op item get db --format json
op item get db --format=json
op item get db --reveal
op run --no-masking -- printenv DB
OP_RUN_NO_MASKING=true op run --env-file .env -- printenv DB
export OP_RUN_NO_MASKING=1; op run --env-file .env -- printenv DB
OP_RUN_NO_MASKING=1 agent-secret-run -- printenv DB
OP_FORMAT=json op item get db
env OP_FORMAT=json op item get db
OP_FORMAT=json op run -- op item get db
export OP_FORMAT=json; op item get db
OP_FORMAT=json; export OP_FORMAT; op item get db
OP_FORMAT=json; declare -x OP_FORMAT; op item get db
set -a; OP_FORMAT=json; op item get db
op run --env-file .env -- op read op://v/i/f
agent-secret-run -- op read op://v/i/f
op inject -i app.tpl
op document get cert
op item create --vault x --title y password=hunter2
op item edit db password=hunter2
op item delete db
op items move db --destination-vault other
op item share db
op document create cert.pem
EOF
}

@test "the guard allows reference-only work and text that merely mentions op" {
  local c
  while IFS= read -r c; do
    run guard Bash "$c"
    [ "$status" -eq 0 ] || { echo "blocked: $c: $output"; false; }
  done <<'EOF'
op whoami
op item list --vault "Example Agents" --format json
op item get db
OP_FORMAT=json op item list
grep -rn OP_RUN_NO_MASKING home/
unset OP_RUN_NO_MASKING OP_FORMAT
printenv OP_RUN_NO_MASKING
op item template get Login
op vault list
op run --env-file .env -- ./deploy
distrobox-host-exec op whoami
host-spawn -cwd /srv op item get db
flatpak-spawn --host --directory /srv op inject -i app.tpl -o app.env
op inject -i app.tpl -o app.env
op document get cert --out-file cert.pem
agent-secret generate --title "CI key"
printf %s "$V" | agent-secret store --title x
agent-secret-run -- ./deploy
grep -rn "op read" docs/
git commit -m 'block op read and --no-masking-free reads'
echo op read
# op read op://v/i/f
cat > notes.md <<<"op read is blocked"
EOF
  run guard Bash $'cat > doc.md <<\'EOF\'\nop read op://v/i/f\nop item get x --reveal\nEOF\necho done'
  [ "$status" -eq 0 ]
  run guard Bash $'cat > doc.md <<EOF\nx\nEOF\nop read op://v/i/f'
  [ "$status" -eq 2 ]
}

@test "the guard keeps the token file out of the session: Read, and Bash commands that name it" {
  run guard Read "$TOKEN"
  [ "$status" -eq 2 ]
  [[ "$output" == *"service account token file"* ]] || false
  run guard Read "$HOME/.config/agent-secrets/config.json"
  [ "$status" -eq 0 ]
  for c in "cat $TOKEN" 'cat ~/.config/agent-secrets/op-sa-token' 'base64 "$HOME/.config/agent-secrets/op-sa-token"' 'export T=$(cat ${HOME}/.config/agent-secrets/op-sa-token)'; do
    run guard Bash "$c"
    [ "$status" -eq 2 ] || { echo "allowed: $c"; false; }
  done
  run guard Bash "chmod 600 $TOKEN"
  [ "$status" -eq 0 ]
  run guard Bash "ls -l $TOKEN"
  [ "$status" -eq 0 ]
}

@test "the guard reads Codex's input too, passes other tools, and without the hook JSON falls back to a plain search" {
  run sh -c "printf '%s' '{\"session_id\":\"s\",\"turn_id\":\"t\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"op read op://v/i/f\"},\"tool_use_id\":\"u\"}' | '$GUARD'"
  [ "$status" -eq 2 ]
  run sh -c "printf '%s' '{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"x\",\"new_string\":\"op read x\"}}' | '$GUARD'"
  [ "$status" -eq 0 ]
  run sh -c "printf 'not json: op read op://v/i/f' | '$GUARD'"
  [ "$status" -eq 2 ]
  run sh -c "printf 'not json: ls' | '$GUARD'"
  [ "$status" -eq 0 ]
  run sh -c "printf 'not json: export OP_RUN_NO_MASKING=1' | '$GUARD'"
  [ "$status" -eq 2 ]
  run sh -c "printf 'not json: OP_RUN_NO_MASKING=1 op run -- ./app' | '$GUARD'"
  [ "$status" -eq 2 ]
  run sh -c "printf 'not json: grep -rn OP_RUN_NO_MASKING home/' | '$GUARD'"
  [ "$status" -eq 0 ]
}

# --- the pinned 1Password CLI ---

lib_copy() { # a repo copy whose pin table names a fake op <version> served from $TMP/srv
  mkdir -p "$TMP/repo/lib" "$TMP/repo/home/dot_local/libexec/agent-secrets"
  cp "$REPO/lib/agent-secrets.sh" "$REPO/lib/agent-secrets-claude.fragment.json" "$REPO/lib/agent-secrets-codex.fragment.json" "$TMP/repo/lib/"
  cp "$REPO/home/dot_local/libexec/agent-secrets/common.sh" "$TMP/repo/home/dot_local/libexec/agent-secrets/"
  export AGENT_SECRETS_RELEASE_URL="file://$TMP/srv" AGENT_SECRETS_OS=linux AGENT_SECRETS_ARCH=x86_64
  unset AGENT_SECRETS_OP
}

sum() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }

release() { # <version> [<sha256>] : a fake op_linux_amd64 zip whose op prints its version, and its pin
  local d="$TMP/srv/v$1" z="op_linux_amd64_v$1.zip"
  mkdir -p "$d" "$TMP/pkg-$1"
  printf '#!/bin/sh\necho %s\n' "$1" > "$TMP/pkg-$1/op"
  chmod +x "$TMP/pkg-$1/op"
  (cd "$TMP/pkg-$1" && zip -q "$d/$z" op)
  printf 'op %s\nsha256 linux-x86_64 %s\n' "$1" "${2:-$(sum "$d/$z")}" > "$TMP/repo/lib/agent-secrets.txt"
}

@test "the committed pin is the 1Password CLI for all four platforms, as x.y.z with sha256 sums" {
  local t="$REPO/lib/agent-secrets.txt" p
  awk '$1 == "op" && $2 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ { f = 1 } END { exit !f }' "$t"
  for p in linux-x86_64 linux-arm64 darwin-x86_64 darwin-arm64; do
    awk -v p="$p" '$1 == "sha256" && $2 == p && $3 ~ /^[0-9a-f]{64}$/ { f = 1 } END { exit !f }' "$t" || { echo "$p"; false; }
  done
}

@test "ensure installs the pinned op in ~/.local/share/agent-secrets/bin, and is a no-op the second time" {
  lib_copy
  release 2.1.0
  run "$TMP/repo/lib/agent-secrets.sh" ensure
  [ "$status" -eq 0 ]
  [ "$("$HOME/.local/share/agent-secrets/bin/op" --version)" = 2.1.0 ]
  [[ "$output" == *"installed the 1Password CLI 2.1.0"* ]] || false
  rm -rf "$TMP/srv"
  run "$TMP/repo/lib/agent-secrets.sh" ensure
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # it never puts op on PATH
  [ ! -e "$HOME/.local/bin/op" ]
}

@test "a zip that fails its sha256 check is not installed; a new pin replaces the old op" {
  lib_copy
  release 2.1.0 0000000000000000000000000000000000000000000000000000000000000000
  run "$TMP/repo/lib/agent-secrets.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed its sha256 check"* ]] || false
  [ ! -e "$HOME/.local/share/agent-secrets/bin/op" ]
  release 2.1.0
  "$TMP/repo/lib/agent-secrets.sh" ensure 2>/dev/null
  release 2.2.0
  run "$TMP/repo/lib/agent-secrets.sh" ensure
  [ "$status" -eq 0 ]
  [ "$("$HOME/.local/share/agent-secrets/bin/op" --version)" = 2.2.0 ]
}

@test "check reports a missing op, missing guard rails and a bad token file, and nothing once all is in place" {
  lib_copy
  release 2.1.0
  printf '#!/bin/sh\n' > "$TMP/bin/codex"
  chmod +x "$TMP/bin/codex"
  chmod 644 "$TOKEN"
  run env PATH="$TMP/bin:$PATH" "$TMP/repo/lib/agent-secrets.sh" check
  [ "$status" -eq 0 ]
  [[ "$output" == *$'agent-secrets-missing\t1Password CLI 2.1.0 ('*$'\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-secrets-guard\t~/.claude/settings.json op guard hook and deny rules\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-secrets-guard\t~/.codex/hooks.json op guard hook\tdotfiles apply'* ]] || false
  [[ "$output" == *$'agent-secrets-token\t'"$TOKEN"$'\t'*"has mode 644"* ]] || false
  "$TMP/repo/lib/agent-secrets.sh" ensure 2>/dev/null
  "$REPO/lib/claude-settings-merge.sh" "$HOME/.claude/settings.json" "$REPO/lib/agent-secrets-claude.fragment.json"
  "$REPO/lib/claude-settings-merge.sh" "$HOME/.codex/hooks.json" "$REPO/lib/agent-secrets-codex.fragment.json"
  chmod 600 "$TOKEN"
  run env PATH="$TMP/bin:$PATH" "$TMP/repo/lib/agent-secrets.sh" check
  [ -z "$output" ]
  # one deny rule removed by hand is reported
  jq '.permissions.deny -= ["Bash(op read *)"]' "$HOME/.claude/settings.json" > "$TMP/s" && mv "$TMP/s" "$HOME/.claude/settings.json"
  run env PATH="$TMP/bin:$PATH" "$TMP/repo/lib/agent-secrets.sh" check --token-file "$TMP/elsewhere"
  [[ "$output" == *$'agent-secrets-guard\t~/.claude/settings.json'* ]] || false
  [[ "$output" == *$'agent-secrets-token\t'"$TMP/elsewhere"$'\tno token file at'* ]] || false
}

# --- the apply steps ---

step() { # <script> <settings fixture> : render one apply step as chezmoi would, for this HOME
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    --override-data "{\"dotfilesSettingsFile\":\"$BATS_TEST_DIRNAME/fixtures/settings/$2.toml\"}" < "$REPO/home/.chezmoiscripts/$1.sh.tmpl"
}

@test "the install step renders only with an agentSecrets table" {
  [ -z "$(step run_after_66-agent-secrets minimal)" ]
  run step run_after_66-agent-secrets ok
  [[ "$output" == *'/lib/agent-secrets.sh" ensure'* ]] || false
}

@test "the guard step merges the hook and deny rules, keeps the rest, and takes back exactly that once the table is gone" {
  [ -z "$(step run_after_11-agent-secrets-guard minimal)" ]
  mkdir -p "$HOME/.claude"
  printf '{"permissions":{"deny":["Bash(rm -rf *)"]},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"mine.sh"}]}]},"model":"x"}\n' > "$HOME/.claude/settings.json"
  cp "$HOME/.claude/settings.json" "$TMP/before.json"
  step run_after_11-agent-secrets-guard ok > "$TMP/on.sh"
  PATH="$TMP/bin:$PATH" sh "$TMP/on.sh"
  s="$HOME/.claude/settings.json"
  jq -e '.hooks.PreToolUse | map(.hooks[].command) | index("~/.claude/hooks/op-guard.sh") and index("mine.sh")' "$s" >/dev/null
  jq -e '.permissions.deny | index("Bash(op read *)") and index("Bash(rm -rf *)")' "$s" >/dev/null
  [ "$(jq -r '.model' "$s")" = x ]
  # a second run changes nothing
  cp "$s" "$TMP/once.json"
  PATH="$TMP/bin:$PATH" sh "$TMP/on.sh"
  [ "$(jq -cS . "$s")" = "$(jq -cS . "$TMP/once.json")" ]
  # off: the step renders the take-back while a merge is recorded, then nothing
  step run_after_11-agent-secrets-guard minimal > "$TMP/off.sh"
  [ -s "$TMP/off.sh" ]
  sh "$TMP/off.sh"
  [ "$(jq -cS . "$s")" = "$(jq -cS . "$TMP/before.json")" ]
  [ -z "$(step run_after_11-agent-secrets-guard minimal)" ]
  # and on again lands again
  step run_after_11-agent-secrets-guard ok > "$TMP/on2.sh"
  PATH="$TMP/bin:$PATH" sh "$TMP/on2.sh"
  jq -e '.permissions.deny | index("Bash(op read *)")' "$s" >/dev/null
}

@test "the guard step merges the Codex hook only where Codex is installed" {
  step run_after_11-agent-secrets-guard ok > "$TMP/on.sh"
  # a PATH with jq and the system tools, and no codex
  mkdir -p "$TMP/jq"
  ln -s "$(command -v jq)" "$TMP/jq/jq"
  PATH="$TMP/jq:/usr/bin:/bin" sh "$TMP/on.sh"
  [ -e "$HOME/.claude/settings.json" ]
  [ ! -e "$HOME/.codex/hooks.json" ]
  printf '#!/bin/sh\n' > "$TMP/bin/codex"
  chmod +x "$TMP/bin/codex"
  PATH="$TMP/bin:$TMP/jq:/usr/bin:/bin" sh "$TMP/on.sh"
  [ "$(jq -r '.hooks.PreToolUse[0].matcher' "$HOME/.codex/hooks.json")" = Bash ]
  jq -e '.permissions == null' "$HOME/.codex/hooks.json" >/dev/null
}

@test "the Claude Code deny rules and the Codex rules cover op read and the item writes" {
  local f="$REPO/lib/agent-secrets-claude.fragment.json"
  for r in 'Bash(op read *)' 'Bash(op * --reveal*)' 'Bash(op * --no-masking*)' 'Bash(op item create *)'; do
    jq -e --arg r "$r" '.permissions.deny | index($r)' "$f" >/dev/null || { echo "$r"; false; }
  done
  [ "$(jq -r '.hooks.PreToolUse[0].matcher' "$f")" = "Bash|Read" ]
}

@test "the Codex rules forbid op read and the item writes, and leave op item list alone" {
  command -v codex >/dev/null 2>&1 || skip "codex is not installed, so its rules cannot be checked"
  local rules="$REPO/home/dot_codex/rules/agent-secrets.rules"
  decision() { codex execpolicy check --rules "$rules" -- "$@" 2>/dev/null | jq -r '.decision // "none"'; }
  [ "$(decision op read op://v/i/f)" = forbidden ]
  [ "$(decision op item create x)" = forbidden ]
  [ "$(decision op item list)" = none ]
}
