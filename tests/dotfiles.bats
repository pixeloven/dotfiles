#!/usr/bin/env bats
# dotfiles (docs/extensions.md): extensions listed in ~/.config/dotfiles/extensions.toml, each fetched at its
# pinned commit and applied as its own chezmoi instance after core. Every test runs with a throwaway HOME. Core
# is this working tree, committed into a local repo and tagged v1.2.0; the extensions are small local repos.
# Core's apply runs without its scripts (they install software) and with its prompts' defaults.

REPO="$BATS_TEST_DIRNAME/.."
CMD="$REPO/home/dot_local/bin/executable_dotfiles"
GITC=(git -c user.name=test -c user.email=test@example.invalid -c init.defaultBranch=main)

setup_file() {
  local work="$BATS_FILE_TMPDIR/core-work"
  mkdir -p "$work"
  (cd "$REPO" && tar --exclude ./.git -cf - .) | (cd "$work" && tar -xf -)
  "${GITC[@]}" -C "$work" init --quiet
  "${GITC[@]}" -C "$work" add -A
  "${GITC[@]}" -C "$work" commit --quiet -m core
  "${GITC[@]}" -C "$work" tag -a v1.2.0 -m v1.2.0
  git clone --quiet --bare "$work" "$BATS_FILE_TMPDIR/core.git"
}

setup() {
  local tmp="${TMPDIR:-/tmp}" real
  # no trailing slash (macOS's TMPDIR has one): chezmoi cleans paths, so a // in HOME never matches
  TEST_ROOT="$(mktemp -d "${tmp%/}/dotfiles-ext-test.XXXXXXXX")"
  export HOME="$TEST_ROOT/home"
  mkdir -p "$HOME"
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME DOTFILES_EXT_CORE_DIR GIT_SSH_COMMAND DOTFILES_FENCE_LIST DOTFILES_FENCE_REQUIRED
  export TMPDIR="$TEST_ROOT/tmp"
  mkdir -p "$TMPDIR"
  CORE="$HOME/Development/dotfiles"
  git clone --quiet "$BATS_FILE_TMPDIR/core.git" "$CORE"
  export DOTFILES_EXT_CORE_URL="file://$BATS_FILE_TMPDIR/core.git"
  CORE_COMMIT="$(git -C "$CORE" rev-parse HEAD)"
  LIST="$HOME/.config/dotfiles/extensions.toml"
  SETTINGS="$HOME/.config/dotfiles/settings.toml"
  # core's chezmoi: its scripts install software, so the tests apply it without them and with its prompts' defaults
  real="$(command -v chezmoi)"
  mkdir -p "$TEST_ROOT/bin"
  cat > "$TEST_ROOT/bin/chezmoi" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$TEST_ROOT/chezmoi.log"
case " \$* " in
  *" init "*"--apply"*) exec "$real" "\$@" --exclude scripts --promptDefaults ;;
esac
exec "$real" "\$@"
EOF
  chmod +x "$TEST_ROOT/bin/chezmoi"
  export PATH="$TEST_ROOT/bin:$PATH"
}

teardown() { case "${TEST_ROOT:-}" in */dotfiles-ext-test.*) chmod -R u+w "$TEST_ROOT" 2>/dev/null; rm -rf "$TEST_ROOT" ;; esac; }

# make_ext <name> [setup function] : a local extension repo tagged v0.1.0, with one file of its own
# (~/.config/<name>/hello) and a manifest for core >=1.2.0, <2.0.0; the function runs inside the work tree
# before the commit. Sets URL and COMMIT.
make_ext() {
  local name="$1" work="$TEST_ROOT/ext-$1"
  mkdir -p "$work/home/dot_config/$name"
  printf 'name = "%s"\ndescription = "test extension %s"\n\n[requires]\ncore = ">=1.2.0, <2.0.0"\nschema = 1\n' "$name" "$name" > "$work/dotfiles-ext.toml"
  echo home > "$work/.chezmoiroot"
  echo "hello from $name" > "$work/home/dot_config/$name/hello"
  if [ -n "${2:-}" ]; then (cd "$work" && "$2"); fi
  "${GITC[@]}" -C "$work" init --quiet
  "${GITC[@]}" -C "$work" add -A
  "${GITC[@]}" -C "$work" commit --quiet -m "$name"
  "${GITC[@]}" -C "$work" tag v0.1.0
  rm -rf "$TEST_ROOT/$name.git"
  git clone --quiet --bare "$work" "$TEST_ROOT/$name.git"
  URL="file://$TEST_ROOT/$name.git"
  COMMIT="$(git -C "$work" rev-parse HEAD)"
}

list_ext() { # <name> [extra line] : appends an [[extension]] entry for the last make_ext
  mkdir -p "$(dirname "$LIST")"
  [ -f "$LIST" ] || echo 'schemaVersion = 1' > "$LIST"
  printf '\n[[extension]]\nname = "%s"\nurl = "%s"\ntag = "v0.1.0"\ncommit = "%s"\n%s\n' "$1" "$URL" "$COMMIT" "${2:-}" >> "$LIST"
}

fragment() { # <toml> : this extension's core-settings fragment (run inside make_ext's work tree)
  mkdir -p home/.chezmoitemplates
  printf '%s\n' "$1" > home/.chezmoitemplates/core-settings
}

home_files() { (cd "$HOME" && find . -mindepth 1 \( -path ./Development -prune -o -path ./tmp -prune \) -o -print | LC_ALL=C sort | tr '\n' ' '); }

# --- extension fixtures -----------------------------------------------------------------------------------

ext_alpha() { # settings, a shell drop-in and an app row
  fragment 'schemaVersion = 1
[comfyui]
root = "~/alpha-comfy"
modelsDirs = ["/srv/models/a", "/srv/models/shared"]

[[nfsShares]]
server = "nas.example.lan"
export = "/export/a"
mountPoint = "/var/mnt/example/a"'
  mkdir -p home/dot_config/zsh/conf.d apps
  echo 'export ALPHA_LOADED=1' > home/dot_config/zsh/conf.d/alpha.zsh
  echo 'tool|all|formula|alpha-tool|bin:alpha-tool|-|https://example.invalid/alpha|An example tool' > apps/workstation-apps.tsv
}

ext_beta() { # settings that shadow alpha's, and a template that reads core.json
  fragment 'schemaVersion = 1
[comfyui]
root = "~/beta-comfy"
modelsDirs = ["/srv/models/shared", "/srv/models/b"]

[[nfsShares]]
server = "192.0.2.10"
export = "/export/b"
mountPoint = "/var/mnt/example/b"'
  cat > home/dot_config/beta/facts.tmpl <<'EOF'
{{- $core := include (env "DOTFILES_CORE_JSON" | default (joinPath .chezmoi.homeDir ".local/state/dotfiles/core.json")) | fromJson -}}
os={{ $core.os }} extensions={{ join "," $core.extensions }} comfy={{ $core.settings.comfyui.root }}
EOF
}

