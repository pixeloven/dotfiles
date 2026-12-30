#!/usr/bin/env bats
# DEPRECATED with lib/operator-home.sh: gone in core v2.0.0 (docs/operator-home.md#deprecated).
# The classic Operator home (lib/operator-home.sh), for the maintainer's ask to set up a new one on a machine that
# opts in and never touch an existing one. It runs against a real copy of the public fork: a bare clone of
# $OPERATOR_HOME_TEST_FORK (default: GitHub), made once per run. HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."
TMPL="$REPO/home/.chezmoiscripts/run_after_61-operator-home.sh.tmpl"

setup_file() {
  git clone --quiet --bare "${OPERATOR_HOME_TEST_FORK:-https://github.com/pixeloven/operator.git}" "$BATS_FILE_TMPDIR/fork.git"
}

setup() {
  TMP="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$TMP/home" OPERATOR_HOME_REMOTE="$BATS_FILE_TMPDIR/fork.git"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME"
  OP="$HOME/Development/operator-quick"
  LAUNCHER="$HOME/.local/bin/operator"
  PIN="$(awk '$1 == "commit" { print $2 }' "$REPO/lib/operator-home.txt")"
}

teardown() { rm -rf "$TMP"; }

install() { "$REPO/lib/operator-home.sh" "$OP"; }
check() { "$REPO/lib/operator-home.sh" check "$OP"; }

# Every path under <dir> with its content's checksum, so any write, new file or removal shows.
snapshot() { (cd "$1" && find . -type f -exec cksum {} + && find . ! -type f -print) | LC_ALL=C sort; }

stub_claude() { # records where and with what environment the command opened it
  mkdir -p "$TMP/stub"
  printf '#!/bin/sh\n{ pwd -P; echo "root=$TREEHOUSE_ROOT"; echo "fm=${FM_HOME-unset}${FM_DATA_OVERRIDE-}${FM_TASK_ID-}"; echo "args=$*"; } > "%s/claude.log"\n' "$TMP" > "$TMP/stub/claude"
  chmod +x "$TMP/stub/claude"
}

@test "without the operatorHome key the apply step renders nothing" {
  printf '[data]\n' > "$TMP/chezmoi.toml"
  run chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template < "$TMPL"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the apply step sets up the home at operatorHome, and a failed setup does not fail apply" {
  printf '[data]\noperatorHome = "~/Development/operator-quick"\n' > "$TMP/chezmoi.toml"
  chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template < "$TMPL" > "$TMP/step.sh"
  OPERATOR_HOME_REMOTE="$TMP/no-such-repo" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the next dotfiles apply tries again"* ]] || false
  [ ! -e "$OP" ]
  run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [ -x "$OP/bin/po-theme.sh" ]
  [ -x "$LAUNCHER" ]
}

@test "with installTarget = distrobox the apply step leaves the host alone" {
  printf '[data]\ninstallTarget = "distrobox"\noperatorHome = "~/Development/operator-quick"\n' > "$TMP/chezmoi.toml"
  chezmoi --source "$REPO" --config "$TMP/chezmoi.toml" execute-template < "$TMPL" > "$TMP/step.sh"
  DOTFILES_CONTAINER_MARKER="$TMP/no-marker" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$OP" ]
}

@test "a missing home is cloned at the pin with the operator persona, the crew fence and Herdr" {
  # A caller inside another Operator session: nothing may be written to that session's home.
  export FM_HOME="$TMP/other" FM_DATA_OVERRIDE="$TMP/other/data" FM_CONFIG_OVERRIDE="$TMP/other/config"
  run "$REPO/lib/operator-home.sh" '~/Development/operator-quick'
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/other" ]
  [ "$(git -C "$OP" rev-parse HEAD)" = "$PIN" ]
  [ "$(git -C "$OP" branch --show-current)" = main ]
  [ "$(cat "$OP/config/po-theme")" = operator ]
  [ "$(cat "$OP/config/backend")" = herdr ]
  [ "$(jq -c '.enabledPlugins' "$OP/.claude/settings.local.json")" = '{"crew@pixeloven":false,"infra-skills@pixeloven":false,"planning-skills@pixeloven":false,"identity-skills@pixeloven":false,"language-skills@pixeloven":false}' ]
  env -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE FM_HOME="$OP" "$OP/bin/po-theme.sh" verify
  [ ! -e "$OP/data/secondmates.md" ]
  [ -z "$(find "$HOME/Development" -maxdepth 1 -name '.operator-home.*')" ]
}

