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

@test "the committed table pins each model by an immutable URL and a sha256" {
  run awk '$1 == "model" { print $2 }' "$REPO/lib/voice-models.txt"
  [ "$output" = ".local/share/whisper/ggml-large-v3-turbo-q5_0.bin
.local/share/kokoro/kokoro-v1.0.onnx
.local/share/kokoro/voices-v1.0.bin" ]
  run awk '$1 == "model" && ($3 !~ /^[0-9a-f]{64}$/ || $4 !~ /^https:\/\//) { print }' "$REPO/lib/voice-models.txt"
  [ -z "$output" ]
  # Hugging Face by commit, never by a branch
  run awk '$1 == "model" && $4 ~ /huggingface/ && $4 !~ /\/resolve\/[0-9a-f]{40}\// { print }' "$REPO/lib/voice-models.txt"
  [ -z "$output" ]
}

@test "dictate and speak-alert find their models at the committed table's paths, and only there" {
  mkdir -p "$TMP/bin" "$HOME/.local/bin"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/whisper-cli"
  printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/notify-send"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/parecord"
  printf '#!/bin/sh\nexit 0\n' > "$HOME/.local/bin/speak-kokoro"
  chmod +x "$TMP/bin"/* "$HOME/.local/bin/speak-kokoro"
  local dictate="$REPO/home/dot_local/bin/executable_dictate" alert="$REPO/home/dot_claude/hooks/executable_speak-alert.sh"
  dictate_run() { PATH="$TMP/bin:$PATH" XDG_RUNTIME_DIR="$TMP/run" DICTATE_ENGINE=whisper run env -u DICTATE_MODEL bash "$dictate"; }
  alert_run() { SPEAK_ALERT_ENGINE=kokoro run env -u SPEAK_KOKORO_MODEL -u SPEAK_KOKORO_VOICES bash "$alert" engine; }
  dictate_run
  [[ "$output" == *"(whisper) is not set up"* ]] || false
  alert_run
  [ "$output" = "kokoro not-set-up" ]
  local path
  while read -r path; do mkdir -p "$HOME/${path%/*}" && : > "$HOME/$path"; done \
    < <(awk '$1 == "model" { print $2 }' "$REPO/lib/voice-models.txt")
  dictate_run
  [[ "$output" != *"not set up"* ]] || false
  [[ "$output" == *"could not start recording"* ]] || false
  alert_run
  [[ "$output" == "kokoro ready" || "$output" == "kokoro no-player" ]] || false
}

@test "an interrupted download leaves no partial file behind" {
  model .local/share/whisper/a.bin
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/curl" <<'STUB'
#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = -o ] && { printf partial > "$2"; break; }; shift; done
kill -TERM "$PPID"
exit 1
STUB
  chmod +x "$TMP/bin/curl"
  PATH="$TMP/bin:$PATH" run "$TMP/repo/lib/voice-models.sh" ensure
  [ "$status" -eq 143 ]
  [ ! -e "$HOME/.local/share/whisper/a.bin" ]
  [ -z "$(find "$HOME" -type f)" ]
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
  [ -z "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"toolsetsExclude":["ffmpeg","voiceink","pulseaudio","whisper.cpp"]}')" ]
  [ -n "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"toolsetsExclude":["ffmpeg"]}')" ]
  # voiceink is macOS-only, so it never keeps the Linux models on; with whisper.cpp or pulseaudio on they download.
  [ -z "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"toolsetsExclude":["ffmpeg","pulseaudio","whisper.cpp"]}')" ]
  [ -n "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"toolsetsExclude":["ffmpeg","pulseaudio"]}')" ]
  [ -n "$(render_step '{"chezmoi":{"os":"linux"},"toolsets":["voice"],"toolsetsExclude":["ffmpeg","whisper.cpp"]}')" ]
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

@test "a failed model download warns but never fails the apply" {
  command -v chezmoi >/dev/null || skip "no chezmoi"
  printf 'model .local/share/whisper/a.bin %s file://%s/nothing\n' "$(printf '0%.0s' $(seq 64))" "$TMP/srv" > "$TMP/repo/lib/voice-models.txt"
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    --override-data "{\"chezmoi\":{\"os\":\"linux\",\"workingTree\":\"$TMP/repo\"},\"toolsets\":[\"voice\"]}" \
    < "$REPO/home/.chezmoiscripts/run_after_65-voice-models.sh.tmpl" > "$TMP/step.sh"
  run sh "$TMP/step.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not fetch"* ]] || false
  [[ "$output" == *"the next dotfiles apply tries again"* ]] || false
  [ ! -e "$HOME/.local/share/whisper/a.bin" ]
}