ext_clash() { mkdir -p home/dot_config && echo 'format = "$all"' > home/dot_config/starship.toml; } # a core target
ext_same_as_alpha() { mkdir -p home/dot_config/zsh/conf.d && echo 'true' > home/dot_config/zsh/conf.d/alpha.zsh; }
ext_bad_value() { fragment 'schemaVersion = 1
[comfyui]
root = "relative/folder"'; }
ext_init_reads_core() { # its chezmoi init template and core-settings read core.json
  cat > home/.chezmoi.toml.tmpl <<'EOF2'
{{- $core := include (env "DOTFILES_CORE_JSON" | default (joinPath .chezmoi.homeDir ".local/state/dotfiles/core.json")) | fromJson -}}
[data]
coreOs = {{ $core.os | quote }}
EOF2
  fragment '{{- $core := include (env "DOTFILES_CORE_JSON") | fromJson -}}
schemaVersion = 1
[comfyui]
root = "~/comfy-{{ $core.os }}"'
}
ext_schema_two() { sed -i.bak 's/^schema = 1$/schema = 2/' dotfiles-ext.toml && rm dotfiles-ext.toml.bak; }
ext_needs_core_two() { sed -i.bak 's/^core = .*/core = ">=2.0.0"/' dotfiles-ext.toml && rm dotfiles-ext.toml.bak; }
ext_pins_core() { printf 'repo = "example/dotfiles"\ntag = "v1.2.0"\ncommit = "%s"\nschema = 1\n' "$PIN" > core.lock; }
ext_commands() { # <name> <runs>... : a manifest declaring the commands, and a bin/dotfiles-<runs> for each that runs
  local c
  { printf 'commands = [%s]\n' "$(printf '"%s", ' $1 | sed 's/, $//')"; cat dotfiles-ext.toml; } > m && mv m dotfiles-ext.toml
  shift
  mkdir -p bin
  for c in "$@"; do
    printf '#!/bin/sh\necho "%s from $DOTFILES_EXT_NAME in $DOTFILES_EXT_DIR, core $DOTFILES_CORE_DIR, facts $DOTFILES_CORE_JSON: $*"\n' "$c" > "bin/dotfiles-$c"
    chmod +x "bin/dotfiles-$c"
  done
}
ext_cmd_openclaw() { ext_commands openclaw openclaw; }
ext_cmd_hello() { ext_commands hello hello; }
ext_cmd_core_names() { ext_commands "status missing" status; } # a core name, and a command with no executable
ext_init_template() { printf '[data]\ngreeting = "hello"\n' > home/.chezmoi.toml.tmpl; } # a chezmoi init template

# --- tests ------------------------------------------------------------------------------------------------

@test "no extensions.toml: list and check say so, and core works alone" {
  run "$CMD" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"core: $CORE at ${CORE_COMMIT:0:7}; not pinned"* ]]
  [[ "$output" == *"no extensions listed in $LIST"* ]]
  run "$CMD" check
  [ "$status" -eq 0 ]
  # the fence step reports under that line; without a list it says it skipped
  [ "${lines[0]}" = "dotfiles: no extensions listed in $LIST: core works alone" ]
  [[ "${lines[1]}" == *"the fence scan is skipped"* ]] || false
  [ "${#lines[@]}" -eq 2 ]
}

@test "apply with two extensions: core first, then each in list order; settings merged, later wins" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext beta ext_beta; list_ext beta
  mkdir -p "$(dirname "$SETTINGS")"
  printf 'schemaVersion = 1\n[comfyui]\nroot = "~/my-comfy"\n' > "$HOME/.config/dotfiles/settings.local.toml"
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles: core v1.2.0 (${CORE_COMMIT:0:7}): applied"* ]]
  [[ "$output" == *"dotfiles: extension alpha v0.1.0 ("*"): applied"* ]]
  [[ "$output" == *"dotfiles: extension beta v0.1.0 ("*"): applied"* ]]
  # core, then alpha, then beta, each in its own chezmoi instance with its own config
  [ -f "$HOME/.config/zsh/dotfiles.zsh" ]
  [ "$(cat "$HOME/.config/alpha/hello")" = "hello from alpha" ]
  [ -f "$HOME/.config/zsh/conf.d/alpha.zsh" ]
  [ -f "$HOME/.config/dotfiles/extensions/alpha/chezmoi.toml" ]
  [ -f "$HOME/.config/dotfiles/extensions/beta/chezmoistate.boltdb" ]
  grep -q -- "--config $HOME/.config/dotfiles/extensions/alpha/chezmoi.toml .* apply" "$TEST_ROOT/chezmoi.log"
  # the order the applies ran in, read off the log: core first, then each extension in list order
  [ "$(sed -n -e 's/^init --apply .*/core/p' -e 's#.*extensions/\([a-z]*\)/chezmoi.toml .* apply$#\1#p' "$TEST_ROOT/chezmoi.log" | tr '\n' ' ')" = "core alpha beta " ]
  # settings: scalars later wins (settings.local.toml over all), value lists union, table lists append
  head -n 1 "$SETTINGS" | grep -qxF '# dotfiles-ext: generated settings file.'
  grep -q 'Sources, later wins: core defaults, extension alpha, extension beta, settings.local.toml' "$SETTINGS"
  run "$REPO/home/dot_local/libexec/dotfiles/executable_settings" show "$SETTINGS"
  [ "$(jq -c '[.comfyui.root, .comfyui.modelsDirs, [.nfsShares[].mountPoint]]' <<<"$output")" \
    = "[\"$HOME/my-comfy\",[\"/srv/models/a\",\"/srv/models/shared\",\"/srv/models/b\"],[\"/var/mnt/example/a\",\"/var/mnt/example/b\"]]" ]
  # core.json, read by beta's template
  [ "$(jq -c '.extensions' "$HOME/.local/state/dotfiles/core.json")" = '["alpha","beta"]' ]
  [ "$(jq -r '.core.release' "$HOME/.local/state/dotfiles/core.json")" = v1.2.0 ]
  grep -q "extensions=alpha,beta comfy=$HOME/my-comfy" "$HOME/.config/beta/facts"
  # alpha's app row, prefixed with its name
  grep -q '^alpha/tool|all|formula|alpha-tool|' "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
}

@test "check reports every shadowed key and which source wins, and writes nothing" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext beta ext_beta; list_ext beta
  run "$CMD" pin
  [ "$status" -eq 0 ]
  mkdir -p "$(dirname "$SETTINGS")"
  printf 'schemaVersion = 1\n[comfyui]\nroot = "~/my-comfy"\n' > "$HOME/.config/dotfiles/settings.local.toml"
  before="$(home_files)"
  run "$CMD" check
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"  comfyui.root: set by extension alpha, extension beta, settings.local.toml; settings.local.toml wins"* ]]
  [[ "$output" != *"modelsDirs: set by"* ]] # lists merge; they are never shadowed
  [[ "$output" == *"no overlap between core and the extensions on this machine"* ]]
  [[ "$output" == *"extension alpha v0.1.0: ok"* ]]
  [ "$(home_files)" = "$before" ]
}