@test "the operator command opens only that home, with its own treehouse root" {
  install
  stub_claude
  cd "$TMP"
  FM_HOME=/elsewhere FM_DATA_OVERRIDE=/elsewhere/data FM_TASK_ID=t1 TREEHOUSE_ROOT=/shared PATH="$TMP/stub:$PATH" "$LAUNCHER" --continue
  [ "$(cat "$TMP/claude.log")" = "$OP
root=$HOME/.treehouse-operator
fm=unset
args=--continue" ]
}

@test "a second run writes nothing in the home and never pulls" {
  install
  # What a session leaves behind, a persona changed by hand, and a newer commit on the remote.
  echo '- [ ] a job' > "$OP/data/backlog.md"
  echo nautical > "$OP/config/po-theme"
  git clone --quiet "$OPERATOR_HOME_REMOTE" "$TMP/upstream"
  git -C "$TMP/upstream" -c user.name=t -c user.email=t@example.invalid commit --quiet --allow-empty -m newer
  git clone --quiet --bare "$TMP/upstream" "$TMP/newer.git"
  git -C "$OP" remote set-url origin "$TMP/newer.git"
  before="$(snapshot "$OP")$(snapshot "$HOME/.local/bin")"
  OPERATOR_HOME_REMOTE="$TMP/newer.git" run install
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(snapshot "$OP")$(snapshot "$HOME/.local/bin")" = "$before" ]
}

@test "an existing Operator with secondmates, or a secondmate home, is refused and left alone" {
  git clone --quiet "$OPERATOR_HOME_REMOTE" "$OP"
  local marker
  for marker in data/secondmates.md .fm-secondmate-home; do
    mkdir -p "$OP/data"
    echo venture > "$OP/$marker"
    before="$(snapshot "$OP")"
    run install
    [ "$status" -eq 1 ]
    [[ "$output" == *refusing* ]] || false
    [ "$(snapshot "$OP")" = "$before" ]
    [ ! -e "$LAUNCHER" ]
    run check
    [[ "$output" == $'operator-refused\t'"$OP"$'\t'* ]] || false
    rm "$OP/$marker"
  done
}

@test "a setup that fails leaves no home, so the next run starts again" {
  git init --quiet --bare "$TMP/empty.git"
  OPERATOR_HOME_REMOTE="$TMP/empty.git" run install
  [ "$status" -eq 1 ]
  [ ! -e "$OP" ]
  # The home's own persona script fails when it has nowhere to make its work files.
  TMPDIR="$TMP/no-such-dir" run install
  [ "$status" -eq 1 ]
  [[ "$output" == *"the home's own setup failed"* ]] || false
  [ ! -e "$OP" ]
  [ ! -e "$LAUNCHER" ]
  [ -z "$(find "$HOME/Development" -maxdepth 1 -name '.operator-home.*')" ]
}

@test "a command at ~/.local/bin/operator that dotfiles did not write is kept" {
  mkdir -p "$(dirname "$LAUNCHER")"
  echo mine > "$LAUNCHER"
  run install
  [ "$status" -eq 1 ]
  [ "$(cat "$LAUNCHER")" = mine ]
  run check
  [[ "$output" == $'operator-launcher\t'"$LAUNCHER"$'\tmove it away'* ]] || false
}

@test "check reports a missing home and command, a wrong persona, and nothing when set up" {
  run check
  [ "$(cut -f1 <<<"$output")" = $'operator-missing\noperator-launcher' ]
  # The suggested command is the fix.
  eval "$(head -n 1 <<<"$output" | cut -f3)"
  run check
  [ -z "$output" ]
  echo nautical > "$OP/config/po-theme"
  run check
  [ "$(cut -f1,2 <<<"$output")" = $'operator-persona\t'"$OP/config/po-theme" ]
  eval "$(cut -f3 <<<"$output")"
  run check
  [ -z "$output" ]
  rm "$LAUNCHER"
  run check
  [ "$(cut -f1,2 <<<"$output")" = $'operator-launcher\t'"$LAUNCHER" ]
}
