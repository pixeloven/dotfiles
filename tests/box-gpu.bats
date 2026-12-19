#!/usr/bin/env bats
# lib/distrobox/nvidia-manifests.sh against a fake host (/run/host) and box root in a throwaway dir.
# Nothing here reads or writes the real /etc, the real host, or a real box.

SCRIPT="$BATS_TEST_DIRNAME/../lib/distrobox/nvidia-manifests.sh"

# Permission bits of a file, with GNU (Linux) or BSD (macOS) stat.
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

setup() {
  TMP="$(mktemp -d)"
  export DOTFILES_GPU_HOST_ROOT="$TMP/host" DOTFILES_GPU_BOX_ROOT="$TMP/box" DOTFILES_GPU_CONTAINER_MARKER="$TMP/containerenv"
  touch "$DOTFILES_GPU_CONTAINER_MARKER"
  E="usr/share/egl/egl_external_platform.d"
  mkdir -p "$TMP/host/$E" "$TMP/host/usr/share/vulkan/icd.d" "$TMP/box/$E" "$TMP/box/etc" "$TMP/bin"
  # The host has five NVIDIA EGL manifests; distrobox maps two of them into the box.
  for f in 09_nvidia_wayland2 10_nvidia_wayland 15_nvidia_gbm 20_nvidia_xcb 20_nvidia_xlib; do
    echo "{\"name\": \"$f\"}" > "$TMP/host/$E/$f.json"
  done
  cp "$TMP/host/$E/10_nvidia_wayland.json" "$TMP/host/$E/15_nvidia_gbm.json" "$TMP/box/$E/"
  printf '{\n  "file_format_version" : "1.0.1",\n  "ICD": {\n    "library_path": "/usr/lib64/libGLX_nvidia.so.0",\n    "api_version" : "1.4.351"\n  }\n}\n' \
    > "$TMP/host/usr/share/vulkan/icd.d/nvidia_icd.x86_64.json"
  printf '#!/bin/sh\n' > "$TMP/bin/nvidia-smi"
  printf '#!/bin/sh\n[ "$1" != -n ] || exit "${SUDO_ASKS:-0}"\necho "sudo $*" >> "%s/sudo.log"\nexec "$@"\n' "$TMP" > "$TMP/bin/sudo"
  chmod +x "$TMP/bin/"*
  export PATH="$TMP/bin:$PATH"
}

teardown() { rm -rf "$TMP"; }

@test "in an nvidia box it adds the EGL manifests distrobox misses and a Vulkan manifest by bare name" {
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  for f in 09_nvidia_wayland2 20_nvidia_xcb 20_nvidia_xlib; do
    cmp "$TMP/host/$E/$f.json" "$TMP/box/etc/egl/egl_external_platform.d/$f.json"
  done
  [ ! -e "$TMP/box/etc/egl/egl_external_platform.d/10_nvidia_wayland.json" ]
  grep -q '"library_path": "libGLX_nvidia.so.0"' "$TMP/box/etc/vulkan/icd.d/nvidia_box.json"
  grep -q '"api_version" : "1.4.351"' "$TMP/box/etc/vulkan/icd.d/nvidia_box.json"
}

@test "it is idempotent: a second run writes nothing" {
  "$SCRIPT"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "it does nothing outside a box, or on a host without the NVIDIA driver" {
  rm "$DOTFILES_GPU_CONTAINER_MARKER"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/box/etc/egl" ]
  touch "$DOTFILES_GPU_CONTAINER_MARKER"
  rm "$TMP/host/$E/"*
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$TMP/box/etc/vulkan" ]
}

@test "a box made without nvidia=true is told to rebuild, and nothing is written" {
  mkdir "$TMP/no-gpu-bin"
  ln -s "$(command -v ls)" "$TMP/no-gpu-bin/ls"
  run env PATH="$TMP/no-gpu-bin" "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"rebuild it with nvidia=true"* ]] || false
  [ ! -e "$TMP/box/etc/egl" ]
}

@test "the apply step runs it only on Bazzite (Linux with installTarget distrobox)" {
  render() { chezmoi --source "$BATS_TEST_DIRNAME/.." --config "$TMP/none.toml" execute-template --override-data "$1" \
    < "$BATS_TEST_DIRNAME/../home/.chezmoiscripts/run_after_45-box-gpu.sh.tmpl"; }
  [ -z "$(render '{"chezmoi":{"os":"darwin"},"installTarget":"distrobox"}')" ]
  [ -z "$(render '{"chezmoi":{"os":"linux"},"installTarget":"host"}')" ]
  [[ "$(render '{"chezmoi":{"os":"linux"},"installTarget":"distrobox"}')" == *'/lib/distrobox/nvidia-manifests.sh"'* ]] || false
}

@test "every manifest it writes is world-readable (0644), even under umask 077 with a 0600 temp source" {
  chmod 0600 "$TMP/host/$E/"*.json
  run sh -c 'umask 077; exec "$1"' sh "$SCRIPT"
  [ "$status" -eq 0 ]
  for f in "$TMP"/box/etc/egl/egl_external_platform.d/*.json "$TMP/box/etc/vulkan/icd.d/nvidia_box.json"; do
    [ "$(mode "$f")" = 644 ]
  done
  for d in egl egl/egl_external_platform.d vulkan vulkan/icd.d; do
    [ "$(mode "$TMP/box/etc/$d")" = 755 ]
  done
}

@test "an existing manifest with matching content but mode 0600 is fixed to 0644" {
  "$SCRIPT"
  chmod 0600 "$TMP/box/etc/vulkan/icd.d/nvidia_box.json"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(mode "$TMP/box/etc/vulkan/icd.d/nvidia_box.json")" = 644 ]
  run "$SCRIPT"
  [ -z "$output" ]
}

@test "with no terminal and sudo needing a password, the manifests are skipped and recorded" {
  chmod a-w "$TMP/box/etc"
  run env SUDO_ASKS=1 DOTFILES_ROOT_STEPS="$TMP/root-steps" "$SCRIPT" </dev/null
  chmod u+w "$TMP/box/etc"
  [ "$status" -eq 0 ]
  [[ "$output" == *"run it yourself: in the box: "*"/lib/distrobox/nvidia-manifests.sh"* ]] || false
  [ "$(grep -c . "$TMP/root-steps")" -eq 1 ]
  [ ! -e "$TMP/sudo.log" ]
  [ ! -e "$TMP/box/etc/vulkan" ]
}