@test "an extension that manages a core target is refused before anything is written" {
  make_ext clash ext_clash; list_ext clash
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"overlap (this machine); no two instances may manage the same target:"* ]]
  [[ "$output" == *"both core and extension clash manage: .config/starship.toml"* ]]
  [ ! -e "$HOME/.config/starship.toml" ]
  [ ! -e "$HOME/.config/dotfiles/extensions/clash" ]
  ! grep -q ' init --apply ' "$TEST_ROOT/chezmoi.log"
}

@test "two extensions that manage the same file are refused, naming both" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext other ext_same_as_alpha; list_ext other
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"both extension alpha and extension other manage: .config/zsh/conf.d/alpha.zsh"* ]]
}

@test "the list refuses a private key that is not true or false" {
  make_ext leaky; list_ext leaky 'private = "yes"'
  run "$CMD" status
  [ "$status" -eq 1 ]
  [[ "$output" == *"private must be true or false"* ]] || false
}

# Built from parts: core's own checkout is scanned too, and must not hold the word these tests list.
FENCE_WORD="zz""probe"
leaky_ext() { echo "a $FENCE_WORD was here" > notes.txt; }

fence_list() { mkdir -p "$HOME/.config/dotfiles"; echo "$FENCE_WORD" > "$HOME/.config/dotfiles/fence.txt"; chmod 600 "$HOME/.config/dotfiles/fence.txt"; }

@test "check scans an extension for fence words, naming file and line but never the word" {
  make_ext leaky leaky_ext; list_ext leaky
  fence_list
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: leaky: notes.txt:1"* ]] || false
  [[ "$output" != *"$FENCE_WORD"* ]] || false
}

@test "apply and ext update never run the fence, even with a list and a leaking extension; check still fails" {
  make_ext leaky leaky_ext; list_ext leaky
  fence_list
  run "$CMD" pin
  [ "$status" -eq 0 ]
  [[ "$output" != *fence* ]] || false
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *fence* ]] || false
  release_ext leaky v0.2.0 leaky_ext
  run "$CMD" ext update leaky v0.2.0 --yes
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *fence* ]] || false
  run "$CMD" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: leaky: notes.txt:1"* ]] || false
}

@test "check skips an extension marked private" {
  make_ext leaky leaky_ext; list_ext leaky 'private = true'
  fence_list
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"fence: no listed word in core"* ]] || false
  [[ "$output" != *leaky:* ]] || false
}

@test "check without a fence list skips the scan; DOTFILES_FENCE_REQUIRED=1 makes that fail" {
  make_ext leaky leaky_ext; list_ext leaky
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"the fence scan is skipped"* ]] || false
  DOTFILES_FENCE_REQUIRED=1 run "$CMD" check
  [ "$status" -eq 1 ]
}

@test "check scans core when no extension is listed" {
  fence_list
  echo "a $FENCE_WORD" > "$CORE/leak.txt"; git -C "$CORE" add leak.txt
  run "$CMD" check
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"fence: core: leak.txt:1"* ]] || false
  git -C "$CORE" rm -qf leak.txt
  run "$CMD" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"fence: no listed word in core"* ]] || false
}

@test "check names only what the fence scanned" {
  make_ext aaa; list_ext aaa
  make_ext bbb; list_ext bbb 'private = true'
  fence_list
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  [[ "$output" == *"fence: no listed word in core, aaa; not scanned: bbb (private)"* ]] || false
  run "$CMD" check --only aaa
  [ "$status" -eq 0 ]
  [[ "$output" == *"fence: no listed word in aaa"* ]] || false
  [[ "$output" != *"in core"* ]] || false
  run "$CMD" check --only bbb
  [[ "$output" == *"fence: nothing was scanned; not scanned: bbb (private)"* ]] || false
}

@test "dotfiles fence runs core's scan on a folder" {
  fence_list
  mkdir "$TEST_ROOT/f"; git -C "$TEST_ROOT/f" init --quiet; echo "$FENCE_WORD" > "$TEST_ROOT/f/x"; git -C "$TEST_ROOT/f" add x
  run "$CMD" fence "$TEST_ROOT/f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"x:1"* ]] || false
}

@test "check --all-variants checks core under every OS, terminal and install target" {
  make_ext clash ext_clash
  run "$CMD" check --all-variants --extension "$TEST_ROOT/ext-clash"
  [ "$status" -eq 1 ]
  [[ "$output" == *"overlap (linux/ptyxis/host)"* ]]
  make_ext alpha ext_alpha
  run "$CMD" check --all-variants --extension "$TEST_ROOT/ext-alpha"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no overlap between core and the extensions under any OS, terminal or install target"* ]]
}

@test "a bad value names the extension that set it" {
  make_ext bad ext_bad_value; list_ext bad
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"comfyui.root must be an absolute or ~/ folder path, not relative/folder (set by extension bad)"* ]]
  [ ! -e "$SETTINGS" ]
}

@test "a bad value overriding a good one names only the extension whose value won" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext bad ext_bad_value; list_ext bad
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not relative/folder (set by extension bad)"* ]]
  [[ "$output" != *"set by extension alpha"* ]]
}

@test "an extension's init and core-settings templates can read core.json on a first apply" {
  make_ext early ext_init_reads_core; list_ext early
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 0 ]
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  grep -qx "coreOs = \"$os\"" "$HOME/.config/dotfiles/extensions/early/chezmoi.toml"
  [ "$(jq -r '.settings.comfyui.root' "$HOME/.local/state/dotfiles/core.json")" = "$HOME/comfy-$os" ]
}

@test "core.json keeps the toolsets answer and adds the tools it turns on and the old set names still on" {
  mkdir -p "$HOME/.config/chezmoi"
  printf '[data]\ntoolsets = ["cluster-ops", "browser"]\ntoolsetsExclude = ["kubectl", "helm", "argocd"]\n' > "$HOME/.config/chezmoi/chezmoi.toml"
  make_ext alpha; list_ext alpha
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 0 ]
  local json="$HOME/.local/state/dotfiles/core.json"
  [ "$(jq -c '.toolsets' "$json")" = '["cluster-ops","browser"]' ]
  [ "$(jq -c '.toolsetTools | sort' "$json")" = '["browser-automation/agent-browser","cluster-ops/omnictl","cluster-ops/talosctl"]' ]
  [ "$(jq -c '.legacyToolsets | sort' "$json")" = '["browser","talos"]' ]
  [ "$(jq -r '.schemaVersion' "$json")" = 1 ]
}

