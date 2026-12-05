#!/usr/bin/env bats
# oh-my-zsh at its pin (lib/oh-my-zsh.sh) and its apply script. Nothing touches the machine's own install: the
# "remote" is a local git repo under $TMP, and HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/oh-my-zsh-XXXXXXXX")"
  export HOME="$TMP/home" OH_MY_ZSH_REMOTE="file://$TMP/srv"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$HOME" "$TMP/repo/lib"
  cp "$REPO/lib/oh-my-zsh.sh" "$TMP/repo/lib/"
  # A fake oh-my-zsh with two commits; the pin is the first, so the tip is never what gets installed.
  git init --quiet -b master "$TMP/srv"
  printf '# first\n' > "$TMP/srv/oh-my-zsh.sh"
  commit "$TMP/srv" first
  PIN="$(git -C "$TMP/srv" rev-parse HEAD)"
  printf '# second\n' > "$TMP/srv/oh-my-zsh.sh"
  commit "$TMP/srv" second
  git -C "$TMP/srv" config uploadpack.allowAnySHA1InWant true
  printf 'remote https://example.invalid/ohmyzsh.git\ncommit %s\n' "$PIN" > "$TMP/repo/lib/oh-my-zsh.txt"
}

teardown() { rm -rf "$TMP"; }

commit() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@example.invalid commit --quiet -m "$2"; }

@test "the committed pin is a full commit hash from oh-my-zsh's own repo" {
  run awk '$1 == "commit" { print $2 }' "$REPO/lib/oh-my-zsh.txt"
  [[ "$output" =~ ^[0-9a-f]{40}$ ]] || false
  run awk '$1 == "remote" { print $2 }' "$REPO/lib/oh-my-zsh.txt"
  [ "$output" = https://github.com/ohmyzsh/ohmyzsh.git ]
}

@test "a missing ~/.oh-my-zsh is cloned at the pinned commit, with the installer's settings" {
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 0 ]
  [ "$(git -C "$HOME/.oh-my-zsh" rev-parse HEAD)" = "$PIN" ]
  [ "$(cat "$HOME/.oh-my-zsh/oh-my-zsh.sh")" = "# first" ]
  [ "$(git -C "$HOME/.oh-my-zsh" config oh-my-zsh.remote)" = origin ]
  [ "$(git -C "$HOME/.oh-my-zsh" config oh-my-zsh.branch)" = master ]
  [ "$(git -C "$HOME/.oh-my-zsh" config remote.origin.url)" = "file://$TMP/srv" ]
  [ "$(git -C "$HOME/.oh-my-zsh" branch --show-current)" = master ]
  # No staging folder is left behind
  [ -z "$(find "$HOME" -maxdepth 1 -name '.oh-my-zsh.*')" ]
}

@test "it never writes ~/.zshrc, whether or not one exists" {
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.zshrc" ]
  rm -rf "$HOME/.oh-my-zsh"
  printf 'my line\n' > "$HOME/.zshrc"
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.zshrc")" = "my line" ]
}

@test "an existing ~/.oh-my-zsh is left alone, even an incomplete one" {
  mkdir -p "$HOME/.oh-my-zsh"
  printf 'mine\n' > "$HOME/.oh-my-zsh/oh-my-zsh.sh"
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.oh-my-zsh/oh-my-zsh.sh")" = mine ]
  [ ! -d "$HOME/.oh-my-zsh/.git" ]
  rm "$HOME/.oh-my-zsh/oh-my-zsh.sh"
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 0 ]
  [[ "$output" == *"has no oh-my-zsh.sh; left alone"* ]] || false
  [ -z "$(ls -A "$HOME/.oh-my-zsh")" ]
}

@test "a pin the remote doesn't have installs nothing and fails" {
  printf 'commit %s\n' 0123456789abcdef0123456789abcdef01234567 > "$TMP/repo/lib/oh-my-zsh.txt"
  run "$TMP/repo/lib/oh-my-zsh.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not fetch"* ]] || false
  [ ! -e "$HOME/.oh-my-zsh" ]
  [ -z "$(find "$HOME" -maxdepth 1 -name '.oh-my-zsh.*')" ]
}

@test "the apply script runs on every target, and only in the box for a distrobox target" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  local t="$REPO/home/.chezmoiscripts/run_after_41-oh-my-zsh.sh.tmpl" out
  render_step() { chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "$1" < "$t"; }
  out="$(render_step '{"installTarget":"host"}')"
  [[ "$out" == *'lib/oh-my-zsh.sh" ensure'* ]] || false
  [[ "$out" != *containerenv* ]] || false
  render_step '{"installTarget":"distrobox"}' > "$TMP/step.sh"
  DOTFILES_CONTAINER_MARKER="$TMP/no-box" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"oh-my-zsh installs from the box"* ]] || false
  [ ! -e "$HOME/.oh-my-zsh" ]
  ! command -v shellcheck >/dev/null || shellcheck "$TMP/step.sh"
}

@test "a failed install warns but never fails the apply" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  printf 'commit %s\n' 0123456789abcdef0123456789abcdef01234567 > "$TMP/repo/lib/oh-my-zsh.txt"
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    --override-data "{\"chezmoi\":{\"workingTree\":\"$TMP/repo\"},\"installTarget\":\"host\"}" \
    < "$REPO/home/.chezmoiscripts/run_after_41-oh-my-zsh.sh.tmpl" > "$TMP/step.sh"
  run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not fetch"* ]] || false
  [[ "$output" == *"the next dotfiles apply tries again"* ]] || false
  [ ! -e "$HOME/.oh-my-zsh" ]
}
