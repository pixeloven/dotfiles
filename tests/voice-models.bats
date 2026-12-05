#!/usr/bin/env bats
# The voice tool set's model files (lib/voice-models.sh) and their apply script. Nothing large is downloaded:
# the "models" are small files served from a file:// URL, and HOME is a throwaway folder.

REPO="$BATS_TEST_DIRNAME/.."

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TMP="$(mktemp -d "${tmp%/}/voice-models-XXXXXXXX")"
  export HOME="$TMP/home"
  unset CI
  mkdir -p "$HOME" "$TMP/repo/lib" "$TMP/srv"
  cp "$REPO/lib/voice-models.sh" "$TMP/repo/lib/"
  : > "$TMP/repo/lib/voice-models.txt"
}

teardown() { rm -rf "$TMP"; }

sum() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }

# model <path under $HOME> [<sha256>] : a small served file and its table line (pinned to its own sum unless given)
model() {
  local f="$TMP/srv/${1##*/}"
  printf 'model %s\n' "$1" > "$f"
  printf 'model %s %s file://%s\n' "$1" "${2:-$(sum "$f")}" "$f" >> "$TMP/repo/lib/voice-models.txt"
}

@test "the committed table pins each model the voice helpers look for, by an immutable URL and a sha256" {
  run awk '$1 == "model" { print $2 }' "$REPO/lib/voice-models.txt"
  [ "$output" = ".local/share/whisper/ggml-large-v3-turbo-q5_0.bin
.local/share/kokoro/kokoro-v1.0.onnx
.local/share/kokoro/voices-v1.0.bin" ]
  # The defaults dictate and speak-alert read
  grep -q 'share/whisper/ggml-large-v3-turbo-q5_0.bin' "$REPO/home/dot_local/bin/executable_dictate"
  grep -q 'share/kokoro/kokoro-v1.0.onnx' "$REPO/home/dot_claude/hooks/executable_speak-alert.sh"
  grep -q 'share/kokoro/voices-v1.0.bin' "$REPO/home/dot_claude/hooks/executable_speak-alert.sh"
  run awk '$1 == "model" && ($3 !~ /^[0-9a-f]{64}$/ || $4 !~ /^https:\/\//) { print }' "$REPO/lib/voice-models.txt"
  [ -z "$output" ]
  # Hugging Face by commit, never by a branch
  run awk '$1 == "model" && $4 ~ /huggingface/ && $4 !~ /\/resolve\/[0-9a-f]{40}\// { print }' "$REPO/lib/voice-models.txt"
  [ -z "$output" ]
}

@test "missing models download into place once their sha256 matches" {
  model .local/share/whisper/a.bin
  model .local/share/kokoro/b.onnx
  run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.local/share/whisper/a.bin")" = "model .local/share/whisper/a.bin" ]
  [ "$(cat "$HOME/.local/share/kokoro/b.onnx")" = "model .local/share/kokoro/b.onnx" ]
  [ -z "$(find "$HOME" -name '.*.??????')" ]
}

@test "a model already present is left alone, even one that differs from the pin" {
  model .local/share/kokoro/b.onnx
  mkdir -p "$HOME/.local/share/kokoro"
  printf 'my own\n' > "$HOME/.local/share/kokoro/b.onnx"
  run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.local/share/kokoro/b.onnx")" = "my own" ]
  [[ "$output" != *downloading* ]] || false
}

@test "a download with the wrong sha256 is not installed, and the others still are" {
  model .local/share/whisper/a.bin 0000000000000000000000000000000000000000000000000000000000000000
  model .local/share/kokoro/b.onnx
  run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.bin failed its sha256 check"* ]] || false
  [ ! -e "$HOME/.local/share/whisper/a.bin" ]
  [ -z "$(find "$HOME" -name '.a.bin.*')" ]
  [ -f "$HOME/.local/share/kokoro/b.onnx" ]
}

@test "a failed download installs nothing and fails" {
  printf 'model .local/share/whisper/a.bin %s file://%s/nothing\n' "$(printf '0%.0s' $(seq 64))" "$TMP/srv" > "$TMP/repo/lib/voice-models.txt"
  run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not fetch"* ]] || false
  [ -z "$(find "$HOME" -type f)" ]
}

@test "with CI set it downloads nothing" {
  model .local/share/whisper/a.bin
  CI=true run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 0 ]
  [[ "$output" == *"CI is set"* ]] || false
  [ ! -e "$HOME/.local/share/whisper" ]
}

@test "the apply script runs only with the voice set on, only on Linux, and only in the box for a distrobox target" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  local t="$REPO/home/.chezmoiscripts/run_after_65-voice-models.sh.tmpl" out
  render_step() { chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template --override-data "$1" < "$t"; }
  [ -z "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["aws"]}')" ]
  [ -z "$(render_step '{"chezmoi":{"os":"darwin"},"toolsets":["voice"]}')" ]
  [ -z "$(render_step '{"chezmoi":{"os":"linux"},"opsTools":false}')" ]
  [ -n "$(render_step '{"chezmoi":{"os":"linux"},"opsTools":true}')" ]
  out="$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"installTarget":"host"}')"
  [[ "$out" == *'lib/voice-models.sh" ensure'* ]] || false
  [[ "$out" != *containerenv* ]] || false
  render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"installTarget":"distrobox"}' > "$TMP/step.sh"
  DOTFILES_CONTAINER_MARKER="$TMP/no-box" run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"the voice models download in the box"* ]] || false
  ! command -v shellcheck >/dev/null || shellcheck "$TMP/step.sh"
}