@test "a core pinned to a release from before the tool set partial still applies, with no tools in core.json" {
  # an older core: no partial, and none of its templates read one
  grep -rlF 'includeTemplate "toolsets-tools" .' "$CORE/home" | while IFS= read -r f; do
    sed 's/includeTemplate "toolsets-tools" \./""/g' "$f" > "$f.x" && mv "$f.x" "$f"
  done
  "${GITC[@]}" -C "$CORE" rm --quiet home/.chezmoitemplates/toolsets-tools
  "${GITC[@]}" -C "$CORE" add -A
  "${GITC[@]}" -C "$CORE" commit --quiet -m "a core from before toolsets-tools"
  make_ext alpha; list_ext alpha
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 0 ]
  local json="$HOME/.local/state/dotfiles/core.json"
  [ "$(jq -c '[.toolsetTools, .legacyToolsets]' "$json")" = '[[],[]]' ]
  [ "$(jq -c '.extensions' "$json")" = '["alpha"]' ]
}

@test "requires: a schema or core release the extension wasn't built for stops the run, naming it" {
  make_ext two ext_schema_two; list_ext two
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"extension two writes core settings schema 2, but this core reads schema 1"* ]]
  rm "$LIST"
  make_ext future ext_needs_core_two; list_ext future
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"extension future requires core >=2.0.0, and this core is v1.2.0"* ]]
}

@test "a hand-written settings.toml is never overwritten: apply says to move it to settings.local.toml" {
  make_ext alpha ext_alpha; list_ext alpha
  mkdir -p "$(dirname "$SETTINGS")"
  printf 'schemaVersion = 1\n' > "$SETTINGS"
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"$SETTINGS was written by hand, and extensions now contribute core settings: move it to $HOME/.config/dotfiles/settings.local.toml"* ]]
  [ "$(cat "$SETTINGS")" = 'schemaVersion = 1' ]
}

ext_root_step() { # a script that skips a root step, as lib/root-steps.sh does
  printf '#!/bin/sh\necho "sudo apt-get install -y foo" >> "$DOTFILES_ROOT_STEPS"\n' > home/run_root-step.sh
}

@test "apply lists the root steps it skipped at the end and exits 3" {
  make_ext alpha ext_root_step; list_ext alpha
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 3 ]
  [[ "$output" == *"dotfiles: extension alpha v0.1.0 ("*"): applied"* ]]
  [[ "$output" == *"skipped steps that need root"*$'\n'"  sudo apt-get install -y foo" ]]
}

@test "apply lists the root steps it skipped even when core's apply fails, and exits 1" {
  # core's apply: one script skips a root step, then a later one fails
  local real
  real="$(PATH="${PATH#"$TEST_ROOT/bin:"}" command -v chezmoi)"
  cat > "$TEST_ROOT/bin/chezmoi" <<EOF
#!/bin/sh
case " \$* " in
  *" init "*"--apply"*) echo "sudo apt-get install -y foo" >> "\$DOTFILES_ROOT_STEPS"; exit 1 ;;
esac
exec "$real" "\$@"
EOF
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"core's chezmoi apply failed"* ]]
  [[ "$output" == *"skipped steps that need root"*$'\n'"  sudo apt-get install -y foo" ]]
}

@test "an extension that can't be fetched is skipped: core and the others apply, and the run exits 1" {
  make_ext alpha ext_alpha; list_ext alpha
  URL="file://$TEST_ROOT/missing.git"; list_ext missing
  run "$CMD" apply
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"extension missing: not fetched from file://$TEST_ROOT/missing.git"* ]]
  [[ "$output" == *"left as it was: an extension was not fetched"* ]]
  [[ "$output" == *"extension alpha v0.1.0 ("*"): applied"* ]]
  [[ "$output" == *"extension missing: skipped, not fetched"* ]]
  [ -f "$HOME/.config/alpha/hello" ]
  [ -f "$HOME/.config/zsh/dotfiles.zsh" ]
  [ ! -e "$HOME/.local/share/dotfiles/extensions/missing" ]
}

@test "a moved tag and local changes in a clone are refused" {
  make_ext alpha ext_alpha; list_ext alpha
  run "$CMD" pin
  [ "$status" -eq 0 ]
  echo change >> "$HOME/.local/share/dotfiles/extensions/alpha/dotfiles-ext.toml"
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"has uncommitted or untracked changes; dotfiles never discards them"* ]]
  git -C "$HOME/.local/share/dotfiles/extensions/alpha" checkout --quiet -- .
  # the tag moves to a new commit upstream; the pinned commit no longer matches it
  "${GITC[@]}" -C "$TEST_ROOT/ext-alpha" commit --quiet --allow-empty -m moved
  "${GITC[@]}" -C "$TEST_ROOT/ext-alpha" tag -f v0.1.0 >/dev/null
  git -C "$TEST_ROOT/ext-alpha" push --quiet --force "$TEST_ROOT/alpha.git" v0.1.0
  rm -rf "$HOME/.local/share/dotfiles/extensions/alpha"
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *"tag v0.1.0 at $URL is "*", not the pinned $COMMIT; the tag moved"* ]]
}

@test "pinsCore: the extension's core.lock moves core's checkout to the pinned release" {
  PIN="$CORE_COMMIT"
  make_ext pinner ext_pins_core; list_ext pinner 'pinsCore = true'
  # core's checkout is on a newer commit; the lock pins v1.2.0
  "${GITC[@]}" -C "$CORE" commit --quiet --allow-empty -m newer
  run "$CMD" status
  [[ "$output" == *"pinned by extension pinner's core.lock"* ]]
  run "$CMD" pin
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(git -C "$CORE" rev-parse HEAD)" = "$CORE_COMMIT" ]
  [[ "$output" == *"left branch main (kept as it was) for the pin"* ]]
  [[ "$output" == *"core v1.2.0: at the pin (extension pinner's core.lock)"* ]]
  # a dirty core checkout is never moved
  "${GITC[@]}" -C "$CORE" switch --quiet main
  echo x > "$CORE/untracked"
  run "$CMD" pin
  [ "$status" -eq 1 ]
  [[ "$output" == *"$CORE has uncommitted or untracked changes"* ]]
}

@test "add fetches at the tag's commit, shows the scripts, and lists it last; pin and remove edit the entry" {
  make_ext alpha ext_alpha
  mkdir -p "$TEST_ROOT/ext-alpha/home/.chezmoiscripts"
  run "$CMD" ext add "$URL"
  [ "$status" -eq 2 ]
  run "$CMD" ext add "$URL@v0.1.0" </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"no terminal to confirm on"* ]]
  [ ! -e "$LIST" ]
  run "$CMD" ext add "$URL@v0.1.0" --yes
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"extension alpha: $URL v0.1.0 ($COMMIT)"* ]]
  [[ "$output" == *"runs no scripts"* ]]
  grep -qx "commit = \"$COMMIT\"" "$LIST"
  [ "$(git -C "$HOME/.local/share/dotfiles/extensions/alpha" rev-parse HEAD)" = "$COMMIT" ]
  run "$CMD" ext add "$URL@v0.1.0" --yes
  [[ "$output" == *"an extension named alpha is already listed"* ]]
  # a new release, then pin moves the entry to it
  echo more >> "$TEST_ROOT/ext-alpha/home/dot_config/alpha/hello"
  "${GITC[@]}" -C "$TEST_ROOT/ext-alpha" commit --quiet -am v0.2.0
  "${GITC[@]}" -C "$TEST_ROOT/ext-alpha" tag -a v0.2.0 -m v0.2.0
  git -C "$TEST_ROOT/ext-alpha" push --quiet "$TEST_ROOT/alpha.git" v0.2.0
  run "$CMD" pin alpha v0.2.0
  echo "$output"
  [ "$status" -eq 0 ]
  grep -qx 'tag = "v0.2.0"' "$LIST"
  grep -qx "commit = \"$(git -C "$TEST_ROOT/ext-alpha" rev-parse HEAD)\"" "$LIST"
  run "$CMD" status
  [[ "$output" == *"1. alpha v0.2.0 ("*"alpha.git: at ${COMMIT}, not the pin"* ]]
  run "$CMD" ext remove alpha
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing else was deleted"* ]]
  ! grep -q alpha "$LIST"
  [ -d "$HOME/.local/share/dotfiles/extensions/alpha" ]
}

# release_ext <name> <tag> [setup function] : commits a change (and the function's) in the extension's work tree,
# tags it and pushes the tag to its bare repo
release_ext() {
  local work="$TEST_ROOT/ext-$1"
  echo "$2" >> "$work/home/dot_config/$1/hello"
  if [ -n "${3:-}" ]; then (cd "$work" && "$3"); fi
  "${GITC[@]}" -C "$work" add -A
  "${GITC[@]}" -C "$work" commit --quiet -m "$2"
  "${GITC[@]}" -C "$work" tag -a "$2" -m "$2"
  git -C "$work" push --quiet "$TEST_ROOT/$1.git" "$2"
}
script_one() { mkdir -p home/.chezmoiscripts && echo 'echo one' > home/.chezmoiscripts/run_one.sh; }
script_two() { echo 'echo changed' > home/.chezmoiscripts/run_one.sh && echo 'echo two' > home/.chezmoiscripts/run_two.sh; }

@test "ext update moves an extension to a new tag in place, keeping its entry, and shows the script changes" {
  PIN="$CORE_COMMIT"
  make_ext gamma script_one
  run "$CMD" ext add "$URL@v0.1.0" --yes
  [ "$status" -eq 0 ]
  make_ext delta ext_pins_core
  run "$CMD" ext add "$URL@v0.1.0" --pins-core --yes
  [ "$status" -eq 0 ]
  echo '# a comment kept by the edit' >> "$LIST"
  clones="$HOME/.local/share/dotfiles/extensions"
  release_ext gamma v0.2.0 script_two
  new="$(git -C "$TEST_ROOT/ext-gamma" rev-parse HEAD)"
  # usage, an unknown name and a tag that does not resolve leave everything as it was
  cp "$LIST" "$TEST_ROOT/before.toml"
  run "$CMD" ext update gamma
  [ "$status" -eq 2 ]
  run "$CMD" ext update gamma latest
  [ "$status" -eq 2 ]
  run "$CMD" ext update nope v0.2.0 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"no extension named nope"* ]]
  run "$CMD" ext update gamma v9.9.9 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"no tag v9.9.9"* ]]
  run "$CMD" ext update gamma v0.2.0 </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"no terminal to confirm on"* ]]
  cmp "$LIST" "$TEST_ROOT/before.toml"
  [ "$(git -C "$clones/gamma" rev-parse HEAD)" != "$new" ]
  # the update itself
  run "$CMD" ext update gamma v0.2.0 --yes
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"update v0.1.0 -> v0.2.0"* ]]
  [[ "$output" == *"changed: .chezmoiscripts/run_one.sh"* ]]
  [[ "$output" == *"new:     .chezmoiscripts/run_two.sh"* ]]
  [[ "$output" == *"run dotfiles apply"* ]]
  [ "$(git -C "$clones/gamma" rev-parse HEAD)" = "$new" ]
  [ "$(ls "$clones")" = "$(printf 'delta\ngamma')" ]
  [ "$(diff "$TEST_ROOT/before.toml" "$LIST" | grep -c '^[<>]')" -eq 4 ] # tag and commit lines only
  grep -qx 'tag = "v0.2.0"' "$LIST"
  grep -qx "commit = \"$new\"" "$LIST"
  grep -qx '# a comment kept by the edit' "$LIST"
  run "$CMD" ext list
  [[ "$output" == "1. gamma v0.2.0"*"2. delta v0.1.0"*"pins core"* ]]
  # a pinsCore extension's new release must still carry a core.lock
  release_ext delta v0.2.0
  git -C "$TEST_ROOT/ext-delta" rm --quiet core.lock
  "${GITC[@]}" -C "$TEST_ROOT/ext-delta" commit --quiet -m nolock
  "${GITC[@]}" -C "$TEST_ROOT/ext-delta" tag -a v0.3.0 -m v0.3.0
  git -C "$TEST_ROOT/ext-delta" push --quiet "$TEST_ROOT/delta.git" v0.3.0
  run "$CMD" ext update delta v0.3.0 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"has no core.lock"* ]]
  [ "$(ls -A "$clones")" = "$(printf 'delta\ngamma')" ]
  run "$CMD" ext update delta v0.2.0 --yes
  [ "$status" -eq 0 ]
  grep -qx 'pinsCore = true' "$LIST"
  # a dirty clone is never replaced
  echo x > "$clones/gamma/untracked"
  release_ext gamma v0.4.0
  run "$CMD" ext update gamma v0.4.0 --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"uncommitted or untracked changes"* ]]
  grep -qx 'tag = "v0.2.0"' "$LIST"
}

@test "extensions.toml problems are each named, and a URL with credentials is refused" {
  mkdir -p "$(dirname "$LIST")"
  cat > "$LIST" <<'EOF'
schemaVersion = 1
colour = "blue"

[[extension]]
name = "Bad Name"
url = "https://user:secret@example.invalid/x.git"
tag = "latest"
commit = "abc"
EOF
  run "$CMD" status
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *'unknown key "colour"'* ]]
  [[ "$output" == *'name must be lower-case letters, digits and -'* ]]
  [[ "$output" == *'url must not carry a user name or token'* ]]
  [[ "$output" == *'tag must be a release tag such as v1.2.0, not "latest"'* ]]
  [[ "$output" == *'commit must be the tag'\''s full 40-character commit SHA'* ]]
  [[ "$output" != *secret* ]]
}

@test "a path = working copy must be clean and at the pin, unless --unpinned" {
  make_ext alpha ext_alpha
  git clone --quiet "$TEST_ROOT/alpha.git" "$HOME/work/alpha"
  list_ext alpha 'path = "~/work/alpha"'
  echo local > "$HOME/work/alpha/scratch"
  run "$CMD" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"has uncommitted or untracked changes; commit or stash them, or use --unpinned"* ]]
  run "$CMD" check --unpinned
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "--only and --core pick what apply applies; core's own inputs are written only with core" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext beta ext_beta; list_ext beta
  run "$CMD" apply --only beta
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles: extension beta v0.1.0 ("*"): applied"* ]]
  [[ "$output" != *"applying core"* ]]
  [[ "$output" != *"applying extension alpha"* ]]
  [[ "$output" == *"core settings or app rows from the extensions changed; dotfiles apply --core writes them and applies core"* ]]
  [ "$(cat "$HOME/.config/beta/hello")" = "hello from beta" ]
  [ ! -e "$HOME/.config/alpha" ]
  [ ! -e "$HOME/.config/dotfiles/extensions/alpha" ]
  [ ! -e "$SETTINGS" ]
  [ ! -e "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv" ]
  ! grep -q ' init --apply ' "$TEST_ROOT/chezmoi.log"
  grep -q "extensions=alpha,beta" "$HOME/.config/beta/facts" # core.json still names every listed extension
  run "$CMD" apply --core
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles: core v1.2.0 (${CORE_COMMIT:0:7}): applied"* ]]
  [[ "$output" != *"extension beta v0.1.0 ("*"): applied"* ]]
  [ -f "$HOME/.config/zsh/dotfiles.zsh" ]
  head -n 1 "$SETTINGS" | grep -qxF '# dotfiles-ext: generated settings file.'
  grep -q '^alpha/tool|' "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
  [ ! -e "$HOME/.config/alpha" ]
  run "$CMD" apply --core --only alpha
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles: core v1.2.0 ("*"): applied"* ]]
  [[ "$output" == *"dotfiles: extension alpha v0.1.0 ("*"): applied"* ]]
  [ "$(cat "$HOME/.config/alpha/hello")" = "hello from alpha" ]
  run "$CMD" apply --only nosuch
  [ "$status" -eq 2 ]
  [[ "$output" == *"--only nosuch: no extension named nosuch in $LIST"* ]]
  run "$CMD" apply --only
  [ "$status" -eq 2 ]
}

@test "an extension's apply records its config template's hash: no template-changed warning, a real change still regenerates" {
  local warn="config file template has changed" real="$HOME/.config/dotfiles/extensions/tmpl/chezmoi.toml"
  local cz=(chezmoi --config "$real" --persistent-state "$HOME/.config/dotfiles/extensions/tmpl/chezmoistate.boltdb")
  make_ext tmpl ext_init_template; list_ext tmpl
  run "$CMD" apply --only tmpl
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  grep -qx 'greeting = "hello"' "$real"
  # the extension's own chezmoi, with its own config and state, is quiet, as is the next apply
  run "${cz[@]}" --source "$HOME/.local/share/dotfiles/extensions/tmpl" status
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  run "$CMD" apply --only tmpl
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  # a release that changes the template: chezmoi still sees the change, and apply regenerates the config quietly
  printf '[data]\ngreeting = "hi"\n' > "$TEST_ROOT/ext-tmpl/home/.chezmoi.toml.tmpl"
  "${GITC[@]}" -C "$TEST_ROOT/ext-tmpl" commit --quiet -am v0.2.0
  "${GITC[@]}" -C "$TEST_ROOT/ext-tmpl" tag -a v0.2.0 -m v0.2.0
  git -C "$TEST_ROOT/ext-tmpl" push --quiet "$TEST_ROOT/tmpl.git" v0.2.0
  run "${cz[@]}" --source "$TEST_ROOT/ext-tmpl" status
  [[ "$output" == *"$warn"* ]]
  run "$CMD" pin tmpl v0.2.0
  [ "$status" -eq 0 ]
  run "$CMD" apply --only tmpl </dev/null
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  grep -qx 'greeting = "hi"' "$real"
  run "${cz[@]}" --source "$HOME/.local/share/dotfiles/extensions/tmpl" status
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  # a release that drops the template: the recorded hash goes with it, so chezmoi stays quiet
  "${GITC[@]}" -C "$TEST_ROOT/ext-tmpl" rm --quiet home/.chezmoi.toml.tmpl
  "${GITC[@]}" -C "$TEST_ROOT/ext-tmpl" commit --quiet -m v0.3.0
  "${GITC[@]}" -C "$TEST_ROOT/ext-tmpl" tag -a v0.3.0 -m v0.3.0
  git -C "$TEST_ROOT/ext-tmpl" push --quiet "$TEST_ROOT/tmpl.git" v0.3.0
  run "$CMD" pin tmpl v0.3.0
  [ "$status" -eq 0 ]
  run "$CMD" apply --only tmpl </dev/null
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
  run "${cz[@]}" --source "$HOME/.local/share/dotfiles/extensions/tmpl" status
  [ "$status" -eq 0 ]
  [[ "$output" != *"$warn"* ]]
}

@test "check and apply --only count only the overlaps a target is part of" {
  make_ext alpha ext_alpha; list_ext alpha
  make_ext other ext_same_as_alpha; list_ext other
  make_ext beta ext_beta; list_ext beta
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"both extension alpha and extension other manage: .config/zsh/conf.d/alpha.zsh"* ]]
  run "$CMD" check --only beta
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no overlap with extension beta on this machine"* ]]
  [[ "$output" == *"extension beta v0.1.0: ok"* ]]
  [[ "$output" != *"extension alpha v0.1.0: ok"* ]]
  run "$CMD" check --only other
  [ "$status" -eq 1 ]
  [[ "$output" == *"both extension alpha and extension other manage"* ]]
  run "$CMD" apply --only beta
  [ "$status" -eq 0 ]
  [ -f "$HOME/.config/beta/hello" ]
}

@test "pin and status take --only and --core" {
  make_ext alpha; list_ext alpha
  make_ext beta; list_ext beta
  run "$CMD" pin --only alpha
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"extension alpha v0.1.0: at the pin"* ]]
  [[ "$output" != *"core"* ]]
  [ -d "$HOME/.local/share/dotfiles/extensions/alpha" ]
  [ ! -e "$HOME/.local/share/dotfiles/extensions/beta" ]
  run "$CMD" status --only beta
  [ "$status" -eq 0 ]
  [ "$output" = "2. beta v0.1.0 (${COMMIT:0:7}) $URL: not fetched" ]
  run "$CMD" status --core
  [ "$output" = "dotfiles: core: $CORE at ${CORE_COMMIT:0:7}; not pinned" ]
  run "$CMD" status bogus
  [ "$status" -eq 2 ]
}

@test "dotfiles openclaw runs core's lib/openclaw.sh and says on stderr that it is deprecated; help says core's runs" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  run "$CMD" help
  [[ "$output" == *"openclaw          check | apply [--add-missing] [--roles]"* ]] || false
  [[ "$output" == *"openclaw is deprecated: core's openclaw runs (deprecated, gone in v2.0.0)"* ]] || false
  # no policy folder: silent, exit 0 (the default folder under the throwaway HOME does not exist)
  OPENCLAW_CHEZMOI_ARGS="--source $CORE --config $HOME/none.toml" DOTFILES_EXT_CORE_DIR="$CORE" run --separate-stderr "$CMD" openclaw check
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$stderr" = "dotfiles: openclaw: deprecated; core v2.0.0 drops dotfiles openclaw. Carry it in an extension instead (docs/workstation-apps.md#openclaw-is-deprecated)" ]
  DOTFILES_EXT_CORE_DIR="$CORE" run "$CMD" openclaw apply --nope
  [ "$status" -eq 2 ]
  make_ext alpha ext_cmd_hello; list_ext alpha
  run "$CMD" pin
  run "$CMD" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"commands: core's openclaw runs (deprecated, gone in v2.0.0)"* ]] || false
  OPENCLAW_CHEZMOI_ARGS="--source $CORE --config $HOME/none.toml" DOTFILES_EXT_CORE_DIR="$CORE" run --separate-stderr "$CMD" openclaw check
  [ "$status" -eq 0 ]
  [[ "$stderr" == "dotfiles: openclaw: deprecated;"* ]] || false
}

@test "an extension that declares openclaw takes the command from core; check and help say which runs" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  make_ext alpha ext_cmd_openclaw; list_ext alpha
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run --separate-stderr "$CMD" openclaw a 'b c'
  [ "$status" -eq 0 ]
  [ "$output" = "openclaw from alpha in $HOME/.local/share/dotfiles/extensions/alpha, core $CORE, facts $HOME/.local/state/dotfiles/core.json: a b c" ]
  [ -z "$stderr" ]
  run "$CMD" check
  [ "$status" -eq 0 ]
  [[ "$output" == *"commands: extension alpha's openclaw runs; core's is deprecated and gone in v2.0.0"* ]] || false
  [[ "$output" != *"hidden by core"* ]] || false
  run "$CMD" help
  [[ "$output" == *"openclaw is deprecated: extension alpha's openclaw runs; core's is deprecated and gone in v2.0.0"* ]] || false
  [[ "$output" == *"  openclaw          (extension alpha)"* ]] || false
}

@test "an extension's command: dotfiles <name> runs its bin/dotfiles-<name>, and help names the extension" {
  make_ext alpha ext_cmd_hello; list_ext alpha
  run "$CMD" hello
  [ "$status" -eq 2 ]
  [[ "$output" == *"an extension that isn't fetched yet may add it"* ]]
  run "$CMD" help
  [[ "$output" == *"(not fetched yet, so not listed: alpha; dotfiles pin fetches them)"* ]]
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" hello a 'b c'
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "hello from alpha in $HOME/.local/share/dotfiles/extensions/alpha, core $CORE, facts $HOME/.local/state/dotfiles/core.json: a b c" ]
  run "$CMD" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Extension commands"*$'\n  hello             (extension alpha)'* ]]
  run "$CMD" ext list
  [ "$output" = "1. alpha v0.1.0 (${COMMIT:0:7}) $URL"$'\n'"   test extension alpha; commands: hello" ]
  run "$CMD" check
  [ "$status" -eq 0 ]
  run "$CMD" nosuch
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown command 'nosuch' (try dotfiles help)"* ]]
}

@test "an extension whose fetched manifest doesn't read is named as such, not as unfetched" {
  make_ext alpha ext_cmd_hello; list_ext alpha
  run "$CMD" pin
  [ "$status" -eq 0 ]
  m="$HOME/.local/share/dotfiles/extensions/alpha/dotfiles-ext.toml"
  sed -i.bak 's/^commands = .*/commands = "hello"/' "$m" && rm "$m.bak"
  grep -qx 'commands = "hello"' "$m"
  run "$CMD" hello
  echo "$output"
  [ "$status" -eq 2 ]
  [[ "$output" == *"an extension whose dotfiles-ext.toml doesn't read may add it (dotfiles check names the problem)"* ]]
  [[ "$output" != *"isn't fetched yet"* ]]
  run "$CMD" help
  [[ "$output" == *"(manifest doesn't read, so not listed: alpha; dotfiles check names the problem)"* ]]
  [[ "$output" != *"not fetched yet"* ]]
  run "$CMD" ext list
  [ "$output" = "1. alpha v0.1.0 (${COMMIT:0:7}) $URL"$'\n'"   its dotfiles-ext.toml doesn't read (dotfiles check names the problem)" ]
}

@test "core's commands win a clash; a command with no executable, or declared twice, fails check" {
  make_ext gamma ext_cmd_core_names; list_ext gamma
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"core: $CORE at"* ]]
  [[ "$output" != *"status from gamma"* ]]
  run "$CMD" help
  [[ "$output" == *"  status            (extension gamma; hidden: core's status always runs)"* ]]
  run "$CMD" check
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"extension gamma: its command status is hidden by core's status, which always wins"* ]]
  [[ "$output" == *"extension gamma declares the command missing, but has no executable bin/dotfiles-missing"* ]]
  run "$CMD" missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"no executable bin/dotfiles-missing"* ]]
  rm "$LIST"
  make_ext alpha ext_cmd_hello; list_ext alpha
  make_ext beta ext_cmd_hello; list_ext beta
  run "$CMD" pin
  [ "$status" -eq 0 ]
  run "$CMD" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"extensions alpha and beta both declare the command hello; only one may"* ]]
  run "$CMD" apply
  [ "$status" -eq 1 ]
  ! grep -q ' init --apply ' "$TEST_ROOT/chezmoi.log"
  run "$CMD" hello
  [ "$status" -eq 1 ]
  [[ "$output" == *"extensions alpha and beta both declare the command hello"* ]]
}

@test "a manifest's commands must be a list of command names" {
  bad_commands() { { echo 'commands = "hello"'; cat dotfiles-ext.toml; } > m && mv m dotfiles-ext.toml; }
  make_ext alpha bad_commands; list_ext alpha
  run "$CMD" apply
  [ "$status" -eq 1 ]
  [[ "$output" == *'dotfiles-ext.toml: commands must be a list of command names (lower-case letters, digits and -), not "hello"'* ]]
}

@test "the old name dotfiles-ext still works for one release, and says on stderr what replaces it" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  local old="$REPO/home/dot_local/bin/executable_dotfiles-ext"
  make_ext alpha
  run --separate-stderr "$old" add "$URL@v0.1.0" --yes
  [ "$status" -eq 0 ]
  [ "$stderr" = "dotfiles-ext: deprecated, and gone in the next release; use: dotfiles ext add $URL@v0.1.0 --yes" ]
  grep -q 'name = "alpha"' "$LIST"
  run --separate-stderr "$old" list
  [ "$status" -eq 0 ]
  [ "$stderr" = "dotfiles-ext: deprecated, and gone in the next release; use: dotfiles status" ]
  local want="$output"
  run --separate-stderr "$CMD" status
  [ "$output" = "$want" ]
  run --separate-stderr "$old" check
  [ "$status" -eq 0 ]
  [[ "$stderr" == "dotfiles-ext: deprecated, and gone in the next release; use: dotfiles check"* ]]
  [[ "$output" == *"extension alpha v0.1.0: ok"* ]]
  run --separate-stderr "$old" remove alpha
  [ "$status" -eq 0 ]
  [ "$stderr" = "dotfiles-ext: deprecated, and gone in the next release; use: dotfiles ext remove alpha" ]
  ! grep -q alpha "$LIST"
  run "$old" bogus
  [ "$status" -eq 2 ]
  run "$old"
  [ "$status" -eq 2 ]
}

# Intent: DOP-127 answer, move 2: an apply from a shell with a stricter umask neither stops at a file edited since
# the last apply nor leaves managed files owner-only.
ext_create_once() { echo "as first written" > home/dot_config/notes/create_USER.md; }

@test "apply under umask 077 keeps an edited create-once file and leaves managed files readable" {
  make_ext notes ext_create_once; list_ext notes
  umask 022
  run "$CMD" apply
  [ "$status" -eq 0 ]
  echo "a line added since" >> "$HOME/.config/notes/USER.md"
  umask 077
  run "$CMD" apply </dev/null
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.config/notes/USER.md")" = "as first written"$'\n'"a line added since" ]
  # the folder, a core file and both extension files
  [ -n "$(find "$HOME/.config" -prune -perm 755)" ]
  [ -n "$(find "$HOME/.config/zsh/dotfiles.zsh" -perm 644)" ]
  [ -n "$(find "$HOME/.config/notes/hello" -perm 644)" ]
  [ -n "$(find "$HOME/.config/notes/USER.md" -perm 644)" ]
||||||| parent of cb5475a (feat(drift): let an extension report its own drift rows)

# --- extension drift: an extension's drift command prints rows after core's (docs/extensions.md) -----------

ext_drift_rows() { # a drift command that prints one row of its own and the environment it was given
  mkdir -p bin
  printf 'drift = "bin/drift"\n' | cat - dotfiles-ext.toml > m && mv m dotfiles-ext.toml
  cat > bin/drift <<'HOOK'
#!/bin/sh
printf 'video-stale\t%s\tre-run the encoder setup\n' "$DOTFILES_EXT_NAME"
printf 'video-env\t%s\t%s %s %s\n' "$DOTFILES_EXT_NAME" "$DOTFILES_CORE_DIR" "$DOTFILES_CORE_JSON" "$DOTFILES_EXT_DIR"
HOOK
  chmod +x bin/drift
}
ext_drift_fails() { ext_drift_rows; printf '#!/bin/sh\necho "boom: encoder missing" >&2\necho "video-stale\tx\ty"\nexit 3\n' > bin/drift; }
ext_drift_malformed() { ext_drift_rows; printf '#!/bin/sh\nprintf "video-ok\\tt\\ta\\nonly two\\tfields\\n"\n' > bin/drift; }

core_drift_row() { # one finding core's own drift prints: a stray file in a watched folder that no source owns
  mkdir -p "$HOME/.config/ghostty" && echo x > "$HOME/.config/ghostty/stray"
}

drift_run() { DRIFT_CHEZMOI_ARGS="--source $CORE --config $HOME/none.toml" DOTFILES_EXT_CORE_DIR="$CORE" run --separate-stderr "$CMD" drift "$@"; }

@test "drift: a listed extension's rows come after core's, with the environment extension commands get" {
  bats_require_minimum_version 1.5.0
  make_ext video ext_drift_rows; list_ext video
  run "$CMD" pin
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  core_drift_row
  drift_run
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<<"$output")" -ge 3 ]
  first="$(grep -n '^untracked-config' <<<"$output" | head -1 | cut -d: -f1)"
  mine="$(grep -n '^video-stale' <<<"$output" | cut -d: -f1)"
  [ -n "$first" ] && [ "$first" -lt "$mine" ]
  [[ "$output" == *$'video-stale\tvideo\tre-run the encoder setup'* ]] || false
  [[ "$output" == *$'video-env\tvideo\t'"$CORE $HOME/.local/state/dotfiles/core.json $HOME/.local/share/dotfiles/extensions/video"* ]] || false
  # the summary counts them, and --json carries them
  drift_run --summary
  [[ "$output" == "dotfiles: "*" changes not codified - run /codify" ]] || false
  drift_run --json
  [ "$(jq '[.[] | select(.kind | startswith("video-"))] | length' <<<"$output")" -eq 2 ]
}

@test "drift: a hook that fails or prints a malformed line gives one row naming the extension, and drift still exits 0" {
  bats_require_minimum_version 1.5.0
  make_ext video ext_drift_fails; list_ext video
  make_ext broken ext_drift_malformed; list_ext broken
  run "$CMD" pin
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  drift_run
  [ "$status" -eq 0 ]
  [ "$(grep -c $'^ext-drift\tvideo\t' <<<"$output")" -eq 1 ]
  [[ "$output" == *$'ext-drift\tvideo\tits drift command failed (boom: encoder missing)'* ]] || false
  [ "$(grep -c $'^ext-drift\tbroken\t' <<<"$output")" -eq 1 ]
  [[ "$output" == *$'ext-drift\tbroken\tprinted a malformed line'* ]] || false
  # a failed hook's own rows are dropped, and so are the good rows before a malformed line
  ! grep -q '^video-stale' <<<"$output"
  ! grep -q '^video-ok' <<<"$output"
}

@test "drift: an extension with no drift command changes nothing; one that was not fetched is skipped" {
  bats_require_minimum_version 1.5.0
  core_drift_row
  drift_run
  before="$output"
  make_ext plain; list_ext plain
  make_ext video ext_drift_rows; list_ext video
  run "$CMD" pin
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  rm -rf "$HOME/.local/share/dotfiles/extensions/video"
  drift_run
  [ "$status" -eq 0 ]
  [ "$output" = "$before" ]
  [[ "$stderr" == *"extension video: not fetched, so its drift is skipped"* ]] || false
}
