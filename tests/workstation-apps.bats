#!/usr/bin/env bats
# dotfiles apps (workstation apps): the catalog, preview, install, the chezmoi apply step, drift lines and vendor
# copies. Stub brew, apt-get, dpkg-query, sudo, curl, gpg, sha256sum, sha512sum, distrobox-export,
# distrobox-host-exec, xdg-mime, update-desktop-database, npm and chezmoi log their calls into a
# throwaway HOME; PATH leaves out the real ~/.local/bin and Homebrew, so nothing real is found,
# downloaded, installed or exported. The stub curl writes small stand-ins for Blender's tarball and
# Herdr's hc release archive. The Sunshine tests add stub rpm, rpm-ostree, systemctl and flatpak for the host.
REPO="$BATS_TEST_DIRNAME/.."
MANAGER="$REPO/lib/workstation-apps.sh"
CLI="$REPO/home/dot_local/libexec/dotfiles/executable_apps"
ORIG_PATH="$PATH"

setup() {
  export HOME="$(mktemp -d)" DOTFILES_APPS_REPO="$REPO"
  export DOTFILES_APPS_OS=linux DOTFILES_APPS_ARCH=x86_64
  export DOTFILES_APPS_CONTAINER_MARKER="$HOME/not-a-container"
  export DOTFILES_APPS_APPLICATIONS="$HOME/Applications"
  export DOTFILES_APPS_ROOT="$HOME/root"
  export DOTFILES_APPS_PROC="$HOME/proc" # the real process table never counts (a running Infinitary, say)
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME FAIL_FEED INF_LATEST INF_URL COMFY_LATEST OBS_LATEST CLAW_LATEST BLENDER_LATEST HC_LATEST DOTFILES_APPS_INSTALL_TARGET DOTFILES_APPS_TABLE DOTFILES_APPS_EXT_TABLE FAIL_INSTALL BAD_KEY BAD_SUM FAIL_CURL CONTAINER_ID HC_STUB_VERSION
  mkdir -p "$HOME/bin" "$HOME/brew/bin" "$HOME/.config/chezmoi" "$HOME/.local/share/applications" \
    "$HOME/root/etc/apt/sources.list.d" "$HOME/root/usr/share/keyrings"
  CONFIG="$HOME/.config/chezmoi/chezmoi.toml"
  printf '[data]\ninstallTarget = "host"\n# keep this\nagentPlugins = false\n' > "$CONFIG"
  : > "$HOME/installed"
  : > "$HOME/debs"
  # brew: installed packages are "<formula|cask> <name>" lines; a cask's binary lands in its prefix.
  cat > "$HOME/bin/brew" <<'STUB'
#!/bin/sh
printf 'brew %s\n' "$*" >> "$HOME/calls"
case "$1" in
  --prefix) echo "$HOME/brew" ;;
  list) sed -n "s/^${2#--} //p" "$HOME/installed" ;;
  install)
    [ "${FAIL_INSTALL:-}" != "$3" ] || exit 1
    echo "${2#--} $3" >> "$HOME/installed"
    case "$3" in claude-code@latest) : > "$HOME/brew/bin/claude" ;; codex) : > "$HOME/brew/bin/codex" ;; esac ;;
  *) exit 2 ;;
esac
STUB
  # apt: installed packages are lines in $HOME/debs; a local .deb installs as its name before "_".
  cat > "$HOME/bin/apt-get" <<'STUB'
#!/bin/sh
printf 'apt-get %s\n' "$*" >> "$HOME/calls"
[ "$1" = install ] || exit 0
shift
for a in "$@"; do
  case "$a" in -*) ;; *.deb) b="${a##*/}"; echo "${b%%_*}" >> "$HOME/debs" ;; *) echo "$a" >> "$HOME/debs" ;; esac
done
STUB
  # dpkg-query: an installed package's version is its "<package> <version>" line in $HOME/deb-versions, if any.
  cat > "$HOME/bin/dpkg-query" <<'STUB'
#!/bin/sh
for a in "$@"; do pkg="$a"; done
grep -qxF -- "$pkg" "$HOME/debs" || exit 1
case "$*" in
  *Version*) awk -v p="$pkg" '$1 == p { printf "%s", $2 }' "$HOME/deb-versions" 2>/dev/null ;;
  *) printf 'install ok installed' ;;
esac
STUB
  # SUDO_ASKS=1: sudo needs a password, so sudo -n fails.
  printf '#!/bin/sh\n[ "$1" != -n ] || exit "${SUDO_ASKS:-0}"\nprintf "sudo %%s\\n" "$*" >> "$HOME/calls"\nexec "$@"\n' > "$HOME/bin/sudo"
  # curl: the Herdr installer creates its app; any other download is a placeholder file.
  cat > "$HOME/bin/curl" <<'STUB'
#!/bin/sh
printf 'curl %s\n' "$*" >> "$HOME/calls"
[ -z "${FAIL_CURL:-}" ] || exit 22
out="" prev=""
for a in "$@"; do
  case "$prev" in -o|-fsSLo) out="$a" ;; esac
  prev="$a"; url="$a"
done
case "$url" in # FAIL_FEED: a vendor's feed can't be read
  */feeds/infinitary-builds.json|*/latest-linux.yml|*/releases/latest|*/SHA256SUMS.linux-app.txt|*/mirror.blender.org/release/|*/core/latest.json) [ -z "${FAIL_FEED:-}" ] || exit 22 ;;
esac
case "$url" in
  */install.sh) printf 'mkdir -p "$HOME/.local/bin"\nprintf "#!/bin/sh\\n" > "$HOME/.local/bin/herdr-app"\nchmod +x "$HOME/.local/bin/herdr-app"\n' > "$out" ;;
  *.tar.xz) # a small tarball laid out like Blender's: <top>/blender, blender.desktop and blender.svg
    top="${url##*/}"; top="${top%.tar.xz}"; d="$(mktemp -d)"; mkdir "$d/$top"
    printf '#!/bin/sh\n' > "$d/$top/blender"; chmod +x "$d/$top/blender"
    printf '[Desktop Entry]\nName=Blender\nExec=blender %%f\nIcon=blender\nTerminal=false\nType=Application\nMimeType=application/x-blender;\nStartupWMClass=Blender\n' > "$d/$top/blender.desktop"
    echo '<svg/>' > "$d/$top/blender.svg"
    tar -cJf "$out" -C "$d" "$top"; rm -rf "$d" ;;
  *.tar.gz) # laid out like Herdr's hc release: herdr-core at the top, printing "hc <version>"
    d="$(mktemp -d)"
    printf '#!/bin/sh\necho "hc ${HC_STUB_VERSION:-0.1.22}"\n' > "$d/herdr-core"; chmod +x "$d/herdr-core"
    echo license > "$d/LICENSE"
    tar -czf "$out" -C "$d" herdr-core LICENSE; rm -rf "$d" ;;
  */mirror.blender.org/release/) # blender.org's release index: a folder per series, BLENDER_LATEST's the newest
    v="${BLENDER_LATEST:-5.3.0}"
    printf '<a href="./Blender4.5/">Blender4.5/</a>\n<a href="./Blender%s/">Blender%s/</a>\n<a href="./Blender2.79/">Blender2.79/</a>\n' "${v%.*}" "${v%.*}" > "$out" ;;
  */mirror.blender.org/release/Blender*/) # a series folder: an older patch release, and BLENDER_LATEST with its sums file
    v="${BLENDER_LATEST:-5.3.0}"
    printf '<a href="./blender-%s.0-linux-x64.tar.xz">x</a>\n<a href="./blender-%s-linux-x64.tar.xz">x</a>\n<a href="./blender-%s-macos-arm64.dmg">x</a>\n' "${v%.*}" "$v" "$v" > "$out" ;;
  */blender-*.sha256) v="${url##*/blender-}"; v="${v%.sha256}" # blender.org's sums file: PIN_SHA256 for the Linux tarball
    printf '0000  blender-%s-macos-arm64.dmg\n%s  blender-%s-linux-x64.tar.xz\n' "$v" "$PIN_SHA256" "$v" > "$out" ;;
  */core/latest.json) # Herdr's manifest of its latest core, HC_LATEST, with its linux-x86_64 archive and sha256
    v="${HC_LATEST:-0.1.22}"
    printf '{"version":"%s","targets":{"linux-x86_64":{"url":"https://releases.herdr.dev/core/%s/herdr-core-linux-x86_64.tar.gz","sha256":"%s"}}}\n' "$v" "$v" "$PIN_HC_SHA256" > "$out" ;;
  */feeds/infinitary-builds.json) # Infinitary's builds feed: stable release INF_LATEST, its package (INF_URL) and sum
    v="${INF_LATEST:-0.8.19}"
    printf '{"channels":{"stable":{"version":"%s","systems":{"linux":{"x64":{"deb":{"url":"%s","sha256":"%s"}}}}}}}\n' \
      "$v" "${INF_URL:-https://downloads.getinfinitary.com/releases/v$v/infinitary-$v-linux-amd64.deb}" "$PIN_INFINITARY_SHA256" > "$out" ;;
  */241130tqe9q3y/latest-linux.yml) # Comfy's feed: release COMFY_LATEST, its AppImage and .deb with base64 sha512s
    v="${COMFY_LATEST:-1.2.5}" b64="$(python3 -c 'import base64, sys; print(base64.b64encode(bytes.fromhex(sys.argv[1])).decode())' "$PIN_SHA512")"
    printf 'version: %s\nfiles:\n  - url: comfyui-desktop-2-%s-build-2612089j3jd34zh-x86_64.AppImage\n    sha512: AAAA\n    size: 1\n  - url: comfyui-desktop-2-%s-build-2612089j3jd34zh-amd64.deb\n    sha512: %s\n    size: 1\npath: x\n' \
      "$v" "$v" "$v" "$b64" > "$out" ;;
  */obsidian-releases/releases/latest) # GitHub's latest Obsidian release, OBS_LATEST, with its assets' digests
    v="${OBS_LATEST:-1.15.1}"
    printf '{"tag_name":"v%s","prerelease":false,"draft":false,"assets":[{"name":"obsidian_%s_amd64.deb","browser_download_url":"https://github.com/obsidianmd/obsidian-releases/releases/download/v%s/obsidian_%s_amd64.deb","digest":"sha256:%s"}]}\n' \
      "$v" "$v" "$v" "$v" "$PIN_OBSIDIAN_SHA256" > "$out" ;;
  */openclaw/releases/latest/download/SHA256SUMS.linux-app.txt) # the latest OpenClaw release's sums, CLAW_LATEST
    v="${CLAW_LATEST:-2026.12.10}"
    printf '0000000000000000000000000000000000000000000000000000000000000000  ./OpenClaw-%s-amd64.AppImage\n%s  ./OpenClaw-%s-amd64.deb\n' "$v" "$PIN_OPENCLAW_SHA256" "$v" > "$out" ;;
  *) echo placeholder > "$out" ;;
esac
STUB
  # sha256sum and sha512sum: a download prints its pinned sum (PIN_SHA256 for Blender's tarball,
  # PIN_HC_SHA256 for hc's archive, PIN_SHA512 for a .deb), unless BAD_SUM names its extension;
  # anything else gets a sum that matches nothing.
  for bits in 256 512; do
    extra=""; [ "$bits" = 512 ] || extra=' $PIN_HC_SHA256 $PIN_OBSIDIAN_SHA256 $PIN_INFINITARY_SHA256 $PIN_OPENCLAW_SHA256'
    cat > "$HOME/bin/sha${bits}sum" <<STUB
#!/bin/sh
case "\$1" in *.tar.xz) s="\$PIN_SHA256" ;; *.tar.gz) s="\$PIN_HC_SHA256" ;; *obsidian*.deb) s="\$PIN_OBSIDIAN_SHA256" ;; *infinitary*.deb) s="\$PIN_INFINITARY_SHA256" ;; *open-claw*.deb) s="\$PIN_OPENCLAW_SHA256" ;; *.deb) s="\$PIN_SHA512" ;; *) s=none ;; esac
case " \$PIN_SHA${bits}$extra " in *" \$s "*) ;; *) s=wrong-algorithm ;; esac
[ "\${BAD_SUM:-}" != "\${1##*.}" ] || s=0000
printf '%s  %s\n' "\$s" "\$1"
STUB
  done
  # The vendors' published sums: blender.org's sha256 file for 5.3.0 and Comfy's latest-linux.yml for 1.2.5.
  export PIN_SHA256=dacb8264197a3f7fda6001285a5a506fc97ee943881261c2c3bd63c882f22e05
  # Herdr's published sha256 for hc 0.1.22 on linux-x86_64 (releases.herdr.dev/core/0.1.22/manifest.json).
  export PIN_HC_SHA256=3054ec3992ce80c5715d721caa9dcefa6056721d15dc113f4750afce763ba5df
  # GitHub's published sha256 for Obsidian's 1.15.1 amd64 package (the stub's latest release serves it).
  export PIN_OBSIDIAN_SHA256=f77b6dfc8c040214f2febad2b1b9b051b6a838a47b0f4fb90a31cfcb79b8fcec
  # The sha256 Infinitary's builds feed publishes for its 0.8.19 amd64 package (the stub feed serves it).
  export PIN_INFINITARY_SHA256=8884ba00f44db432d361c50e57fd92599630845707bdc5ce315e4d95cfa5e159
  # The sha256 in OpenClaw v2026.12.10's SHA256SUMS.linux-app.txt for its amd64 package (the stub's sums serve it).
  export PIN_OPENCLAW_SHA256=08d729e66c6eb0d7b65b110ebf28f3f963034cbc9dd188462faf2112310f9422
  export PIN_SHA512=eebd6b7f2012ed74cd7b38e1beb021aa4a5ce3b14ff79f89e7998e05b40c25179c99135c15f95edc47813c9338b707cc39dedbefaf57a5d546a00fafd48e3322
  # gpg: --dearmor copies its input; --show-keys prints the vendor's published fingerprint for the key file
  # (Microsoft's for microsoft.asc, Anthropic's otherwise), or a wrong one with BAD_KEY.
  cat > "$HOME/bin/gpg" <<'STUB'
#!/bin/sh
case "$*" in *--dearmor*) printf 'gpg --dearmor\n' >> "$HOME/calls"; exec cat ;; esac
if [ -n "${BAD_KEY:-}" ]; then echo 'fpr:::::::::0000000000000000000000000000000000000000:'
else case "$*" in *microsoft.asc*) echo 'fpr:::::::::BC528686B50D79E339D3721CEB3E94ADBE1229CF:' ;; *) echo 'fpr:::::::::31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:' ;; esac; fi
STUB
  # distrobox-export --app <command>: the launcher it writes, named <box>-<desktop id>.desktop. OpenClaw's package
  # launcher has no field code (Exec=openclaw-desktop), so neither has its export.
  cat > "$HOME/bin/distrobox-export" <<'STUB'
#!/bin/sh
printf 'distrobox-export %s\n' "$*" >> "$HOME/calls"
fc=' %U'
case "$2" in
  chatgpt) id=chatgpt ;; claude-desktop) id=com.anthropic.Claude ;; painter) id=org.example.Painter ;;
  comfyui-desktop-2) id=comfyui-desktop-2 ;; obsidian) id=md.obsidian.Obsidian ;; infinitary) id=infinitary ;; OpenClaw) id=OpenClaw fc= ;;
  "Visual Studio Code") id=com.microsoft.VSCode # VS Code's Name matches its URL handler's launcher too
    printf '[Desktop Entry]\nName=Visual Studio Code - URL Handler\nNoDisplay=true\nMimeType=x-scheme-handler/vscode;\n' > "$HOME/.local/share/applications/ubuntu-dev-com.microsoft.VSCode.UrlHandler.desktop" ;;
  /*.desktop) [ -f "$2" ] || exit 1; id="${2##*/}"; id="${id%.desktop}" ;;
  *) exit 1 ;;
esac
printf '[Desktop Entry]\nName=%s\nExec=/usr/bin/distrobox-enter -n ubuntu-dev -- %s%s\n' "$2" "$2" "$fc" > "$HOME/.local/share/applications/ubuntu-dev-$id.desktop"
STUB
  # xdg-mime: defaults live in $HOME/mime/<scheme>. Refreshing the index lets an exported ChatGPT
  # take over https when the host pinned no browser, as GNOME can.
  mkdir -p "$HOME/mime"
  cat > "$HOME/bin/xdg-mime" <<'STUB'
#!/bin/sh
case "$1" in query) ;; *) printf 'xdg-mime %s\n' "$*" >> "$HOME/calls" ;; esac
case "$1 $2" in
  "query default") cat "$HOME/mime/${3#x-scheme-handler/}" 2>/dev/null || true ;;
  "default "*) echo "$2" > "$HOME/mime/${3#x-scheme-handler/}" ;;
esac
STUB
  cat > "$HOME/bin/update-desktop-database" <<'STUB'
#!/bin/sh
printf 'update-desktop-database %s\n' "$*" >> "$HOME/calls"
[ ! -f "$1/ubuntu-dev-chatgpt.desktop" ] || { echo ubuntu-dev-chatgpt.desktop > "$HOME/mime/https"; echo ubuntu-dev-chatgpt.desktop > "$HOME/mime/http"; }
STUB
  printf '#!/bin/sh\nprintf "host-exec %%s\\n" "$*" >> "$HOME/calls"\nexec "$@"\n' > "$HOME/bin/distrobox-host-exec"
  printf '#!/bin/sh\nprintf "npm %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/npm"
  printf '#!/bin/sh\nprintf "chezmoi %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/chezmoi"
  chmod +x "$HOME/bin/"*
  mkdir -p "$HOME/shell"; ln -s "$BASH" "$HOME/shell/bash"
  export PATH="$HOME/bin:$HOME/brew/bin:$HOME/shell:/usr/bin:/bin"
}
# A test that ends with an inhibitor still recorded (a sunshine-display match without its restore) stops it.
teardown() { [ ! -f "${DOTFILES_SUNSHINE_INHIBIT_STATE:-/nonexistent}" ] || kill "$(cat "$DOTFILES_SUNSHINE_INHIBIT_STATE")" 2>/dev/null || true; rm -rf "$HOME"; }

installs() { { cat "$HOME/calls" 2>/dev/null || true; } | grep -c -e '^brew install' -e '^apt-get install' -e '^curl ' || true; }
in_box() { touch "$DOTFILES_APPS_CONTAINER_MARKER"; export DOTFILES_APPS_INSTALL_TARGET=distrobox; }
fixture() { # a catalog with one apt app and one community-labelled apt app
  export DOTFILES_APPS_TABLE="$HOME/catalog.tsv"
  cat > "$DOTFILES_APPS_TABLE" <<'TSV'
# id|platform|method|package|vendor|label|source|note
codex|all|cask|codex|bin:codex|-|https://example.invalid/codex|CLI
painter|darwin|cask|painter|app:Painter.app|-|https://example.invalid/painter|Desktop
painter|linux|apt|painter|desktop:painter:org.example.Painter:painter|-|https://example.invalid/painter|Desktop
sculptor|linux-x86_64|apt|sculptor|-|community|https://example.invalid/sculptor|Desktop
TSV
}

@test "the catalog lists each app once, in file order" {
  run "$MANAGER" ids
  [ "$status" -eq 0 ]
  [ "$output" = "$(awk -F '|' '!/^#/ && NF && !seen[$1]++ {print $1}' "$REPO/lib/workstation-apps.tsv")" ]
  [[ "$output" == *herdr-desktop* ]] || false
  [[ "$output" != *codex-desktop* ]] || false
}

@test "list is the default and shows each app's selection and route here" {
  printf 'workstationApps = ["codex"]\n' >> "$CONFIG"
  run "$CLI"
  [ "$status" -eq 0 ]
  [[ "$output" == *"codex            on   Homebrew cask codex"* ]] || false
  [[ "$output" == *"herdr-cli        off  Homebrew formula herdr"* ]] || false
  [[ "$output" == *"blender          off  official tarball blender (in the box on Bazzite, exported to the host menu)"* ]] || false
  [[ "$output" == *"comfyui          off  apt comfyui-desktop-2 (in the box on Bazzite, exported to the host menu)"* ]] || false
  export DOTFILES_APPS_ARCH=arm64
  run "$CLI"
  [[ "$output" == *"blender          off  manual"* ]] || false
}

@test "preview is read-only and distinguishes Linux manual apps from Homebrew" {
  run "$CLI" preview codex claude-code herdr-cli herdr-desktop blender comfyui
  [ "$status" -eq 0 ]
  [[ "$output" == *'cask codex'* ]] || false
  [[ "$output" == *'formula herdr'* ]] || false
  [[ "$output" == *"not installed (official tarball, the vendor's latest release, checked against its published sum)"* ]] || false
  [[ "$output" == *"not installed (apt, the vendor's latest release)"* ]] || false
  export DOTFILES_APPS_ARCH=arm64
  run "$CLI" preview codex blender comfyui
  [ "$status" -eq 0 ]
  [[ "$output" == *'some apps are left for you'* ]] || false
  [ "$(installs)" -eq 0 ]
  [ ! -e "$HOME/.local/opt" ]
}

@test "install uses explicit brew types and is idempotent" {
  run "$MANAGER" install herdr-cli codex claude-code
  [ "$status" -eq 0 ]
  grep -qx 'brew install --formula herdr' "$HOME/calls"
  grep -qx 'brew install --cask codex' "$HOME/calls"
  grep -qx 'brew install --cask claude-code@latest' "$HOME/calls"
  run "$MANAGER" install herdr-cli codex claude-code
  [ "$status" -eq 0 ]
  [ "$(installs)" -eq 3 ]
}

@test "manual entries return incomplete without vendor installs" {
  export DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" install blender comfyui chatgpt-desktop
  [ "$status" -eq 3 ]
  [[ "$output" == *'Only the x86_64 tarball is automated here'* ]] || false
  [[ "$output" == *'Only the x86_64 package is automated here'* ]] || false
  [[ "$output" == *'manual: not automated here'* ]] || false
  [ "$(installs)" -eq 0 ]
}

@test "Apple silicon desktop choices resolve to Homebrew casks" {
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" install blender comfyui claude-desktop chatgpt-desktop herdr-desktop
  [ "$status" -eq 0 ]
  for app in blender comfy claude chatgpt herdr-app; do
    grep -qx "brew install --cask $app" "$HOME/calls"
  done
}

@test "the ChatGPT app carries Codex's desktop experience; no separate Codex desktop entry" {
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=x86_64
  run "$MANAGER" preview chatgpt-desktop
  [ "$status" -eq 0 ]
  [[ "$output" == *'cask chatgpt'*'Codex desktop experience'* ]] || false
  run "$MANAGER" preview codex-desktop
  [ "$status" -eq 2 ]
}

@test "Intel Mac does not claim Apple silicon-only apps install" {
  export DOTFILES_APPS_OS=darwin
  run "$MANAGER" install comfyui herdr-desktop
  [ "$status" -eq 3 ]
  [ "$(installs)" -eq 0 ]
}

@test "an unknown app on the command line fails before anything installs" {
  run "$MANAGER" install codex nope
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/calls" ]
}

@test "an option-shaped app name is rejected as an app, not passed to grep" {
  run "$CLI" preview -v
  [ "$status" -eq 2 ]
  [[ "$output" == *'unknown app: -v'* ]] || false
  [[ "$output" != *[Uu]sage:*grep* ]] || false
  printf 'workstationApps = ["codex"]\n' >> "$CONFIG"
  run "$CLI" enable -e
  [ "$status" -eq 2 ]
  [[ "$output" == *'unknown app: -e'* ]] || false
}

@test "a failed brew install is not success, and the other apps still install" {
  export FAIL_INSTALL=codex
  run "$MANAGER" install codex herdr-cli
  [ "$status" -eq 1 ]
  [[ "$output" == *'failed: brew install --cask codex'* ]] || false
  grep -qx 'brew install --formula herdr' "$HOME/calls"
}

@test "Bazzite host: Homebrew, apt and installer apps wait for the box" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" install codex claude-desktop herdr-desktop
  [ "$status" -eq 3 ]
  [[ "$output" == *'Homebrew apps install in the box'* ]] || false
  [[ "$output" == *'apt apps install in the box'* ]] || false
  [[ "$output" == *'installer apps install and run in the box'* ]] || false
  ! grep -q -e '^brew install' -e '^apt-get' -e '^distrobox-export' -e '^curl ' "$HOME/calls" || false
  [ ! -e "$HOME/.local/bin/herdr-app" ]
}

@test "in the box: Claude desktop installs from Anthropic's pinned repo, then exports with a link handler" {
  in_box
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y curl gnupg' "$HOME/calls"
  grep -qx "sudo curl -fsSLo $HOME/root/usr/share/keyrings/claude-desktop-archive-keyring.asc https://downloads.claude.ai/claude-desktop/key.asc" "$HOME/calls"
  grep -qx 'deb \[arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc\] https://downloads.claude.ai/claude-desktop/apt/stable stable main' "$HOME/root/etc/apt/sources.list.d/claude-desktop.list"
  grep -qx 'sudo apt-get update' "$HOME/calls"
  grep -qx 'sudo apt-get install -y claude-desktop libsecret-1-0' "$HOME/calls"
  grep -qx 'distrobox-export --app claude-desktop' "$HOME/calls"
  A="$HOME/.local/share/applications"
  [ -f "$A/ubuntu-dev-com.anthropic.Claude.desktop" ]
  # The app rewrites its default to com.anthropic.Claude.desktop on every start; that name opens the box.
  grep -qx 'NoDisplay=true' "$A/com.anthropic.Claude.desktop"
  grep -qx 'X-Dotfiles-Alias-Of=ubuntu-dev-com.anthropic.Claude.desktop' "$A/com.anthropic.Claude.desktop"
  grep -qx 'Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- claude-desktop %U' "$A/com.anthropic.Claude.desktop"
  grep -qx 'host-exec xdg-mime default com.anthropic.Claude.desktop x-scheme-handler/claude' "$HOME/calls"
  grep -qx "host-exec update-desktop-database $A" "$HOME/calls"
  ! grep -q -- '--delete' "$HOME/calls" || false
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^sudo apt-get install -y claude-desktop' "$HOME/calls")" -eq 1 ]
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
}

@test "a repository key with the wrong fingerprint stops the Claude desktop install" {
  in_box
  export BAD_KEY=1
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 1 ]
  [[ "$output" == *'unexpected key fingerprint'* ]] || false
  [ ! -e "$HOME/root/usr/share/keyrings/claude-desktop-archive-keyring.asc" ]
  [ ! -e "$HOME/root/etc/apt/sources.list.d/claude-desktop.list" ]
  ! grep -q 'apt-get install -y claude-desktop' "$HOME/calls" || false
}

@test "in the box: VS Code installs from Microsoft's signed repo, then exports with its URL handler" {
  in_box
  run "$MANAGER" install vscode
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y curl gnupg' "$HOME/calls"
  grep -q '^curl -fsSL -o .*/microsoft\.asc https://packages\.microsoft\.com/keys/microsoft\.asc$' "$HOME/calls"
  grep -qx 'gpg --dearmor' "$HOME/calls"
  grep -q "^sudo install -m 644 .*/microsoft.gpg $HOME/root/usr/share/keyrings/microsoft.gpg\$" "$HOME/calls"
  [ -f "$HOME/root/usr/share/keyrings/microsoft.gpg" ]
  [ "$(cat "$HOME/root/etc/apt/sources.list.d/vscode.sources")" = "$(printf 'Types: deb\nURIs: https://packages.microsoft.com/repos/code\nSuites: stable\nComponents: main\nArchitectures: amd64,arm64,armhf\nSigned-By: /usr/share/keyrings/microsoft.gpg')" ]
  grep -qx 'sudo apt-get update' "$HOME/calls"
  grep -qx 'sudo apt-get install -y code libsecret-1-0' "$HOME/calls"
  grep -qx 'distrobox-export --app Visual Studio Code' "$HOME/calls"
  A="$HOME/.local/share/applications"
  [ -f "$A/ubuntu-dev-com.microsoft.VSCode.desktop" ]
  [ -f "$A/ubuntu-dev-com.microsoft.VSCode.UrlHandler.desktop" ]
  # VS Code never rewrites its link default, so it gets no hidden alias and no xdg-mime default.
  [ ! -e "$A/com.microsoft.VSCode.desktop" ]
  ! grep -q '^host-exec xdg-mime default' "$HOME/calls" || false
  grep -qx "host-exec update-desktop-database $A" "$HOME/calls"
  run "$MANAGER" install vscode
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^sudo apt-get install -y code' "$HOME/calls")" -eq 1 ]
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
}

@test "a Microsoft key with the wrong fingerprint stops the VS Code install" {
  in_box
  export BAD_KEY=1
  run "$MANAGER" install vscode
  [ "$status" -eq 1 ]
  [[ "$output" == *"unexpected key fingerprint for Microsoft's repository"* ]] || false
  [ ! -e "$HOME/root/usr/share/keyrings/microsoft.gpg" ]
  [ ! -e "$HOME/root/etc/apt/sources.list.d/vscode.sources" ]
  ! grep -q 'apt-get install -y code' "$HOME/calls" || false
}

@test "VS Code is managed only in the Bazzite box: the host waits, Ubuntu and macOS are left alone" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" install vscode
  [ "$status" -eq 3 ]
  [[ "$output" == *'apt apps install in the box'* ]] || false
  unset DOTFILES_APPS_INSTALL_TARGET
  run "$MANAGER" install vscode
  [ "$status" -eq 3 ]
  [[ "$output" == *'code is managed only in the Bazzite box (installTarget = distrobox)'* ]] || false
  # An Ubuntu host's own VS Code is never reported as drift.
  echo code >> "$HOME/debs"
  run "$MANAGER" drift
  [[ "$output" != *vscode* ]] || false
  run "$MANAGER" drift vscode
  [[ "$output" != *vscode* ]] || false
  ! grep -q -e '^apt-get' -e '^sudo' -e '^curl' -e '^distrobox-export' "$HOME/calls" 2>/dev/null || false
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" routes
  [[ "$output" == *$'vscode\tmanual\t-\t-'* ]] || false
}

@test "in the box: ChatGPT installs from OpenAI's package, and a host launcher of the same name is never touched" {
  in_box
  A="$HOME/.local/share/applications"
  printf '[Desktop Entry]\nName=host ChatGPT\n' > "$A/chatgpt.desktop"
  cp "$A/chatgpt.desktop" "$HOME/host-launcher"
  run "$MANAGER" install chatgpt-desktop
  [ "$status" -eq 0 ]
  grep -q '^curl -fsSL -o .*/chatgpt_amd64\.deb https://persistent\.oaistatic\.com/codex-app-prod/linux/deb/latest/chatgpt_amd64\.deb$' "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/chatgpt_amd64.deb libsecret-1-0$' "$HOME/calls"
  [ -f "$A/ubuntu-dev-chatgpt.desktop" ]
  cmp "$HOME/host-launcher" "$A/chatgpt.desktop"
  [[ "$output" == *'chatgpt.desktop belongs to another install'* ]] || false
  grep -qx 'host-exec xdg-mime default ubuntu-dev-chatgpt.desktop x-scheme-handler/codex' "$HOME/calls"
  ! grep -q -- '--delete' "$HOME/calls" || false
  export DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" preview chatgpt-desktop
  [[ "$output" == *'manual'*'Only the x86_64 package'* ]] || false
}

@test "exporting ChatGPT keeps the host's default browser for http and https" {
  in_box
  echo firefox.desktop > "$HOME/mime/https"; echo firefox.desktop > "$HOME/mime/http"
  run "$MANAGER" install chatgpt-desktop
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/mime/https")" = firefox.desktop ]
  [ "$(cat "$HOME/mime/http")" = firefox.desktop ]
  grep -qx 'host-exec xdg-mime default firefox.desktop x-scheme-handler/https' "$HOME/calls"
  [ "$(cat "$HOME/mime/codex")" = chatgpt.desktop ]
  grep -qx 'NoDisplay=true' "$HOME/.local/share/applications/chatgpt.desktop"
}

BLENDER_URL=https://mirror.blender.org/release/Blender5.3/blender-5.3.0-linux-x64.tar.xz
BLENDER_FEED=https://mirror.blender.org/release/
COMFY_FEED=https://download.todesktop.com/241130tqe9q3y/latest-linux.yml
COMFY_URL=https://download.todesktop.com/241130tqe9q3y/comfyui-desktop-2-1.2.5-build-2612089j3jd34zh-amd64.deb

@test "in the box: Blender unpacks its latest official tarball, then exports its launcher" {
  in_box
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  # blender.org's index, then the newest series' folder and its sums file name the release and its sha256.
  grep -q "^curl -fsSL --max-time 60 -o .* $BLENDER_FEED\$" "$HOME/calls"
  grep -q "^curl -fsSL --max-time 60 -o .* ${BLENDER_FEED}Blender5.3/\$" "$HOME/calls"
  grep -q "^curl -fsSL --max-time 60 -o .* ${BLENDER_FEED}Blender5.3/blender-5.3.0.sha256\$" "$HOME/calls"
  grep -q "^curl -fsSL -o .*/blender-5\.3\.0-linux-x64\.tar\.xz $BLENDER_URL\$" "$HOME/calls"
  O="$HOME/.local/opt/blender" A="$HOME/.local/share/applications"
  [ -x "$O/blender-5.3.0-linux-x64/blender" ]
  [ "$(readlink "$O/current")" = blender-5.3.0-linux-x64 ]
  # The launcher calls the stable current link, so an upgrade needs no new export.
  grep -qxF "Exec=\"$O/current/blender\" %f" "$O/blender.desktop"
  grep -qxF "Icon=$O/current/blender.svg" "$O/blender.desktop"
  grep -qx 'StartupWMClass=Blender' "$O/blender.desktop"
  grep -qxF "distrobox-export --app $O/blender.desktop" "$HOME/calls"
  [ -f "$A/ubuntu-dev-blender.desktop" ]
  # No link scheme, so no hidden alias and no xdg-mime default; the user's menu has no host copy.
  [ ! -e "$A/blender.desktop" ]
  ! grep -q '^host-exec xdg-mime default' "$HOME/calls" || false
  grep -qx "host-exec update-desktop-database $A" "$HOME/calls"
  ! grep -q -- '--delete' "$HOME/calls" || false
  ! ls -A "$O" | grep -q '^\.unpack' || false
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (official tarball 5.3.0)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 4 ]
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
}

BLENDER_LIBS="libxi6 libsm6 libxkbcommon0 libxrender1 libxxf86vm1 libxfixes3 libgl1"

@test "in the box: Blender's missing runtime libraries are installed with apt, once" {
  in_box
  echo libgl1 >> "$HOME/debs"
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y libxi6 libsm6 libxkbcommon0 libxrender1 libxxf86vm1 libxfixes3' "$HOME/calls"
  for l in $BLENDER_LIBS; do grep -qx "$l" "$HOME/debs"; done
  # A rebuilt box keeps the tarball in the shared home but loses its libraries.
  : > "$HOME/debs"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  grep -qx "sudo apt-get install -y $BLENDER_LIBS" "$HOME/calls"
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 4 ]
  : > "$HOME/calls"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  ! grep -q '^apt-get' "$HOME/calls" || false
}

@test "Blender's libraries already present: no apt call" {
  in_box
  for l in $BLENDER_LIBS; do echo "$l" >> "$HOME/debs"; done
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (official tarball)'* ]] || false
  ! grep -q '^apt-get' "$HOME/calls" || false
}

@test "a Linux host without apt still installs the Blender tarball, without its libraries" {
  rm "$HOME/bin/apt-get" "$HOME/bin/dpkg-query" "$HOME/bin/sudo"
  mkdir -p "$HOME/sys"
  for t in awk sed grep tr uname dirname readlink cat id mktemp mkdir rm mv ln cp chmod tar xz sort head tail; do
    ln -s "$(command -v "$t")" "$HOME/sys/$t"
  done
  run env PATH="$HOME/bin:$HOME/sys" "$BASH" "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (official tarball)'* ]] || false
  [ -x "$HOME/.local/opt/blender/current/blender" ]
  [ -f "$HOME/.local/share/applications/blender.desktop" ]
  ! grep -q 'apt-get' "$HOME/calls" || false
}

@test "in the box: Comfy Desktop installs the latest release its feed names, then exports" {
  in_box
  run "$MANAGER" install comfyui
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL --max-time 60 -o .* $COMFY_FEED\$" "$HOME/calls"
  grep -q "^curl -fsSL -o .*/comfyui-desktop-2_amd64\.deb $COMFY_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/comfyui-desktop-2_amd64\.deb$' "$HOME/calls"
  grep -qx 'distrobox-export --app comfyui-desktop-2' "$HOME/calls"
  A="$HOME/.local/share/applications"
  [ -f "$A/ubuntu-dev-comfyui-desktop-2.desktop" ]
  [ ! -e "$A/comfyui-desktop-2.desktop" ]
  ! grep -q '^host-exec xdg-mime default' "$HOME/calls" || false
  ! grep -q -- '--delete' "$HOME/calls" || false
  # Nothing about models: no model paths, no extra_model_paths.yaml, no model downloads.
  ! grep -rqi 'model' "$HOME/calls" || false
  [ ! -e "$HOME/ComfyUI-Shared" ]
  run "$MANAGER" install comfyui
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ] # the feed and the package, once
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
}

OBSIDIAN_FEED=https://api.github.com/repos/obsidianmd/obsidian-releases/releases/latest
OBSIDIAN_URL=https://github.com/obsidianmd/obsidian-releases/releases/download/v1.15.1/obsidian_1.15.1_amd64.deb

@test "in the box: Obsidian installs its latest GitHub release, exports with its obsidian:// handler, and touches no vault" {
  in_box
  run "$MANAGER" install obsidian
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL --max-time 60 -o .* $OBSIDIAN_FEED\$" "$HOME/calls"
  grep -q "^curl -fsSL -o .*/obsidian_amd64\\.deb $OBSIDIAN_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/obsidian_amd64\.deb$' "$HOME/calls"
  grep -qx 'distrobox-export --app obsidian' "$HOME/calls"
  A="$HOME/.local/share/applications"
  [ -f "$A/ubuntu-dev-md.obsidian.Obsidian.desktop" ]
  # Obsidian rewrites its link default to md.obsidian.Obsidian.desktop on start, so it gets the hidden alias.
  grep -qx 'NoDisplay=true' "$A/md.obsidian.Obsidian.desktop"
  [ "$(cat "$HOME/mime/obsidian")" = md.obsidian.Obsidian.desktop ]
  # No vault, plugin or settings file is written.
  [ ! -e "$HOME/.config/obsidian" ]
  ! grep -qi 'vault' "$HOME/calls" || false
  run "$MANAGER" install obsidian
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ] # the feed and the package, once
}

@test "a wrong Obsidian package sum installs nothing" {
  in_box
  export BAD_SUM=deb
  run "$MANAGER" install obsidian
  [ "$status" -eq 1 ]
  [[ "$output" == *'obsidian_amd64.deb failed its sha256 check'* ]] || false
  ! grep -q 'apt-get install -y .*obsidian' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/ubuntu-dev-md.obsidian.Obsidian.desktop" ]
}

INFINITARY_FEED=https://downloads.getinfinitary.com/feeds/infinitary-builds.json
INFINITARY_URL=https://downloads.getinfinitary.com/releases/v0.8.19/infinitary-0.8.19-linux-amd64.deb

@test "in the box: Infinitary installs the latest release its feed names and exports with no link handler" {
  in_box
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL --max-time 60 -o .* $INFINITARY_FEED\$" "$HOME/calls"
  grep -q "^curl -fsSL -o .*/infinitary_amd64\\.deb $INFINITARY_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/infinitary_amd64\.deb libsecret-1-0$' "$HOME/calls"
  grep -qx 'distrobox-export --app infinitary' "$HOME/calls"
  A="$HOME/.local/share/applications"
  [ -f "$A/ubuntu-dev-infinitary.desktop" ]
  # It registers no link scheme, so it gets no hidden alias or xdg-mime default.
  [ ! -e "$A/infinitary.desktop" ]
  # Diagnostics default off: the exported launcher hands the app INFINITARY_TELEMETRY=0. It also names the data
  # folder, so the window runs its own first mate instead of handing it to the host's systemd.
  grep -qx "Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env INFINITARY_TELEMETRY=0 infinitary --user-data-dir=$HOME/.config/infinitary %U" "$A/ubuntu-dev-infinitary.desktop"
  launched_env "$A/ubuntu-dev-infinitary.desktop" '.*-- '
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ] # the feed and the package, once: an installed app isn't looked up
  [ "$(grep -c INFINITARY_TELEMETRY "$A/ubuntu-dev-infinitary.desktop")" -eq 1 ] # rewritten once, not again
  [ "$(grep -o -- '--user-data-dir=' "$A/ubuntu-dev-infinitary.desktop" | wc -l)" -eq 1 ]
}

@test "in the box: Infinitary's launcher names its data folder, so the window runs its own first mate" {
  in_box
  A="$HOME/.local/share/applications" F="$HOME/.local/share/applications/ubuntu-dev-infinitary.desktop"
  echo infinitary >> "$HOME/debs"
  # A launcher written before this change: the env prefix, no data folder.
  printf '[Desktop Entry]\nName=Infinitary\nExec=/usr/bin/distrobox-enter -n ubuntu-dev -- env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary %%U\n' > "$F"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  grep -qx "Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary --user-data-dir=$HOME/.config/infinitary %U" "$F"
  launched_env "$F" '.*-- '
  # Already right: left byte for byte.
  cp "$F" "$HOME/before"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  cmp "$HOME/before" "$F"
  # XDG_CONFIG_HOME moves the folder; the flag follows it, absolute and only once.
  export XDG_CONFIG_HOME="$HOME/cfg"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  grep -qx "Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary --user-data-dir=$HOME/cfg/infinitary %U" "$F"
  # A folder that would need quoting in an Exec line leaves the launcher as it is, with a warning.
  cp "$F" "$HOME/before"
  export XDG_CONFIG_HOME="$HOME/my cfg"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [[ "$output" == *'needs quoting in a launcher'* ]] || false
  cmp "$HOME/before" "$F"
}

@test "in the box: a leftover Infinitary host unit the host can't run is stopped and removed" {
  in_box
  echo infinitary >> "$HOME/debs"
  printf '#!/bin/sh\nprintf "systemctl %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/systemctl"; chmod +x "$HOME/bin/systemctl"
  U="$HOME/.config/systemd/user" N=com.getinfinitary.infinitary.run.service
  mkdir -p "$U"
  # The box-only program, a path the host (here: this test) doesn't have.
  X="$HOME/box-only/opt/infinitary/resources/launcher/infinitary"
  printf '[Service]\nType=simple\nExecStart="%s" "--ozone-platform=x11" "run"\nRestart=on-failure\n' "$X" > "$U/$N"
  printf '[Service]\nExecStart=/opt/other\n' > "$U/other.service"
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ ! -e "$U/$N" ]
  [ -f "$U/other.service" ]
  grep -qx "host-exec test -x $X" "$HOME/calls"
  grep -qx "host-exec systemctl --user stop $N" "$HOME/calls"
  grep -qx "host-exec systemctl --user daemon-reload" "$HOME/calls"
  grep -qx "host-exec systemctl --user reset-failed $N" "$HOME/calls"
  ! grep -q 'systemctl --user stop other' "$HOME/calls" || false
  # Gone: nothing more to do.
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  ! grep -q systemctl "$HOME/calls" || false
  # A unit whose program the host can run is left alone.
  printf '#!/bin/sh\n' > "$HOME/bin/inf-run"; chmod +x "$HOME/bin/inf-run"
  printf '[Service]\nExecStart=%s run\n' "$HOME/bin/inf-run" > "$U/$N"
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ -f "$U/$N" ]
  ! grep -q systemctl "$HOME/calls" || false
}

launched_env() { # <desktop file> <sed pattern before the command> : run its Exec with a stub app, print what it saw
  local exec
  exec="$(sed -n 's/^Exec=//p' "$1" | sed "s/^$2//; s/ %U\$//; s/\$/ /; s#[^ ]*infinitary #$HOME/bin/seen-env #")"
  printf '#!/bin/sh\nprintf %%s "$INFINITARY_TELEMETRY"\n' > "$HOME/bin/seen-env"; chmod +x "$HOME/bin/seen-env"
  [ "$(sh -c "$exec")" = 0 ]
}

@test "Ubuntu host: Infinitary's menu launcher is shadowed by one that turns its diagnostics off" {
  export DOTFILES_APPS_ROOT="$HOME/root"
  mkdir -p "$HOME/root/usr/share/applications"
  printf '[Desktop Entry]\nName=Infinitary\nExec=/opt/infinitary/resources/launcher/infinitary %%U\nIcon=infinitary\n' \
    > "$HOME/root/usr/share/applications/infinitary.desktop"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  F="$HOME/.local/share/applications/infinitary.desktop"
  grep -qx 'Exec=env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary %U' "$F"
  grep -q '^X-Dotfiles-Env-Of=' "$F"
  ! grep -q '^distrobox-export' "$HOME/calls" || false
  launched_env "$F" ''
  # A launcher dotfiles didn't write is left alone.
  printf '[Desktop Entry]\nExec=mine\n' > "$F"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^Exec=//p' "$F")" = mine ]
}

INFINITARY_SVG=opt/infinitary/resources/self-source/.claude/skills/infinitary-design/assets/app-icon.svg

@test "in the box: Infinitary's icon lands at a size the host's hicolor theme indexes" {
  in_box
  # The package ships its own SVG and a 1024x1024 PNG, a size hicolor's index.theme doesn't list.
  mkdir -p "$HOME/root/${INFINITARY_SVG%/*}" "$HOME/root/usr/share/icons/hicolor/1024x1024/apps"
  echo '<svg id="inf"/>' > "$HOME/root/$INFINITARY_SVG"
  echo png > "$HOME/root/usr/share/icons/hicolor/1024x1024/apps/infinitary.png"
  I="$HOME/.local/share/icons/hicolor"
  mkdir -p "$I"; : > "$I/icon-theme.cache"
  printf '#!/bin/sh\n' > "$HOME/bin/gtk-update-icon-cache"; chmod +x "$HOME/bin/gtk-update-icon-cache"
  # GTK ignores icons added after the cache's last rebuild, so a rebuild must follow the copy: the export's
  # own refresh runs before it, the icon's a second one after it.
  refreshes() { grep -c "^host-exec gtk-update-icon-cache -f -t $I\$" "$HOME/calls" || true; }
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  cmp "$HOME/root/$INFINITARY_SVG" "$I/scalable/apps/infinitary.svg"
  [ "$(refreshes)" -eq 2 ]
  # Nothing changed: no second rebuild.
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ "$(refreshes)" -eq 1 ]
  # A copy already there (the hand-made stopgap) is kept in step, and the cache rebuilt after.
  echo '<svg id="old"/>' > "$I/scalable/apps/infinitary.svg"
  : > "$HOME/calls"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  cmp "$HOME/root/$INFINITARY_SVG" "$I/scalable/apps/infinitary.svg"
  [ "$(refreshes)" -eq 2 ]
}

@test "Infinitary without its SVG: the 1024 PNG goes in the indexed 512x512 folder" {
  in_box
  mkdir -p "$HOME/root/usr/share/icons/hicolor/1024x1024/apps"
  echo png > "$HOME/root/usr/share/icons/hicolor/1024x1024/apps/infinitary.png"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  I="$HOME/.local/share/icons/hicolor"
  cmp "$HOME/root/usr/share/icons/hicolor/1024x1024/apps/infinitary.png" "$I/512x512/apps/infinitary.png"
  [ ! -e "$I/scalable/apps/infinitary.svg" ]
}

@test "a wrong Infinitary package sum installs nothing" {
  in_box
  export BAD_SUM=deb
  run "$MANAGER" install infinitary
  [ "$status" -eq 1 ]
  [[ "$output" == *'infinitary_amd64.deb failed its sha256 check'* ]] || false
  ! grep -q 'apt-get install -y .*infinitary' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/ubuntu-dev-infinitary.desktop" ]
}

@test "Infinitary's feed unreadable, or naming a package off Infinitary's host: nothing is installed" {
  in_box
  export FAIL_FEED=1
  run "$MANAGER" install infinitary
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read the latest infinitary release from $INFINITARY_FEED; not installing it"* ]] || false
  ! grep -q -e 'apt-get install -y .*infinitary' -e '\.deb$' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/ubuntu-dev-infinitary.desktop" ]
  unset FAIL_FEED
  : > "$HOME/calls"
  for u in https://example.invalid/releases/v0.8.19/infinitary-0.8.19-linux-amd64.deb \
    https://downloads.getinfinitary.com/releases/v0.8.18/infinitary-0.8.19-linux-amd64.deb; do
    export INF_URL="$u"
    run "$MANAGER" install infinitary
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not read the latest infinitary release"* ]] || false
  done
  ! grep -q -e 'example\.invalid' -e 'apt-get install -y .*infinitary' "$HOME/calls" || false
}

@test "an Infinitary older than its feed's latest is app-outdated, with the upgrade; apply never upgrades it" {
  in_box
  echo infinitary >> "$HOME/debs"
  echo 'infinitary 0.8.18' > "$HOME/deb-versions"
  UP='in the box: dotfiles apps upgrade infinitary'
  run "$MANAGER" drift infinitary
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"infinitary 0.8.18"$'\t'"older than the latest 0.8.19: $UP" ]
  grep -q "^curl -fsSL --max-time 5 -o .* $INFINITARY_FEED\$" "$HOME/calls"
  run "$MANAGER" preview infinitary
  [[ "$output" == *"installed (apt 0.8.18, older than the latest 0.8.19: $UP)"* ]] || false
  # Drift and preview read the feed at most twice a day: within 12 hours the cached copy answers.
  [ "$(grep -c "$INFINITARY_FEED" "$HOME/calls")" -eq 1 ]
  : > "$HOME/calls"
  run "$MANAGER" apply infinitary
  [ "$status" -eq 0 ]
  ! grep -q -e '^apt-get' -e '^curl' "$HOME/calls" || false
  # An older copy of the feed answers when the feed can't be read; with none, drift says nothing.
  touch -t 202001010000 "$HOME/.cache/dotfiles/latest/infinitary" # long past the 12 hours (BSD touch has no -d)
  export FAIL_FEED=1
  run "$MANAGER" drift infinitary
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-outdated\tinfinitary 0.8.18\t'* ]] || false
  rm "$HOME/.cache/dotfiles/latest/infinitary"
  run "$MANAGER" drift infinitary
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  unset FAIL_FEED
  # At the latest, or newer (Infinitary updated itself on an Ubuntu host): nothing.
  for v in 0.8.19 0.9.0; do
    echo "infinitary $v" > "$HOME/deb-versions"
    run "$MANAGER" drift infinitary
    [ -z "$output" ]
  done
}

@test "upgrade brings Infinitary to its feed's latest, never while it runs, and leaves other routes to their updaters" {
  in_box
  echo infinitary >> "$HOME/debs"
  echo 'infinitary 0.8.18' > "$HOME/deb-versions"
  fake_proc 4242 1 /opt/infinitary/infinitary --user-data-dir="$HOME/.config/infinitary"
  run "$MANAGER" upgrade infinitary
  [ "$status" -eq 3 ]
  [[ "$output" == *'left for you: infinitary is running; quit it, then in the box: dotfiles apps upgrade infinitary'* ]] || false
  ! grep -q -e 'apt-get install' -e '\.deb$' "$HOME/calls" || false
  rm -rf "$HOME/proc"
  : > "$HOME/calls"
  run "$MANAGER" upgrade infinitary
  [ "$status" -eq 0 ]
  [[ "$output" == *'upgrading infinitary 0.8.18 to 0.8.19 (sha256 checked)'* ]] || false
  [[ "$output" == *'upgraded (infinitary 0.8.19)'* ]] || false
  [ "$(grep -c "$INFINITARY_FEED" "$HOME/calls")" -eq 1 ] # read fresh, once
  grep -q "^curl -fsSL -o .*/infinitary_amd64\\.deb $INFINITARY_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/infinitary_amd64\.deb libsecret-1-0$' "$HOME/calls"
  [ -f "$HOME/.local/share/applications/ubuntu-dev-infinitary.desktop" ]
  echo 'infinitary 0.8.19' > "$HOME/deb-versions"
  : > "$HOME/calls"
  run "$MANAGER" upgrade infinitary codex
  [ "$status" -eq 0 ]
  [[ "$output" == *'at the latest release (infinitary 0.8.19)'* ]] || false
  [[ "$output" == *'not upgraded here: Homebrew updates it (brew upgrade --cask codex)'* ]] || false
  ! grep -q -e 'apt-get install' -e '\.deb$' -e '^brew' "$HOME/calls" || false
  export FAIL_FEED=1
  run "$MANAGER" upgrade infinitary
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed: could not read its latest release from $INFINITARY_FEED"* ]] || false
  unset FAIL_FEED
  : > "$HOME/debs"
  run "$MANAGER" upgrade infinitary
  [ "$status" -eq 3 ]
  [[ "$output" == *'not installed: dotfiles apps install infinitary'* ]] || false
}

@test "dotfiles apps upgrade upgrades the saved selection, or the apps named" {
  printf '[data]\ninstallTarget = "distrobox"\nworkstationApps = ["codex", "infinitary"]\n' > "$CONFIG"
  touch "$DOTFILES_APPS_CONTAINER_MARKER"
  echo infinitary >> "$HOME/debs"
  echo 'infinitary 0.8.18' > "$HOME/deb-versions"
  run "$CLI" upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *'codex [linux/x86_64]'*'not upgraded here: Homebrew updates it'* ]] || false
  [[ "$output" == *'upgraded (infinitary 0.8.19)'* ]] || false
  echo 'infinitary 0.8.19' > "$HOME/deb-versions"
  run "$CLI" upgrade infinitary
  [ "$status" -eq 0 ]
  [[ "$output" == *'at the latest release (infinitary 0.8.19)'* ]] || false
  [[ "$output" != *codex* ]] || false
}

@test "upgrade without passwordless sudo and no terminal is a root step left for you" {
  in_box
  echo infinitary >> "$HOME/debs"
  echo 'infinitary 0.8.18' > "$HOME/deb-versions"
  export SUDO_ASKS=1 DOTFILES_ROOT_STEPS="$HOME/root-steps"
  run "$MANAGER" upgrade infinitary < /dev/null
  [ "$status" -eq 3 ]
  [[ "$output" == *'skipped: upgrading infinitary needs root'* ]] || false
  grep -qx 'in the box: dotfiles apps upgrade infinitary' "$HOME/root-steps"
  ! grep -q 'apt-get install' "$HOME/calls" || false
}

@test "a checksum mismatch stops that app, and the other apps still install" {
  in_box
  export BAD_SUM=deb
  run "$MANAGER" install comfyui blender
  [ "$status" -eq 1 ]
  [[ "$output" == *'comfyui-desktop-2_amd64.deb failed its sha512 check'* ]] || false
  [[ "$output" == *'failed: apt install comfyui-desktop-2'* ]] || false
  ! grep -q 'apt-get install -y .*comfyui-desktop-2' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/ubuntu-dev-comfyui-desktop-2.desktop" ]
  [ -f "$HOME/.local/share/applications/ubuntu-dev-blender.desktop" ]
  export BAD_SUM=xz
  : > "$HOME/calls"
  rm -rf "$HOME/.local/opt/blender" "$HOME/.local/share/applications/ubuntu-dev-blender.desktop"
  run "$MANAGER" install blender claude-desktop
  [ "$status" -eq 1 ]
  [[ "$output" == *'blender-5.3.0-linux-x64.tar.xz failed its sha256 check'* ]] || false
  [ ! -e "$HOME/.local/opt/blender/blender-5.3.0-linux-x64" ]
  [ ! -e "$HOME/.local/opt/blender/current" ]
  ! grep -q '^distrobox-export --app /' "$HOME/calls" || false
  grep -qx 'sudo apt-get install -y claude-desktop libsecret-1-0' "$HOME/calls"
}

OPENCLAW_FEED=https://github.com/openclaw/openclaw/releases/latest/download/SHA256SUMS.linux-app.txt
OPENCLAW_URL=https://github.com/openclaw/openclaw/releases/latest/download/OpenClaw-2026.12.10-amd64.deb
openclaw_cli() { mkdir -p "$HOME/.openclaw/bin"; printf '#!/bin/sh\n' > "$HOME/.openclaw/bin/openclaw"; chmod +x "$HOME/.openclaw/bin/openclaw"; }
systemctl_stub() { printf '#!/bin/sh\nprintf "systemctl %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/systemctl"; chmod +x "$HOME/bin/systemctl"; }

@test "in the box: OpenClaw installs its latest release and exports; openclaw:// opens the export, and the app's own handler becomes its alias" {
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"; : > "$DOTFILES_APPS_NVIDIA"
  systemctl_stub
  A="$HOME/.local/share/applications" E="$HOME/.local/share/applications/ubuntu-dev-OpenClaw.desktop"
  H="$HOME/.local/share/applications/openclaw-desktop-handler.desktop"
  # The handler the app writes from the box runs a program only the box has; it becomes the alias.
  printf '[Desktop Entry]\nType=Application\nName=OpenClaw\nExec="/usr/bin/openclaw-desktop" %%u\nMimeType=x-scheme-handler/openclaw;\nNoDisplay=true\n' > "$H"
  run "$MANAGER" preview openclaw
  [[ "$output" == *"not installed (apt in the box, exported to the host menu, the vendor's latest release)"* ]] || false
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL --max-time 60 -o .* $OPENCLAW_FEED\$" "$HOME/calls"
  grep -q "^curl -fsSL -o .*/open-claw_amd64\\.deb $OPENCLAW_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/open-claw_amd64\.deb$' "$HOME/calls"
  grep -qx 'distrobox-export --app OpenClaw' "$HOME/calls"
  # NVIDIA: the exported launcher starts the app with WebKit's DMA-BUF renderer off, and so does its alias. Both pass
  # an openclaw:// link on with %u, as the app's own handler does: with no field code the link would be dropped.
  grep -qx 'Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env WEBKIT_DISABLE_DMABUF_RENDERER=1 OpenClaw %u' "$E"
  grep -qx 'Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env WEBKIT_DISABLE_DMABUF_RENDERER=1 OpenClaw %u' "$H"
  grep -qx 'NoDisplay=true' "$H"
  grep -qx 'X-Dotfiles-Alias-Of=ubuntu-dev-OpenClaw.desktop' "$H"
  [ ! -e "$A/OpenClaw.desktop" ]
  # The default is the export, as on the verified PC: never the handler file the app rewrites with its box-only path.
  [ "$(cat "$HOME/mime/openclaw")" = ubuntu-dev-OpenClaw.desktop ]
  # No CLI yet: no autostart entry, and it says how to get the CLI without the app's own setup.
  [ ! -e "$HOME/.config/autostart" ]
  [[ "$output" == *'waits for '"$HOME"'/.openclaw/bin/openclaw: in the box, run /usr/lib/OpenClaw/install-cli.sh --runtime-only'* ]] || false
  # Never a service: dotfiles neither runs systemctl nor writes a unit.
  ! grep -q systemctl "$HOME/calls" || false
  [ ! -e "$HOME/.config/systemd" ]
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (apt)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ] # the feed and the package, once
  [ "$(grep -o WEBKIT_DISABLE_DMABUF_RENDERER "$E" | wc -l)" -eq 1 ]
  [ "$(grep -o '%u' "$E" | wc -l)" -eq 1 ]
  # Without NVIDIA the variable goes again, from both.
  rm -f "$DOTFILES_APPS_NVIDIA"
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  grep -qx 'Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- OpenClaw %u' "$E"
  grep -qx 'Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- OpenClaw %u' "$H"
  # A handler of that name from another install is left alone.
  printf '[Desktop Entry]\nName=Mine\nExec=/opt/mine %%u\n' > "$H"
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [[ "$output" == *'openclaw-desktop-handler.desktop belongs to another install; left alone, and openclaw:// links open ubuntu-dev-OpenClaw.desktop'* ]] || false
  grep -qx 'Name=Mine' "$H"
  [ "$(cat "$HOME/mime/openclaw")" = ubuntu-dev-OpenClaw.desktop ]
}

@test "in the box: OpenClaw's gateway starts from an autostart entry in the box once its CLI is there, never as a service" {
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/no-nvidia"
  systemctl_stub
  F="$HOME/.config/autostart/openclaw-gateway-ubuntu-dev.desktop"
  "$MANAGER" install openclaw >/dev/null
  [ ! -e "$F" ]
  openclaw_cli
  : > "$HOME/calls"
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [[ "$output" == *"wrote $F"* ]] || false
  cat > "$HOME/want" <<EOF
[Desktop Entry]
Type=Application
Name=OpenClaw Gateway (on ubuntu-dev)
Comment=Starts the OpenClaw Gateway inside the ubuntu-dev box at login (no systemd service)
Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env TMPDIR=$HOME/.openclaw/tmp OPENCLAW_INTERNAL_WORKER_TMPDIR=$HOME/.openclaw/tmp/openclaw $HOME/.openclaw/bin/openclaw gateway run
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
  cmp "$HOME/want" "$F"
  # Its TMPDIR (and OPENCLAW_INTERNAL_WORKER_TMPDIR under it): an owner-only folder OpenClaw trusts, unlike the box's /tmp.
  [ "$(stat -c %a "$HOME/.openclaw/tmp" 2>/dev/null || stat -f %Lp "$HOME/.openclaw/tmp")" = 700 ]
  ! grep -q systemctl "$HOME/calls" || false
  # Already right: quiet and left as it is; changed: put back.
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  cmp "$HOME/want" "$F"
  sed -i.bak 's/ gateway run$/ gateway/' "$F" && rm "$F.bak"
  run "$MANAGER" apply openclaw
  cmp "$HOME/want" "$F"
  # XDG_CONFIG_HOME moves the autostart folder.
  export XDG_CONFIG_HOME="$HOME/cfg"
  run "$MANAGER" apply openclaw
  cmp "$HOME/want" "$HOME/cfg/autostart/openclaw-gateway-ubuntu-dev.desktop"
}

@test "Ubuntu host: OpenClaw installs natively with no export or autostart entry; with NVIDIA its menu launcher is shadowed" {
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"; : > "$DOTFILES_APPS_NVIDIA"
  mkdir -p "$HOME/root/usr/share/applications"
  printf '[Desktop Entry]\nExec=openclaw-desktop\nName=OpenClaw\nMimeType=x-scheme-handler/openclaw\n' > "$HOME/root/usr/share/applications/OpenClaw.desktop"
  openclaw_cli
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  grep -q '^sudo apt-get install -y .*/open-claw_amd64\.deb$' "$HOME/calls"
  ! grep -q -e '^distrobox-export' -e '^xdg-mime' "$HOME/calls" || false
  [ ! -e "$HOME/.config/autostart" ]
  F="$HOME/.local/share/applications/OpenClaw.desktop"
  grep -qx 'Exec=env WEBKIT_DISABLE_DMABUF_RENDERER=1 openclaw-desktop' "$F"
  grep -q '^X-Dotfiles-Env-Of=' "$F"
  rm -f "$DOTFILES_APPS_NVIDIA"
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [ ! -e "$F" ]
  # A launcher dotfiles didn't write is left alone.
  : > "$DOTFILES_APPS_NVIDIA"
  printf '[Desktop Entry]\nExec=mine\n' > "$F"
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^Exec=//p' "$F")" = mine ]
}

@test "a wrong OpenClaw package sum installs nothing" {
  in_box
  export BAD_SUM=deb
  run "$MANAGER" install openclaw
  [ "$status" -eq 1 ]
  [[ "$output" == *'open-claw_amd64.deb failed its sha256 check'* ]] || false
  ! grep -q 'apt-get install -y .*open-claw' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/ubuntu-dev-OpenClaw.desktop" ]
}

@test "Bazzite drift: OpenClaw service units, a missing gateway entry, and Infinitary's own Start at login entry" {
  # From the host: everything drift reads here is in the shared home.
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  A="$HOME/.local/share/applications" S="$HOME/.config/autostart" U="$HOME/.config/systemd/user"
  run "$MANAGER" drift openclaw infinitary
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # Exported but no CLI yet: the entry is missing, and the CLI comes first.
  printf '[Desktop Entry]\nExec=/usr/bin/distrobox-enter -n ubuntu-dev -- openclaw-desktop\n' > "$A/ubuntu-dev-OpenClaw.desktop"
  run "$MANAGER" drift openclaw
  [ "$output" = $'app-autostart\topenclaw '"$S"$'/openclaw-gateway-ubuntu-dev.desktop missing\tin the box, run /usr/lib/OpenClaw/install-cli.sh --runtime-only, then dotfiles apply in the box' ]
  openclaw_cli
  run "$MANAGER" drift openclaw
  [ "$output" = $'app-autostart\topenclaw '"$S"$'/openclaw-gateway-ubuntu-dev.desktop missing\tdotfiles apply, in the box' ]
  mkdir -p "$S"; : > "$S/openclaw-gateway-ubuntu-dev.desktop"
  run "$MANAGER" drift openclaw
  [ -z "$output" ]
  # Any OpenClaw user service is a host service: the gateway's, or a node's.
  mkdir -p "$U"
  printf '[Service]\nExecStart=%s gateway\n' "$HOME/.openclaw/bin/openclaw" > "$U/openclaw-gateway.service"
  printf '[Service]\nExecStart=/x node\n' > "$U/openclaw-node-box.service"
  : > "$U/other.service"
  run "$MANAGER" drift openclaw
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[0]}" == $'app-service\topenclaw openclaw-gateway.service\t'*"systemctl --user disable --now openclaw-gateway.service, then rm $U/openclaw-gateway.service" ]] || false
  [[ "${lines[1]}" == $'app-service\topenclaw openclaw-node-box.service\t'* ]] || false
  # Infinitary's own Start at login entry, not dotfiles' own.
  : > "$S/ubuntu-dev-infinitary.desktop"
  run "$MANAGER" drift openclaw infinitary
  ! grep -q infinitary <<<"$output" || false
  : > "$S/infinitary.desktop"
  run "$MANAGER" drift openclaw infinitary
  [[ "$(grep infinitary <<<"$output")" == $'app-autostart\tinfinitary '"$S"$'/infinitary.desktop\t'*"Start at login"* ]] || false
  # Unselected too, a host service or Infinitary's own entry still runs on the host; only the missing gateway entry
  # needs openclaw selected (dotfiles' own entries left behind are the next test). Not a box machine: none at all.
  rm "$S/openclaw-gateway-ubuntu-dev.desktop"
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  [[ "$(grep $'^app-service\topenclaw openclaw-gateway.service\t' <<<"$output")" == *"systemctl --user disable --now openclaw-gateway.service, then rm $U/openclaw-gateway.service" ]] || false
  grep -q $'^app-service\topenclaw openclaw-node-box.service\t' <<<"$output"
  [ "$(grep -c app-service <<<"$output")" -eq 2 ]
  grep -q $'^app-autostart\tinfinitary '"$S"$'/infinitary.desktop\t' <<<"$output"
  ! grep -q missing <<<"$output" || false
  export DOTFILES_APPS_INSTALL_TARGET=host
  run "$MANAGER" drift openclaw infinitary
  ! grep -q -e app-autostart -e app-service <<<"$output" || false
}

@test "Bazzite drift: dotfiles' autostart entries left after a disable are reported with how to remove them, never removed" {
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/no-nvidia"
  systemctl_stub
  openclaw_cli
  S="$HOME/.config/autostart" G="$HOME/.config/autostart/openclaw-gateway-ubuntu-dev.desktop" I="$HOME/.config/autostart/ubuntu-dev-infinitary.desktop"
  run "$MANAGER" install openclaw infinitary
  [ "$status" -eq 0 ]
  [ -f "$G" ] && [ -f "$I" ]
  # Selected: nothing to report about them.
  run "$MANAGER" drift openclaw infinitary
  ! grep -q app-autostart <<<"$output" || false
  # Disabled: each entry still starts its app at login; drift names it and the rm that ends that, and leaves it.
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  grep -qxF "$(printf 'app-autostart\tinfinitary %s\tinfinitary is not selected but this entry still starts it at login: rm %s (or dotfiles apps enable infinitary)' "$I" "$I")" <<<"$output"
  grep -qxF "$(printf 'app-autostart\topenclaw %s\topenclaw is not selected but this entry still starts it at login: rm %s (or dotfiles apps enable openclaw)' "$G" "$G")" <<<"$output"
  [ "$(grep -c app-autostart <<<"$output")" -eq 2 ]
  [ -f "$G" ] && [ -f "$I" ]
  # From the host too (the shared home); Infinitary's own entry is not dotfiles', so it is reported apart from these.
  rm -f "$DOTFILES_APPS_CONTAINER_MARKER"
  : > "$S/infinitary.desktop"
  run "$MANAGER" drift
  [ "$(grep -c 'is not selected but this entry still starts it at login' <<<"$output")" -eq 2 ]
  [ "$(grep -c app-autostart <<<"$output")" -eq 3 ]
  rm -f "$G" "$I"
  run "$MANAGER" drift
  [ "$(grep app-autostart <<<"$output" | cut -f2)" = "infinitary $S/infinitary.desktop" ]
}

@test "openclaw routes: its package on Linux x86_64 only; no macOS row and no AppImage route" {
  run "$MANAGER" routes
  [[ "$output" == *$'openclaw\tapt\topen-claw\t-'* ]] || false
  run "$CLI"
  [[ "$output" == *"openclaw         off  apt open-claw (in the box on Bazzite, exported to the host menu)"* ]] || false
  export DOTFILES_APPS_ARCH=arm64
  run "$CLI"
  [[ "$output" == *"openclaw         off  manual"* ]] || false
  export DOTFILES_APPS_OS=darwin
  run "$MANAGER" install openclaw
  [ "$status" -eq 3 ]
  [[ "$output" == *'no route for darwin/arm64'* ]] || false
  awk -F '|' '$1 == "openclaw" && $3 == "apt"' "$REPO/lib/workstation-apps.tsv" > "$HOME/rows"
  [ "$(wc -l < "$HOME/rows")" -eq 1 ]
  IFS='|' read -r _ plat _ package vendor _ source _ < "$HOME/rows"
  [ "$plat" = linux-x86_64 ] && [ "$package" = open-claw ] && [ "$vendor" = desktop:OpenClaw:OpenClaw:openclaw ]
  [ "$source" = https://docs.openclaw.ai/platforms/linux ]
  ! awk -F '|' '!/^#/ && $3 == "appimage"' "$REPO/lib/workstation-apps.tsv" | grep -q . || false
}

@test "in the box: Infinitary starts at login from dotfiles' own autostart entry, with the exported launcher's Exec" {
  in_box
  F="$HOME/.local/share/applications/ubuntu-dev-infinitary.desktop" S="$HOME/.config/autostart/ubuntu-dev-infinitary.desktop"
  echo infinitary >> "$HOME/debs"
  # As distrobox-export writes it, "%U " with a trailing space, and the flag an older apply put after it.
  printf '[Desktop Entry]\nName=Infinitary\nExec=/usr/bin/distrobox-enter  -n ubuntu-dev  --   env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary   %%U  --user-data-dir=%s/.config/infinitary\n' "$HOME" > "$F"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  # The flag goes back before the field code.
  grep -qx "Exec=/usr/bin/distrobox-enter  -n ubuntu-dev  --   env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary --user-data-dir=$HOME/.config/infinitary %U" "$F"
  cat > "$HOME/want" <<EOF
[Desktop Entry]
Type=Application
Name=Infinitary (on ubuntu-dev)
Comment=Starts Infinitary inside the ubuntu-dev box at login; its first mate runs in the window
Exec=/usr/bin/distrobox-enter  -n ubuntu-dev  --   env INFINITARY_TELEMETRY=0 /opt/infinitary/resources/launcher/infinitary --user-data-dir=$HOME/.config/infinitary
Icon=infinitary
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
  cmp "$HOME/want" "$S"
  # Not the app's own name, so its Settings show Start at login off.
  [ ! -e "$HOME/.config/autostart/infinitary.desktop" ]
  run "$MANAGER" install infinitary
  cmp "$HOME/want" "$S"
  # A launcher left without the data folder (one needing quoting) gets no entry that would start the service path.
  rm -f "$S"
  printf '[Desktop Entry]\nExec=/usr/bin/distrobox-enter -n ubuntu-dev -- infinitary %%U\n' > "$F"
  export XDG_CONFIG_HOME="$HOME/my cfg"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/my cfg/autostart/ubuntu-dev-infinitary.desktop" ]
}

@test "Ubuntu host: Infinitary gets no autostart entry" {
  mkdir -p "$HOME/root/usr/share/applications"
  printf '[Desktop Entry]\nName=Infinitary\nExec=/opt/infinitary/resources/launcher/infinitary %%U\n' > "$HOME/root/usr/share/applications/infinitary.desktop"
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/autostart" ]
}

@test "Bazzite host: Blender and Comfy wait for the box, like the other desktop apps" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" install blender comfyui
  [ "$status" -eq 3 ]
  [[ "$output" == *'tarball apps install in the box'* ]] || false
  [[ "$output" == *'apt apps install in the box'* ]] || false
  [ ! -e "$HOME/calls" ]
  [ ! -e "$HOME/.local/opt" ]
  run "$MANAGER" apply blender comfyui
  [ "$status" -eq 0 ]
  [[ "$output" == *'blender: skipped'* ]] || false
}

@test "plain Linux host: Blender's launcher goes in the user's menu, and Comfy installs natively" {
  A="$HOME/.local/share/applications" O="$HOME/.local/opt/blender"
  run "$MANAGER" install blender comfyui
  [ "$status" -eq 0 ]
  grep -qxF "Exec=\"$O/current/blender\" %f" "$A/blender.desktop"
  grep -q '^sudo apt-get install -y .*/comfyui-desktop-2_amd64\.deb$' "$HOME/calls"
  ! grep -q -e '^distrobox-export' -e '^host-exec' -e '^xdg-mime' "$HOME/calls" || false
  # A blender.desktop from another install is left alone.
  printf '[Desktop Entry]\nName=distro Blender\n' > "$A/blender.desktop"
  cp "$A/blender.desktop" "$HOME/other-launcher"
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  cmp "$HOME/other-launcher" "$A/blender.desktop"
  [[ "$output" == *'blender.desktop belongs to another install'* ]] || false
}

@test "macOS keeps Blender and Comfy on Homebrew; Linux arm64 leaves them manual" {
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" routes
  [[ "$output" == *$'blender\tcask\tblender\t-'* ]] || false
  [[ "$output" == *$'comfyui\tcask\tcomfy\t-'* ]] || false
  export DOTFILES_APPS_ARCH=x86_64
  run "$MANAGER" routes
  [[ "$output" == *$'blender\tcask\tblender\t-'* ]] || false
  [[ "$output" == *$'comfyui\tmanual\t-\t-'* ]] || false
  export DOTFILES_APPS_OS=linux DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" routes
  [[ "$output" == *$'blender\tmanual\t-\t-'* ]] || false
  [[ "$output" == *$'comfyui\tmanual\t-\t-'* ]] || false
}

@test "drift checks the Blender tarball in the box and leaves it alone on the Bazzite host" {
  mkdir -p "$HOME/.local/opt/blender/blender-5.3.0-linux-x64"
  printf '#!/bin/sh\n' > "$HOME/.local/opt/blender/blender-5.3.0-linux-x64/blender"
  chmod +x "$HOME/.local/opt/blender/blender-5.3.0-linux-x64/blender"
  ln -s blender-5.3.0-linux-x64 "$HOME/.local/opt/blender/current"
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  [[ "$output" != *blender* ]] || false
  touch "$DOTFILES_APPS_CONTAINER_MARKER"
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\tblender\tdotfiles apps enable blender (or /codify)'* ]] || false
  rm -rf "$HOME/.local/opt/blender"
  run "$MANAGER" drift blender
  [[ "$output" == *$'app-missing\tblender\tdotfiles apps install blender'* ]] || false
}

@test "Comfy, Obsidian and OpenClaw older than their feeds' latest are app-outdated; apply never upgrades them" {
  in_box
  printf 'comfyui-desktop-2\nobsidian\nopen-claw\n' >> "$HOME/debs"
  printf 'comfyui-desktop-2 1.1.9-2611063zxyb71c9\nobsidian 1.12.0\nopen-claw 2026.12.1\n' > "$HOME/deb-versions"
  export COMFY_LATEST=1.3.0 OBS_LATEST=1.15.2 CLAW_LATEST=2026.12.14
  run "$MANAGER" drift comfyui obsidian openclaw
  [ "$status" -eq 0 ]
  grep -qxF "$(printf 'app-outdated\tcomfyui 1.1.9\tolder than the latest 1.3.0: in the box: dotfiles apps upgrade comfyui')" <<<"$output"
  grep -qxF "$(printf 'app-outdated\tobsidian 1.12.0\tolder than the latest 1.15.2: in the box: dotfiles apps upgrade obsidian')" <<<"$output"
  grep -qxF "$(printf 'app-outdated\topenclaw 2026.12.1\tolder than the latest 2026.12.14: in the box: dotfiles apps upgrade openclaw')" <<<"$output"
  run "$MANAGER" preview comfyui
  [[ "$output" == *"installed (apt 1.1.9, older than the latest 1.3.0: in the box: dotfiles apps upgrade comfyui)"* ]] || false
  : > "$HOME/calls"
  run "$MANAGER" apply comfyui obsidian openclaw
  [ "$status" -eq 0 ]
  ! grep -q -e '^apt-get' -e '^curl' "$HOME/calls" || false
  # Not selected: app-unselected only.
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\tcomfyui\t'* ]] || false
  [[ "$output" != *app-outdated* ]] || false
  # At the latest, or newer from Comfy's apt source, with or without an epoch: nothing.
  echo comfyui-desktop-2 > "$HOME/debs"
  for v in 1.3.0-261215j6adxhuvh 1.3.2-2612200abc 1:1.4.0-x; do
    echo "comfyui-desktop-2 $v" > "$HOME/deb-versions"
    run "$MANAGER" drift comfyui
    [ -z "$output" ]
    run "$MANAGER" preview comfyui
    [[ "$output" == *'installed (apt)'* ]] || false
  done
  echo 'comfyui-desktop-2 1:1.0.0-x' > "$HOME/deb-versions"
  run "$MANAGER" drift comfyui
  [[ "$output" == *$'app-outdated\tcomfyui 1.0.0\t'* ]] || false
}

@test "upgrade brings Comfy, Obsidian and OpenClaw to their feeds' latest, and finds OpenClaw running by its program" {
  in_box
  printf 'comfyui-desktop-2\nobsidian\nopen-claw\n' >> "$HOME/debs"
  printf 'comfyui-desktop-2 1.1.9-x\nobsidian 1.12.0\nopen-claw 2026.12.1\n' > "$HOME/deb-versions"
  export COMFY_LATEST=1.3.0 OBS_LATEST=1.15.2 CLAW_LATEST=2026.12.14
  # The menu launcher starts openclaw-desktop by name: its argv[0] is bare, its program is the package's.
  fake_proc 4300 1 openclaw-desktop
  ln -s /usr/bin/openclaw-desktop "$HOME/proc/4300/exe"
  run "$MANAGER" upgrade comfyui obsidian openclaw
  [ "$status" -eq 3 ]
  [[ "$output" == *'upgraded (comfyui-desktop-2 1.3.0)'* ]] || false
  [[ "$output" == *'upgraded (obsidian 1.15.2)'* ]] || false
  [[ "$output" == *'left for you: open-claw is running; quit it, then in the box: dotfiles apps upgrade openclaw'* ]] || false
  grep -q '^curl -fsSL -o .*/comfyui-desktop-2_amd64\.deb https://download.todesktop.com/241130tqe9q3y/comfyui-desktop-2-1\.3\.0-build-2612089j3jd34zh-amd64\.deb$' "$HOME/calls"
  grep -q '^curl -fsSL -o .*/obsidian_amd64\.deb https://github.com/obsidianmd/obsidian-releases/releases/download/v1\.15\.2/obsidian_1\.15\.2_amd64\.deb$' "$HOME/calls"
  ! grep -q -e 'open-claw_amd64' -e 'OpenClaw-2026.12.14-amd64.deb' "$HOME/calls" || false
  rm -rf "$HOME/proc"
  run "$MANAGER" upgrade openclaw
  [ "$status" -eq 0 ]
  grep -q '^curl -fsSL -o .*/open-claw_amd64\.deb https://github.com/openclaw/openclaw/releases/latest/download/OpenClaw-2026\.12\.14-amd64\.deb$' "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/open-claw_amd64\.deb$' "$HOME/calls"
}

@test "a feed naming a version that isn't a plain release, or no package for it, installs nothing" {
  in_box
  export COMFY_LATEST='1.3.0;x' CLAW_LATEST=2026.12.14-rc1
  run "$MANAGER" install comfyui
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read the latest comfyui-desktop-2 release from $COMFY_FEED; not installing it"* ]] || false
  run "$MANAGER" install openclaw
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not read the latest open-claw release from $OPENCLAW_FEED; not installing it"* ]] || false
  ! grep -q -e 'apt-get install -y' -e '_amd64\.deb ' "$HOME/calls" || false
  # The same for a tarball or release: Herdr's manifest naming a prerelease, blender.org's index no series.
  export HC_LATEST=0.1.23-rc1 BLENDER_LATEST=x.y
  run "$MANAGER" install herdr-core blender
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed: could not read the latest herdr-core release from https://releases.herdr.dev/core/latest.json"* ]] || false
  [[ "$output" == *"failed: could not read the latest blender release from $BLENDER_FEED"* ]] || false
  [ ! -e "$HOME/.local/bin/herdr-core" ] && [ ! -e "$HOME/.local/opt/blender" ]
  ! grep -q -e '\.tar\.gz ' -e '\.tar\.xz ' "$HOME/calls" || false
}

@test "on an apt-based host the upgrade is native; apt apps from a vendor's repository follow their own updates" {
  echo comfyui-desktop-2 >> "$HOME/debs"
  echo claude-desktop >> "$HOME/debs"
  printf 'comfyui-desktop-2 1.1.9-x\nclaude-desktop 0.0.1-1\n' > "$HOME/deb-versions"
  export COMFY_LATEST=1.3.0
  run "$MANAGER" drift comfyui claude-desktop
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"comfyui 1.1.9"$'\t'"older than the latest 1.3.0: dotfiles apps upgrade comfyui" ]
}

@test "a Blender older than blender.org's latest is app-outdated; upgrade swaps it in beside the old, never while it runs" {
  in_box
  O="$HOME/.local/opt/blender"
  mkdir -p "$O/blender-5.3.0-linux-x64"
  printf '#!/bin/sh\n' > "$O/blender-5.3.0-linux-x64/blender"; chmod +x "$O/blender-5.3.0-linux-x64/blender"
  printf '[Desktop Entry]\nExec=blender %%f\nIcon=blender\n' > "$O/blender-5.3.0-linux-x64/blender.desktop"
  ln -s blender-5.3.0-linux-x64 "$O/current"
  for l in $BLENDER_LIBS; do echo "$l" >> "$HOME/debs"; done
  export BLENDER_LATEST=5.3.1 BLENDER_URL=https://mirror.blender.org/release/Blender5.3/blender-5.3.1-linux-x64.tar.xz
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"blender 5.3.0"$'\t'"older than the latest 5.3.1: in the box: dotfiles apps upgrade blender" ]
  run "$MANAGER" preview blender
  [[ "$output" == *'installed (official tarball 5.3.0, older than the latest 5.3.1: in the box: dotfiles apps upgrade blender)'* ]] || false
  # apply never upgrades it.
  : > "$HOME/calls"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  ! grep -q '^curl' "$HOME/calls" || false
  [ "$(readlink "$O/current")" = blender-5.3.0-linux-x64 ]
  # Running, it is left alone: found by its program, which the kernel shows as its version folder's.
  fake_proc 4400 1 blender
  ln -s "$O/blender-5.3.0-linux-x64/blender" "$HOME/proc/4400/exe"
  run "$MANAGER" upgrade blender
  [ "$status" -eq 3 ]
  [[ "$output" == *'left for you: blender is running; quit it, then in the box: dotfiles apps upgrade blender'* ]] || false
  [ "$(readlink "$O/current")" = blender-5.3.0-linux-x64 ]
  [ ! -e "$O/blender-5.3.1-linux-x64" ]
  rm -rf "$HOME/proc/4400"
  run "$MANAGER" upgrade blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'upgrading blender 5.3.0 to 5.3.1 (sha256 checked)'* ]] || false
  [[ "$output" == *'upgraded (blender 5.3.1)'* ]] || false
  grep -q "^curl -fsSL -o .*/blender-5\.3\.1-linux-x64\.tar\.xz $BLENDER_URL\$" "$HOME/calls"
  [ "$(readlink "$O/current")" = blender-5.3.1-linux-x64 ]
  [ -x "$O/blender-5.3.1-linux-x64/blender" ]
  [ ! -e "$O/blender-5.3.0-linux-x64" ]
  grep -qxF "Exec=\"$O/current/blender\" %f" "$O/blender.desktop"
  run "$MANAGER" drift blender
  [ -z "$output" ]
  run "$MANAGER" upgrade blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'at the latest release (blender 5.3.1)'* ]] || false
  # A copy newer than blender.org's latest is not outdated.
  export BLENDER_LATEST=5.3.0 XDG_CACHE_HOME="$HOME/fresh-cache"
  run "$MANAGER" drift blender
  [ -z "$output" ]
}

@test "a catalog row's pin still installs that release, and upgrade brings an older copy to it" {
  in_box
  export DOTFILES_APPS_TABLE="$HOME/catalog.tsv"
  { echo '# id|platform|method|package|vendor|label|source|note'
    echo "blender|linux-x86_64|tarball|blender|tarball:$PIN_SHA256:$BLENDER_URL|-|https://www.blender.org/download/|Pinned"
    echo "herdr-core|linux-x86_64|release|herdr-core|release:0.1.22:$PIN_HC_SHA256:https://releases.herdr.dev/core/0.1.22/herdr-core-linux-x86_64.tar.gz|-|https://releases.herdr.dev|Pinned"
  } > "$DOTFILES_APPS_TABLE"
  for l in $BLENDER_LIBS; do echo "$l" >> "$HOME/debs"; done
  run "$MANAGER" preview blender herdr-core
  [[ "$output" == *"not installed (official tarball, pinned 5.3.0, $BLENDER_URL, sha256 checked, in the box"* ]] || false
  [[ "$output" == *'not installed (release into ~/.local/bin, pinned 0.1.22, https://releases.herdr.dev/core/0.1.22/herdr-core-linux-x86_64.tar.gz, sha256 checked)'* ]] || false
  # HC_LATEST and BLENDER_LATEST would name newer releases: a pinned row never reads a feed.
  export BLENDER_LATEST=5.3.1 HC_LATEST=0.1.23
  mkdir -p "$HOME/.local/bin"
  printf '#!/bin/sh\necho "hc 0.1.21"\n' > "$HOME/.local/bin/herdr-core"; chmod +x "$HOME/.local/bin/herdr-core"
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [ "$(readlink "$HOME/.local/opt/blender/current")" = blender-5.3.0-linux-x64 ]
  ! grep -q -e 'mirror.blender.org/release/ *$' -e 'latest.json' "$HOME/calls" || false
  run "$MANAGER" drift blender herdr-core
  [ "$output" = "app-outdated"$'\t'"herdr-core 0.1.21"$'\t'"older than the pinned 0.1.22: dotfiles apps upgrade herdr-core" ]
  run "$MANAGER" upgrade blender herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'at its pinned release 5.3.0 or newer (blender 5.3.0)'* ]] || false
  [[ "$output" == *'upgraded (herdr-core 0.1.22; one already running keeps its version until it restarts)'* ]] || false
  [ "$("$HOME/.local/bin/herdr-core" --version)" = "hc 0.1.22" ]
  run "$MANAGER" drift blender herdr-core
  [ -z "$output" ]
}

@test "Homebrew apps pin nothing, so they are never app-outdated" {
  printf 'cask claude-code@latest\ncask codex\nformula herdr\n' > "$HOME/installed"
  run "$MANAGER" drift claude-code codex herdr-cli
  [ "$status" -eq 0 ]
  [[ "$output" != *app-outdated* ]] || false
}

@test "plain Ubuntu host: apt apps install natively, with no export or host crossing" {
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y claude-desktop libsecret-1-0' "$HOME/calls"
  ! grep -q -e '^distrobox-export' -e '^host-exec' -e '^xdg-mime' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/applications/com.anthropic.Claude.desktop" ]
}

@test "no terminal and sudo needs a password: apply skips the apt app, records it and still succeeds" {
  export SUDO_ASKS=1 DOTFILES_ROOT_STEPS="$HOME/root-steps"
  run "$MANAGER" apply claude-desktop herdr-desktop </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *'claude-desktop: skipped: apt install claude-desktop needs root'* ]] || false
  [[ "$output" == *"run it yourself: dotfiles apps install claude-desktop"* ]] || false
  ! grep -q '^sudo' "$HOME/calls" || false
  [ -x "$HOME/.local/bin/herdr-app" ] # the apps that need no root still install
  [ "$(cat "$DOTFILES_ROOT_STEPS")" = "dotfiles apps install claude-desktop" ]
  run "$MANAGER" apply claude-desktop </dev/null
  [ "$(grep -c . "$DOTFILES_ROOT_STEPS")" -eq 1 ] # recorded once
}

@test "in the box: a skipped root step says to run it in the box; Blender's libraries too" {
  in_box
  export SUDO_ASKS=1 DOTFILES_ROOT_STEPS="$HOME/root-steps"
  run "$MANAGER" apply claude-desktop blender </dev/null
  [ "$status" -eq 0 ]
  grep -qx 'in the box: dotfiles apps install claude-desktop' "$DOTFILES_ROOT_STEPS"
  grep -qx "in the box: sudo apt-get install -y $BLENDER_LIBS" "$DOTFILES_ROOT_STEPS"
  ! grep -q '^sudo' "$HOME/calls" || false
}

@test "a Linux host without apt skips apt apps instead of failing" {
  mkdir -p "$HOME/sys"
  for t in awk sed grep tr uname dirname readlink cat; do ln -s "$(command -v "$t")" "$HOME/sys/$t"; done
  run env PATH="$HOME/sys" "$BASH" "$MANAGER" apply claude-desktop
  [ "$status" -eq 0 ]
  [[ "$output" == *'claude-desktop: skipped: needs apt (Debian or Ubuntu)'* ]] || false
}

@test "Herdr desktop runs Herdr's installer only when the app is missing" {
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  [ -x "$HOME/.local/bin/herdr-app" ]
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (vendor installer; it updates itself)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
  rm "$HOME/.local/bin/herdr-app"
  export FAIL_CURL=1
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 1 ]
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  unset FAIL_CURL
  run "$MANAGER" install herdr-desktop
  grep -qx 'brew install --cask herdr-app' "$HOME/calls"
}

with_jq() { # jq from the real PATH (the stubs' PATH leaves out Homebrew)
  local j; j="$(PATH="$ORIG_PATH" command -v jq)" || skip "jq not installed"
  ln -sf "$j" "$HOME/bin/jq"
}
herdr_installed() { # Herdr's installer already ran: its app link and its host launcher
  mkdir -p "$HOME/.local/bin"; printf '#!/bin/sh\n' > "$HOME/.local/bin/herdr-app"; chmod +x "$HOME/.local/bin/herdr-app"
  printf '[Desktop Entry]\nType=Application\nName=Herdr\nExec=%s\nIcon=herdr-app\nStartupWMClass=herdr-app\n' \
    "$HOME/.local/bin/herdr-app" > "$HOME/.local/share/applications/herdr-app.desktop"
}
HERDR_CORE_WRAPPER='$HOME/.local/libexec/herdr-box/herdr-core'

@test "in the box: Herdr desktop runs from the box's launcher, its host launcher opens the box, its core is the wrapper" {
  in_box; with_jq; herdr_installed
  A="$HOME/.local/share/applications" S="$HOME/.config/herdr-app/settings.json"
  mkdir -p "${S%/*}"; printf '{"zoom": 1.5, "sounds": {"enabled": true}}\n' > "$S"
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (vendor installer; it updates itself)'* ]] || false
  grep -qx "Exec=$HOME/.local/libexec/herdr-box/herdr-app" "$HOME/.local/share/dotfiles/herdr-app.desktop"
  grep -qx "distrobox-export --app $HOME/.local/share/dotfiles/herdr-app.desktop" "$HOME/calls"
  [ -f "$A/ubuntu-dev-herdr-app.desktop" ]
  grep -qx 'NoDisplay=true' "$A/herdr-app.desktop"
  grep -qx 'X-Dotfiles-Alias-Of=ubuntu-dev-herdr-app.desktop' "$A/herdr-app.desktop"
  grep -q '^Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- ' "$A/herdr-app.desktop"
  [ "$(jq -r .core "$S")" = "$(eval echo "$HERDR_CORE_WRAPPER")" ]
  [ "$(jq -c '[.zoom, .sounds.enabled]' "$S")" = '[1.5,true]' ]
  ! grep -q '^curl ' "$HOME/calls" || false
  cp "$S" "$HOME/settings-before"
  run "$MANAGER" apply herdr-desktop
  [ "$status" -eq 0 ]
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
  cmp "$S" "$HOME/settings-before"
}

@test "in the box: a fresh Herdr desktop install is set up the same way, with a new settings file" {
  in_box; with_jq
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  grep -q '^curl -fsSL -o .*/install\.sh https://releases\.herdr\.dev/app/install\.sh$' "$HOME/calls"
  [ -f "$HOME/.local/share/applications/ubuntu-dev-herdr-app.desktop" ]
  [ "$(jq -r .core "$HOME/.config/herdr-app/settings.json")" = "$(eval echo "$HERDR_CORE_WRAPPER")" ]
}

@test "in the box: another install's herdr-app.desktop is left alone, and bad settings fail without a change" {
  in_box; with_jq; herdr_installed
  A="$HOME/.local/share/applications" S="$HOME/.config/herdr-app/settings.json"
  printf '[Desktop Entry]\nName=Herdr (Flatpak)\nExec=flatpak run dev.herdr.App\n' > "$A/herdr-app.desktop"; cp "$A/herdr-app.desktop" "$HOME/other"
  mkdir -p "${S%/*}"; echo 'not json' > "$S"
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 1 ]
  [[ "$output" == *'herdr-app.desktop belongs to another install'* ]] || false
  [[ "$output" == *"isn't valid JSON"* ]] || false
  cmp "$A/herdr-app.desktop" "$HOME/other"
  [ "$(cat "$S")" = 'not json' ]
}

@test "Ubuntu host and macOS: Herdr desktop gets no box launcher and no core setting" {
  with_jq
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  ! grep -q '^distrobox-export' "$HOME/calls" || false
  [ ! -e "$HOME/.config/herdr-app/settings.json" ]
  [ ! -e "$HOME/.local/share/applications/herdr-app.desktop" ]
  run "$MANAGER" drift herdr-desktop
  [[ "$output" != *app-host* ]] || false
}

fake_proc() { # <pid> <in-box: 0|1> <argv...> : a process table entry for drift
  local pid="$1" box="$2"; shift 2
  mkdir -p "$HOME/proc/$pid/root/run"
  [ "$box" = 0 ] || : > "$HOME/proc/$pid/root/run/.containerenv"
  printf '%s\0' "$@" > "$HOME/proc/$pid/cmdline"
}

@test "Bazzite drift names Herdr desktop or its core running on the host, and not their box copies or launchers" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox DOTFILES_APPS_PROC="$HOME/proc"
  with_jq; herdr_installed
  fake_proc 101 0 "$HOME/.local/bin/herdr-app"
  fake_proc 102 0 "$HOME/.local/bin/herdr-core" serve
  fake_proc 103 1 "$HOME/.local/bin/herdr-core" serve
  fake_proc 104 1 "$HOME/.local/bin/herdr-app"
  fake_proc 105 0 /usr/bin/distrobox-enter -n ubuntu-dev -- "$HOME/.local/libexec/herdr-box/herdr-app"
  fake_proc 106 0 /usr/bin/podman exec ubuntu-dev "$HOME/.local/bin/herdr-core" serve
  fake_proc 107 0 "$HOME/.local/bin/herdr-core" hold --socket x
  run "$MANAGER" drift herdr-desktop
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-host-run' <<<"$output")" -eq 2 ]
  grep -q $'^app-host-run\therdr-desktop pid 101\t' <<<"$output"
  grep -q $'^app-host-run\therdr-core pid 102\t' <<<"$output"
  grep -qxF "app-host-launch$(printf '\t')herdr-desktop $HOME/.local/share/applications/herdr-app.desktop$(printf '\t')dotfiles apply, in the box" <<<"$output"
  grep -q $'^app-host-launch\therdr-desktop core unset\t' <<<"$output"
  rm -rf "$HOME/proc/101" "$HOME/proc/102"
  touch "$DOTFILES_APPS_CONTAINER_MARKER"
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  run "$MANAGER" drift herdr-desktop
  [ "$status" -eq 0 ]
  [[ "$output" != *app-host* ]] || false
  run "$MANAGER" drift herdr-cli
  [[ "$output" != *app-host* ]] || false
}

@test "herdr-core installs Herdr's latest hc release into ~/.local/bin with an hc link, once" {
  B="$HOME/.local/bin"
  run "$MANAGER" preview herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *"not installed (release into ~/.local/bin, the vendor's latest release, checked against its published sum)"* ]] || false
  ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (herdr-core 0.1.22)'* ]] || false
  grep -q '^curl -fsSL --max-time 60 -o .* https://releases\.herdr\.dev/core/latest\.json$' "$HOME/calls"
  grep -q '^curl -fsSL -o .*/herdr-core-linux-x86_64\.tar\.gz https://releases\.herdr\.dev/core/0\.1\.22/herdr-core-linux-x86_64\.tar\.gz$' "$HOME/calls"
  [ "$("$B/herdr-core" --version)" = "hc 0.1.22" ]
  [ "$(readlink "$B/hc")" = herdr-core ]
  [ ! -e "$B/LICENSE" ]
  ! ls -A "$B" | grep -q '^\.' || false
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ]
  run "$MANAGER" apply herdr-core
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Bazzite: herdr-core installs from the host or the box into the one shared copy" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" install herdr-core codex
  [ "$status" -eq 3 ]
  [[ "$output" == *'Homebrew apps install in the box'* ]] || false
  [ -x "$HOME/.local/bin/herdr-core" ]
  touch "$DOTFILES_APPS_CONTAINER_MARKER"
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (herdr-core 0.1.22)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ]
  ! grep -q -e '^distrobox-export' -e '^host-exec' "$HOME/calls" || false
}

@test "a bad sum or a wrong version leaves no herdr-core, and the other apps still install" {
  B="$HOME/.local/bin"
  export BAD_SUM=gz
  run "$MANAGER" install herdr-core codex
  [ "$status" -eq 1 ]
  [[ "$output" == *'herdr-core-linux-x86_64.tar.gz failed its sha256 check'* ]] || false
  [ ! -e "$B/herdr-core" ] && [ ! -e "$B/hc" ] && [ ! -e "$B/.herdr-core.new" ]
  grep -qx 'brew install --cask codex' "$HOME/calls"
  unset BAD_SUM
  export HC_STUB_VERSION=0.1.21
  run "$MANAGER" install herdr-core
  [ "$status" -eq 1 ]
  [[ "$output" == *"the downloaded herdr-core doesn't run here as version 0.1.22"* ]] || false
  [ ! -e "$B/herdr-core" ] && [ ! -e "$B/hc" ] && [ ! -e "$B/.herdr-core.new" ]
}

@test "an hc newer than Herdr's latest is left alone; drift reports one whose version can't be read" {
  B="$HOME/.local/bin"
  mkdir -p "$B"
  printf '#!/bin/sh\necho "hc 0.1.23"\n' > "$B/herdr-core"; chmod +x "$B/herdr-core"
  cp "$B/herdr-core" "$HOME/kept"
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (herdr-core 0.1.23)'* ]] || false
  ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
  run "$MANAGER" upgrade herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'at the latest release (herdr-core 0.1.23)'* ]] || false
  cmp "$HOME/kept" "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '#!/bin/sh\nexit 1\n' > "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$output" = "app-version"$'\t'"herdr-core unknown"$'\t'"its version can't be read: dotfiles apps upgrade herdr-core puts the latest in place" ]
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\therdr-core\tdotfiles apps enable herdr-core (or /codify)'* ]] || false
  [[ "$output" != *app-version* ]] || false
  rm "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [[ "$output" == *$'app-missing\therdr-core\tdotfiles apps install herdr-core'* ]] || false
}

@test "an hc older than Herdr's latest is app-outdated; upgrade swaps it in place from either side, even while it runs" {
  B="$HOME/.local/bin"
  mkdir -p "$B"
  printf '#!/bin/sh\necho "hc 0.1.21"\n' > "$B/herdr-core"; chmod +x "$B/herdr-core"
  export DOTFILES_APPS_INSTALL_TARGET=distrobox # the shared home: the upgrade needs no box
  A="older than the latest 0.1.22: dotfiles apps upgrade herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"herdr-core 0.1.21"$'\t'"$A" ]
  run "$MANAGER" preview herdr-core
  [[ "$output" == *"installed (herdr-core 0.1.21, $A)"* ]] || false
  : > "$HOME/calls"
  run "$MANAGER" apply herdr-core
  [ "$status" -eq 0 ]
  ! grep -q '^curl ' "$HOME/calls" || false
  # A running core keeps its inode: the new program replaces the old in one rename.
  fake_proc 4500 0 "$B/herdr-core" serve
  run "$MANAGER" upgrade herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'upgrading herdr-core 0.1.21 to 0.1.22 (sha256 checked)'* ]] || false
  [[ "$output" == *'upgraded (herdr-core 0.1.22; one already running keeps its version until it restarts)'* ]] || false
  [ "$("$B/herdr-core" --version)" = "hc 0.1.22" ]
  [ "$(readlink "$B/hc")" = herdr-core ]
  run "$MANAGER" drift herdr-core
  [ -z "$output" ]
  # A copy elsewhere on PATH is its installer's: drift and upgrade leave it to that.
  rm "$B/herdr-core" "$B/hc"
  printf '#!/bin/sh\necho "hc 0.1.21"\n' > "$HOME/bin/herdr-core"; chmod +x "$HOME/bin/herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$output" = "app-outdated"$'\t'"herdr-core 0.1.21"$'\t'"older than the latest 0.1.22: bring it to 0.1.22 with the vendor's own updater" ]
  run "$MANAGER" upgrade herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *"not upgraded here: $HOME/bin/herdr-core is another install's; its own updater moves it"* ]] || false
  [ ! -e "$B/herdr-core" ]
}

@test "another hc keeps its name; herdr-core still installs beside it" {
  B="$HOME/.local/bin"
  mkdir -p "$B"
  printf '#!/bin/sh\n' > "$B/hc"; chmod +x "$B/hc"
  cp "$B/hc" "$HOME/kept"
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'another hc is already installed; herdr-core is in'* ]] || false
  cmp "$HOME/kept" "$B/hc"
  [ -x "$B/herdr-core" ]
}

@test "herdr-core routes: Herdr's latest release on Linux x86_64 only" {
  run "$MANAGER" routes
  [[ "$output" == *$'herdr-core\trelease\therdr-core\t-'* ]] || false
  for plat in linux:arm64 darwin:arm64; do
    export DOTFILES_APPS_OS="${plat%%:*}" DOTFILES_APPS_ARCH="${plat#*:}"
    run "$MANAGER" install herdr-core
    [ "$status" -eq 3 ]
    [[ "$output" == *"no route for $DOTFILES_APPS_OS/arm64"* ]] || false
    ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
    run "$CLI"
    [[ "$output" == *"herdr-core       off  not available here"* ]] || false
  done
  export DOTFILES_APPS_OS=linux DOTFILES_APPS_ARCH=x86_64
  run "$CLI"
  [[ "$output" == *"herdr-core       off  official release herdr-core (~/.local/bin; on Bazzite the host and the box share it)"* ]] || false
}

@test "the shipped Blender and herdr-core rows install their vendors' latest releases" {
  awk -F '|' '($1 == "herdr-core" && $3 == "release") || ($1 == "blender" && $3 == "tarball")' "$REPO/lib/workstation-apps.tsv" > "$HOME/rows"
  [ "$(wc -l < "$HOME/rows")" -eq 2 ]
  while IFS='|' read -r _ _ method _ vendor _ _ _; do
    [ "$vendor" = "$method:latest" ]
  done < "$HOME/rows"
}

@test "drift checks apt apps in the box and leaves them alone on the Bazzite host" {
  echo claude-desktop >> "$HOME/debs"
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  [[ "$output" != *claude-desktop* ]] || false
  touch "$DOTFILES_APPS_CONTAINER_MARKER"
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\tclaude-desktop\tdotfiles apps enable claude-desktop (or /codify)'* ]] || false
  run "$MANAGER" drift claude-desktop chatgpt-desktop
  [[ "$output" == *$'app-missing\tchatgpt-desktop\tdotfiles apps install chatgpt-desktop'* ]] || false
  [[ "$output" != *$'\tclaude-desktop\t'* ]] || false
}

@test "without Homebrew, apply skips Homebrew apps instead of failing" {
  mkdir -p "$HOME/sys"
  for t in awk sed grep tr uname dirname readlink cat; do ln -s "$(command -v "$t")" "$HOME/sys/$t"; done
  run env PATH="$HOME/sys" "$BASH" "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *'codex: skipped: Homebrew not found'* ]] || false
}

@test "community packages are labelled wherever they are listed" {
  fixture
  run "$MANAGER" preview sculptor
  [[ "$output" == *'apt sculptor [community]'* ]] || false
  run "$CLI" list
  [[ "$output" == *'sculptor         off  apt sculptor (in the box on Bazzite, exported to the host menu) [community]'* ]] || false
  export DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" preview sculptor
  [ "$status" -eq 0 ]
  [[ "$output" == *'no route for linux/arm64'* ]] || false
}

@test "the shipped catalog adds no community package without approval" {
  run awk -F '|' '!/^#/ && NF && $6 != "-"' "$REPO/lib/workstation-apps.tsv"
  [ -z "$output" ]
}

@test "a vendor copy of a Homebrew app is reported and skipped, never doubled" {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/claude/versions" "$HOME/.claude"
  : > "$HOME/.local/share/claude/versions/1.0"
  ln -s "$HOME/.local/share/claude/versions/1.0" "$HOME/.local/bin/claude"
  run "$MANAGER" install claude-code
  [ "$status" -eq 3 ]
  [[ "$output" == *"found $HOME/.local/bin/claude (vendor installer)"* ]] || false
  [[ "$output" == *'dotfiles apps vendor remove claude-code'* ]] || false
  ! grep -q '^brew install' "$HOME/calls" || false
  run "$MANAGER" vendor
  [ "$status" -eq 0 ]
  [[ "$output" == *"claude-code: $HOME/.local/bin/claude (vendor installer)"* ]] || false
}

@test "an npm global under Homebrew's Node is a vendor copy, removed with npm" {
  mkdir -p "$HOME/brew/lib/node_modules/@anthropic-ai/claude-code"
  : > "$HOME/brew/lib/node_modules/@anthropic-ai/claude-code/cli.js"
  chmod +x "$HOME/brew/lib/node_modules/@anthropic-ai/claude-code/cli.js"
  ln -s ../lib/node_modules/@anthropic-ai/claude-code/cli.js "$HOME/brew/bin/claude"
  run "$MANAGER" install claude-code
  [ "$status" -eq 3 ]
  [[ "$output" == *"found $HOME/brew/bin/claude (global npm package @anthropic-ai/claude-code)"* ]] || false
  ! grep -q '^brew install' "$HOME/calls" || false
  run "$MANAGER" drift claude-code
  [[ "$output" == *$'app-vendor\tclaude-code '"$HOME/brew/bin/claude"* ]] || false
  run "$MANAGER" vendor remove claude-code <<<"y"
  [ "$status" -eq 0 ]
  grep -qxF "npm uninstall -g --prefix $(cd -P "$HOME/brew" && pwd) @anthropic-ai/claude-code" "$HOME/calls"
}

@test "vendor remove asks first and removes nothing unless you confirm" {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/claude/versions" "$HOME/.claude"
  : > "$HOME/.local/share/claude/versions/1.0"
  ln -s "$HOME/.local/share/claude/versions/1.0" "$HOME/.local/bin/claude"
  run "$MANAGER" vendor remove claude-code </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *'nothing removed'* ]] || false
  [ -L "$HOME/.local/bin/claude" ]
  run "$MANAGER" vendor remove claude-code <<<"n"
  [ "$status" -eq 1 ]
  [ -L "$HOME/.local/bin/claude" ]
  run "$MANAGER" vendor remove claude-code <<<"y"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/bin/claude" ] && [ ! -L "$HOME/.local/bin/claude" ]
  [ ! -e "$HOME/.local/share/claude" ]
  [ -d "$HOME/.claude" ]
  run "$MANAGER" install claude-code
  [ "$status" -eq 0 ]
  grep -qx 'brew install --cask claude-code@latest' "$HOME/calls"
  run "$MANAGER" vendor claude-code
  [[ "$output" == *'no copies outside Homebrew'* ]] || false
}

@test "an npm-installed copy is removed with npm, not rm" {
  mkdir -p "$HOME/.local/bin" "$HOME/npm/lib/node_modules/@openai/codex/bin"
  : > "$HOME/npm/lib/node_modules/@openai/codex/bin/codex.js"
  ln -s "$HOME/npm/lib/node_modules/@openai/codex/bin/codex.js" "$HOME/.local/bin/codex"
  run "$MANAGER" vendor codex
  [[ "$output" == *'global npm package @openai/codex'* ]] || false
  run "$MANAGER" vendor remove codex <<<"y"
  [ "$status" -eq 0 ]
  [[ "$output" == *"npm uninstall -g --prefix $(cd -P "$HOME/npm" && pwd) @openai/codex"* ]] || false
  grep -qxF "npm uninstall -g --prefix $(cd -P "$HOME/npm" && pwd) @openai/codex" "$HOME/calls"
}

@test "a bun or yarn global is reported, and vendor remove leaves it to that package manager" {
  mkdir -p "$HOME/.bun/bin" "$HOME/.bun/install/global/node_modules/@anthropic-ai/claude-code"
  : > "$HOME/.bun/install/global/node_modules/@anthropic-ai/claude-code/cli.js"
  chmod +x "$HOME/.bun/install/global/node_modules/@anthropic-ai/claude-code/cli.js"
  ln -s "$HOME/.bun/install/global/node_modules/@anthropic-ai/claude-code/cli.js" "$HOME/.bun/bin/claude"
  export PATH="$HOME/.bun/bin:$PATH"
  run "$MANAGER" vendor claude-code
  [[ "$output" == *"$HOME/.bun/bin/claude (global package @anthropic-ai/claude-code from another package manager"* ]] || false
  run "$MANAGER" vendor remove claude-code <<<"y"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$HOME/.bun/bin/claude (global package @anthropic-ai/claude-code): uninstall it with the package manager that installed it"* ]] || false
  [[ "$output" != *'removed.'* ]] || false
  [ -L "$HOME/.bun/bin/claude" ]
  ! grep -q '^npm' "$HOME/calls" || false
}

@test "a macOS app bundle Homebrew doesn't manage goes to the Trash only when confirmed" {
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  mkdir -p "$HOME/Applications/Claude.app/Contents"
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 3 ]
  ! grep -q '^brew install' "$HOME/calls" || false
  run "$MANAGER" vendor remove claude-desktop <<<"y"
  [ "$status" -eq 0 ]
  [ -d "$HOME/.Trash/Claude.app" ]
  [ ! -e "$HOME/Applications/Claude.app" ]
}

@test "apply never fails on manual, host-skipped or retired apps, and is quiet when installed" {
  export DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" apply codex blender future-app
  [ "$status" -eq 0 ]
  [[ "$output" == *'workstation-apps: future-app is no longer in the catalog; skipped. Remove it from the selection with: dotfiles apps disable future-app'* ]] || false
  [[ "$output" == *'workstation-apps: blender: manual'* ]] || false
  grep -qx 'brew install --cask codex' "$HOME/calls"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" apply herdr-cli
  [ "$status" -eq 0 ]
  [[ "$output" == *'herdr-cli: skipped'* ]] || false
  export FAIL_INSTALL=herdr DOTFILES_APPS_INSTALL_TARGET=host
  run "$MANAGER" apply herdr-cli
  [ "$status" -eq 1 ]
}

@test "drift flags selected-but-missing, installed-but-unselected, retired and vendor copies" {
  echo 'cask codex' >> "$HOME/installed"
  mkdir -p "$HOME/.local/bin"; : > "$HOME/.local/bin/claude"
  run "$MANAGER" drift herdr-cli claude-code retired-app
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-retired\tretired-app\tdotfiles apps disable retired-app'* ]] || false
  [[ "$output" == *$'app-missing\therdr-cli\tdotfiles apps install herdr-cli'* ]] || false
  [[ "$output" == *$'app-unselected\tcodex\tdotfiles apps enable codex (or /codify)'* ]] || false
  [[ "$output" == *$'app-vendor\tclaude-code '"$HOME/.local/bin/claude"$'\tdotfiles apps vendor remove claude-code'* ]] || false
  [[ "$output" != *blender* ]] || false
  ! grep -q 'install' "$HOME/calls" || false
}

@test "an installed claude-code cask meets the claude-code@latest row: no install, no app-missing" {
  echo 'cask claude-code' >> "$HOME/installed"; : > "$HOME/brew/bin/claude"
  run "$MANAGER" install claude-code
  [ "$status" -eq 0 ]
  ! grep -q '^brew install' "$HOME/calls" || false
  run "$MANAGER" drift claude-code
  [ "$status" -eq 0 ]
  [[ "$output" != *app-missing* && "$output" != *app-vendor* ]] || false
}

@test "drift flags an unselected app's vendor copies apart from Homebrew installs" {
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  mkdir -p "$HOME/.local/bin" "$HOME/Applications/Claude.app"
  : > "$HOME/.local/bin/herdr"
  echo 'cask codex' >> "$HOME/installed"; : > "$HOME/brew/bin/codex"
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-unselected-vendor\therdr-cli '"$HOME/.local/bin/herdr"$'\tdotfiles apps enable herdr-cli, then dotfiles apps vendor remove herdr-cli'* ]] || false
  [[ "$output" == *$'app-unselected-vendor\tclaude-desktop '"$HOME/Applications/Claude.app"$'\tdotfiles apps enable claude-desktop, then dotfiles apps vendor remove claude-desktop'* ]] || false
  [[ "$output" == *$'app-unselected\tcodex\t'* ]] || false
  [[ "$output" != *$'app-unselected-vendor\tcodex'* ]] || false
  [[ "$output" != *app-vendor* ]] || false
}

@test "enable and disable (and on/off) change only the selection; enable then applies" {
  run "$CLI" enable codex blender
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex", "blender"\]' "$CONFIG"
  grep -qx '# keep this' "$CONFIG"
  grep -qx 'agentPlugins = false' "$CONFIG"
  grep -qx 'chezmoi apply --include scripts' "$HOME/calls"
  run "$CLI" off blender
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex"\]' "$CONFIG"
  [[ "$output" == *'nothing was uninstalled'* ]] || false
  run "$CLI" on herdr-cli
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["herdr-cli", "codex"\]' "$CONFIG"
  run "$CLI" disable herdr-cli
  [ "$status" -eq 0 ]
  [ "$(installs)" -eq 0 ]
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -qx 'brew install --cask codex' "$HOME/calls"
}

@test "an extension's rows (dotfiles-ext) list, enable and install as <extension>/<id>; gone, they retire" {
  mkdir -p "$HOME/.local/state/dotfiles"
  printf '%s\n' '# dotfiles-ext: generated' \
    'alpha/tool|all|formula|alpha-tool|bin:alpha-tool|-|https://example.invalid/alpha|An example tool' \
    > "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
  run "$MANAGER" ids
  [ "$(tail -n 1 <<<"$output")" = alpha/tool ]
  run "$CLI" list
  [[ "$output" == *"alpha/tool       off  Homebrew formula alpha-tool"* ]] || false
  run "$CLI" enable alpha/tool codex
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex", "alpha/tool"\]' "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -qx 'brew install --formula alpha-tool' "$HOME/calls"
  rm "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
  run "$CLI" list
  [[ "$output" == *'alpha/tool       on   retired'* ]] || false
  run "$CLI" disable alpha/tool
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex"\]' "$CONFIG"
}

@test "a retired saved app warns and is skipped; it stays saved until disabled" {
  printf 'workstationApps = ["future-app", "codex"]\n' >> "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 0 ]
  [[ "$output" == *'future-app is no longer in the catalog; skipped'*'dotfiles apps disable future-app'* ]] || false
  grep -qx 'brew install --cask codex' "$HOME/calls"
  run "$CLI" list
  [[ "$output" == *'future-app       on   retired'* ]] || false
  run "$CLI" enable blender
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex", "blender", "future-app"\]' "$CONFIG"
  run "$CLI" disable future-app
  [ "$status" -eq 0 ]
  grep -qx 'workstationApps = \["codex", "blender"\]' "$CONFIG"
  run "$CLI" disable future-app
  [ "$status" -eq 2 ]
}

@test "empty selection is a no-op and a malformed one is never evaluated" {
  run "$CLI" install
  [ "$status" -eq 0 ]
  [ "$(installs)" -eq 0 ]
  printf 'workstationApps = bad\n' >> "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 2 ]
  [ "$(installs)" -eq 0 ]
}

@test "the selection is parsed only by commands that need it, and a trailing comment is fine" {
  printf 'workstationApps = [\n  "codex",\n]\n' >> "$CONFIG"
  run "$CLI" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *'enable <app>'* ]] || false
  run "$CLI" list
  [ "$status" -eq 0 ]
  [[ "$output" == *'one-line array'*'codex            ?'* ]] || false
  run "$CLI" preview codex
  [ "$status" -eq 0 ]
  run "$CLI" install
  [ "$status" -eq 2 ]
  [[ "$output" == *'one-line array'* ]] || false
  [ "$(installs)" -eq 0 ]
  printf '[data]\nworkstationApps = ["codex"] # mine\ninstallTarget = "host" # here\n' > "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -qx 'brew install --cask codex' "$HOME/calls"
}

@test "selection parser rejects missing commas and accepts TOML whitespace" {
  printf 'workstationApps = ["codex" "blender"]\n' >> "$CONFIG"
  run "$CLI" preview
  [ "$status" -eq 2 ]
  printf '[data]\nworkstationApps = [\t"codex"\t,\t"herdr-cli"\t]\n' > "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -qx 'brew install --cask codex' "$HOME/calls"
  grep -qx 'brew install --formula herdr' "$HOME/calls"
}

@test "saved distrobox target also guards the user command" {
  printf '[data]\ninstallTarget = "distrobox"\nworkstationApps = ["codex"]\n' > "$CONFIG"
  run "$CLI" install
  [ "$status" -eq 3 ]
  [ "$(installs)" -eq 0 ]
}

@test "without chezmoi the command never runs lib/ from the current directory" {
  unset DOTFILES_APPS_REPO
  rm "$HOME/bin/chezmoi"
  mkdir -p "$HOME/planted/lib"
  for f in workstation-apps.sh toml-set.sh; do printf '#!/bin/sh\necho PLANTED-RAN\n' > "$HOME/planted/lib/$f"; done
  touch "$HOME/planted/lib/workstation-apps.tsv"
  chmod +x "$HOME/planted/lib/"*.sh
  run env PATH="$HOME/bin:/usr/bin:/bin" "$BASH" -c 'cd "$1" && "$2" "$3" list' _ "$HOME/planted" "$BASH" "$CLI"
  [ "$status" -eq 1 ]
  [[ "$output" == *'chezmoi not found'* ]] || false
  [[ "$output" != *PLANTED-RAN* ]] || false
  DOTFILES_APPS_REPO=lib run "$CLI" list
  [ "$status" -eq 1 ]
}

@test "the apply step renders the saved selection and installs it" {
  render() { PATH="$ORIG_PATH" chezmoi --source "$REPO" --config "$HOME/render.toml" execute-template < "$REPO/home/.chezmoiscripts/run_before_01-workstation-apps.sh.tmpl"; }
  printf '[data]\n' > "$HOME/render.toml"
  run render
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '[data]\nworkstationApps = []\n' > "$HOME/render.toml"
  run render
  [ -z "$output" ]
  printf '[data]\nworkstationApps = "codex"\n' > "$HOME/render.toml"
  run render
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '[data]\ninstallTarget = "distrobox"\nworkstationApps = ["codex", "$(touch pwned)", "herdr-cli", "alpha/tool", "a/b/c"]\n' > "$HOME/render.toml"
  run render
  [ "$status" -eq 0 ]
  [[ "$output" == *'export DOTFILES_APPS_INSTALL_TARGET=distrobox'* ]] || false
  [[ "$output" == *'/lib/workstation-apps.sh" apply codex herdr-cli alpha/tool'* ]] || false
  [[ "$output" != *a/b/c* ]] || false
  [[ "$output" != *pwned* ]] || false
  printf '[data]\nworkstationApps = ["codex"]\n' > "$HOME/render.toml"
  render > "$HOME/apply.sh"
  run sh "$HOME/apply.sh"
  [ "$status" -eq 0 ]
  grep -qx 'brew install --cask codex' "$HOME/calls"
}

icon_cache() { # a stub gtk-update-icon-cache and an existing hicolor cache under the throwaway HOME
  printf '#!/bin/sh\nprintf "gtk-update-icon-cache %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/gtk-update-icon-cache"
  chmod +x "$HOME/bin/gtk-update-icon-cache"
  mkdir -p "$HOME/.local/share/icons/hicolor"; : > "$HOME/.local/share/icons/hicolor/icon-theme.cache"
}

@test "in the box: exporting an app refreshes the host's hicolor icon cache" {
  in_box; icon_cache
  run "$MANAGER" install claude-desktop
  [ "$status" -eq 0 ]
  grep -qx "host-exec gtk-update-icon-cache -f -t $HOME/.local/share/icons/hicolor" "$HOME/calls"
}

@test "Linux host: the Herdr installer is followed by a direct icon cache refresh" {
  icon_cache
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  grep -qx "gtk-update-icon-cache -f -t $HOME/.local/share/icons/hicolor" "$HOME/calls"
  ! grep -q '^host-exec gtk' "$HOME/calls" || false
}

@test "a missing hicolor dir or cache is a silent no-op" {
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  ! grep -q 'gtk-update-icon-cache' "$HOME/calls" || false
  rm -rf "$HOME/.local/bin/herdr-app"; icon_cache; rm "$HOME/.local/share/icons/hicolor/icon-theme.cache"
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  ! grep -q 'gtk-update-icon-cache' "$HOME/calls" || false
}

without_icon_tool() { # PATH keeps the system tools but no gtk-update-icon-cache, stub or real
  icon_cache; rm "$HOME/bin/gtk-update-icon-cache"
  mkdir -p "$HOME/sys"
  [ /bin -ef /usr/bin ] || ln -sf /bin/* "$HOME/sys/"
  ln -sf /usr/bin/* "$HOME/sys/"
  rm -f "$HOME/sys/gtk-update-icon-cache"
  NO_ICON_TOOL_PATH="$HOME/bin:$HOME/brew/bin:$HOME/shell:$HOME/sys"
  ! PATH="$NO_ICON_TOOL_PATH" command -v gtk-update-icon-cache || false
}

@test "Linux host without gtk-update-icon-cache: the Herdr install succeeds silently" {
  without_icon_tool
  run env PATH="$NO_ICON_TOOL_PATH" "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  [[ "$output" != *gtk-update-icon-cache* ]] || false
  [ -x "$HOME/.local/bin/herdr-app" ]
}

@test "in the box, a host without gtk-update-icon-cache: the export succeeds silently" {
  in_box; without_icon_tool
  run env PATH="$NO_ICON_TOOL_PATH" "$MANAGER" install claude-desktop
  [ "$status" -eq 0 ]
  [[ "$output" != *gtk-update-icon-cache* ]] || false
  grep -q '^distrobox-export --app claude-desktop' "$HOME/calls"
}

@test "a failing icon cache refresh never fails the install" {
  icon_cache
  printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$HOME/bin/gtk-update-icon-cache"
  run "$MANAGER" install herdr-desktop
  [ "$status" -eq 0 ]
  [[ "$output" != *boom* ]] || false
}

@test "macOS never refreshes an icon cache" {
  icon_cache
  export DOTFILES_APPS_OS=darwin DOTFILES_APPS_ARCH=arm64
  run "$MANAGER" install herdr-desktop claude-desktop
  [ "$status" -eq 0 ]
  ! grep -q 'gtk-update-icon-cache' "$HOME/calls" || false
}

@test "dotfiles apps runs it; the old name workstation-apps still does, for one release, and says so on stderr" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  local bin="$REPO/home/dot_local/bin"
  run --separate-stderr "$CLI" list
  [ "$status" -eq 0 ]
  local want="$output"
  run --separate-stderr "$bin/executable_dotfiles" apps list
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ -z "$stderr" ]
  run --separate-stderr "$bin/executable_workstation-apps" list
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ "$stderr" = "workstation-apps: deprecated, and gone in the next release; use: dotfiles apps list" ]
}

# Sunshine on the Bazzite host: stub rpm, rpm-ostree, systemctl and flatpak stand in for the host. $HOME/rpm-<package>
# holds a layered package's version, $HOME/svc-enabled and $HOME/svc-active the user service's state, and
# $HOME/flatpak-sunshine a Flatpak Sunshine. Every call is logged; nothing is layered.
sunshine_host() {
  in_box; with_jq
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"
  : > "$DOTFILES_APPS_NVIDIA"
  cat > "$HOME/bin/rpm" <<'STUB'
#!/bin/sh
printf 'rpm %s\n' "$*" >> "$HOME/calls"
case "$1" in
  -E) echo "${FEDORA_STUB:-45}" ;;
  -q) for p; do :; done
      if [ -f "$HOME/rpm-$p" ]; then cat "$HOME/rpm-$p"; else echo "package $p is not installed"; exit 1; fi ;;
  *) exit 2 ;;
esac
STUB
  cat > "$HOME/bin/rpm-ostree" <<'STUB'
#!/bin/sh
printf 'rpm-ostree %s\n' "$*" >> "$HOME/calls"
exit 2
STUB
  cat > "$HOME/bin/systemctl" <<'STUB'
#!/bin/sh
printf 'systemctl %s\n' "$*" >> "$HOME/calls"
case "$*" in
  "--user is-enabled "*) if [ -f "$HOME/svc-enabled" ]; then echo enabled; else echo disabled; exit 1; fi ;;
  "--user -q is-active "*) [ -f "$HOME/svc-active" ] ;;
  "--user enable --now "*) : > "$HOME/svc-enabled"; : > "$HOME/svc-active" ;;
  *) exit 2 ;;
esac
STUB
  printf '#!/bin/sh\nprintf "flatpak %%s\\n" "$*" >> "$HOME/calls"\n[ "$1" = info ] && [ -f "$HOME/flatpak-sunshine" ]\n' > "$HOME/bin/flatpak"
  chmod +x "$HOME/bin/rpm" "$HOME/bin/rpm-ostree" "$HOME/bin/systemctl" "$HOME/bin/flatpak"
  SUNSHINE_CONF="$HOME/.config/sunshine/sunshine.conf"
}
layer_sunshine() { echo "${1:-2026.914.233613}" > "$HOME/rpm-Sunshine"; }
sunshine_creds() { # what sunshine --creds writes: the username, a salt and the salted password hash
  mkdir -p "$HOME/.config/sunshine"
  printf '{\n    "username": "owner",\n    "salt": "Ab3dEf6hIj8kLm0n",\n    "password": "5E884898DA28047151D0E56F8DC6292773603D0D6AABBDD62A11EF721D1542D8"\n}\n' \
    > "$HOME/.config/sunshine/sunshine_state.json"
}
never_layers() { # no rpm-ostree change, no sudo, no download, ever
  ! grep -q -e '^rpm-ostree install' -e '^rpm-ostree upgrade' -e '^sudo ' -e '^curl ' "$HOME/calls" || false
}

@test "sunshine, not layered: apply prints the COPR repo file for the host's release, rpm-ostree install and a reboot, and runs none" {
  sunshine_host
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [[ "$output" == *'workstation-apps: sunshine: not layered on the host. dotfiles never layers packages; on the host, run:'* ]] || false
  grep -qxF '    sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:lizardbyte:stable.repo https://copr.fedorainfracloud.org/coprs/lizardbyte/stable/repo/fedora-45/lizardbyte-stable-fedora-45.repo' <<<"$output"
  grep -qxF '    sudo rpm-ostree install Sunshine' <<<"$output"
  grep -qxF '    systemctl reboot' <<<"$output"
  [[ "$output" == *'then run dotfiles apply again (RUNBOOK §14)'* ]] || false
  grep -q '^host-exec rpm -q' "$HOME/calls"
  never_layers
  ! grep -q -e '^systemctl --user enable' -e '^systemctl reboot' "$HOME/calls" || false
  [ ! -e "$SUNSHINE_CONF" ]
  FEDORA_STUB=46 run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  [[ "$output" == *'/repo/fedora-46/lizardbyte-stable-fedora-46.repo'* ]] || false
  never_layers
}

@test "sunshine, layered: apply sets KMS, NVENC at preset 4 with spatial AQ, no UPnP and a LAN-only web UI, keeps other settings, and enables its service once" {
  sunshine_host; layer_sunshine; sunshine_creds
  mkdir -p "${SUNSHINE_CONF%/*}"
  printf 'sunshine_name = desk\ncapture = portal\n  upnp=enabled\ncapture = wlr\n' > "$SUNSHINE_CONF"
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [ "$(cat "$SUNSHINE_CONF")" = "$(printf 'sunshine_name = desk\ncapture = kms\nupnp = disabled\nencoder = nvenc\nnvenc_preset = 4\nnvenc_spatial_aq = enabled\norigin_web_ui_allowed = lan')" ]
  [[ "$output" == *"workstation-apps: sunshine: capture = kms in $SUNSHINE_CONF"* ]] || false
  [ "$(grep -c '^systemctl --user enable --now app-dev.lizardbyte.app.Sunshine.service$' "$HOME/calls")" -eq 1 ]
  [[ "$output" != *'systemctl --user restart'* ]] || false
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(grep -c '^systemctl --user enable' "$HOME/calls")" -eq 1 ]
  run "$MANAGER" drift sunshine
  [[ "$output" != *sunshine* ]] || false
  never_layers
}

@test "sunshine: preview changes nothing; without NVIDIA the encoder and NVENC settings are left to Sunshine" {
  sunshine_host; layer_sunshine; sunshine_creds; rm -f "$DOTFILES_APPS_NVIDIA"
  run "$MANAGER" preview sunshine
  [ "$status" -eq 0 ]
  [[ "$output" == *'capture is unset; apply sets capture = kms'* ]] || false
  [[ "$output" == *'app-dev.lizardbyte.app.Sunshine.service is disabled; apply enables it'* ]] || false
  [[ "$output" == *'installed (layered Sunshine 2026.914.233613)'* ]] || false
  [ ! -e "$SUNSHINE_CONF" ]
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
  run "$MANAGER" install sunshine
  [ "$status" -eq 0 ]
  ! grep -q -e '^encoder' -e '^nvenc_' "$SUNSHINE_CONF" || false
  grep -qx 'capture = kms' "$SUNSHINE_CONF"
}

@test "sunshine: a settings change on a running service asks for a restart and never restarts it" {
  sunshine_host; layer_sunshine; sunshine_creds; : > "$HOME/svc-enabled"; : > "$HOME/svc-active"
  mkdir -p "${SUNSHINE_CONF%/*}"; printf 'capture = portal\n' > "$SUNSHINE_CONF"
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [[ "$output" == *'when no one is streaming, on the host: systemctl --user restart app-dev.lizardbyte.app.Sunshine.service'* ]] || false
  ! grep -q -e '^systemctl --user enable' -e '^systemctl --user restart' "$HOME/calls" || false
}

@test "sunshine older than the minimum is reported and never configured or enabled" {
  sunshine_host; layer_sunshine 2026.906.222525; sunshine_creds
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [[ "$output" == *'Sunshine 2026.906.222525 is older than 2026.914.233613, the minimum with its security fixes'* ]] || false
  [[ "$output" == *'sudo rpm-ostree upgrade, then systemctl reboot'* ]] || false
  [ ! -e "$SUNSHINE_CONF" ]
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
  run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  run "$MANAGER" drift sunshine
  grep -q $'^app-version\tsunshine 2026.906.222525\tolder than 2026.914.233613' <<<"$output"
  [[ "$output" != *app-service* ]] || false
  [[ "$output" != *app-config* ]] || false
  layer_sunshine 2026.1001.1
  run "$MANAGER" drift sunshine
  [[ "$output" != *app-version* ]] || false
  never_layers
}

@test "sunshine drift: missing, service off, settings changed, and a Flatpak or Homebrew copy" {
  sunshine_host
  run "$MANAGER" drift sunshine
  grep -qxF "app-missing$(printf '\t')sunshine$(printf '\t')dotfiles apps install sunshine prints the rpm-ostree commands to run on the host (RUNBOOK §14)" <<<"$output"
  layer_sunshine; sunshine_creds
  mkdir -p "${SUNSHINE_CONF%/*}" "$HOME/.config/systemd/user"; printf 'capture = portal\n' > "$SUNSHINE_CONF"
  : > "$HOME/flatpak-sunshine"; : > "$HOME/.config/systemd/user/homebrew.sunshine.service"
  run "$MANAGER" drift sunshine
  grep -q $'^app-service\tsunshine app-dev.lizardbyte.app.Sunshine.service disabled\tdotfiles apply enables it' <<<"$output"
  grep -q $'^app-config\tsunshine capture=portal\tdotfiles apply sets capture = kms in ' <<<"$output"
  grep -q $'^app-config\tsunshine upnp=unset\t' <<<"$output"
  grep -q $'^app-vendor\tsunshine flatpak dev.lizardbyte.app.Sunshine\ton the host: ujust setup-sunshine uninstall' <<<"$output"
  grep -q $'^app-vendor\tsunshine homebrew ' <<<"$output"
  [[ "$output" != *app-missing* ]] || false
  run "$MANAGER" apply sunshine
  [[ "$output" == *'also installed: flatpak dev.lizardbyte.app.Sunshine; on the host: ujust setup-sunshine uninstall'* ]] || false
  run "$MANAGER" drift
  grep -q $'^app-unselected\tsunshine\t' <<<"$output"
  [[ "$output" != *app-service* ]] || false
  never_layers
}

@test "sunshine without a web UI login: apply sets its settings but never starts it, and prints sunshine --creds" {
  sunshine_host; layer_sunshine
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  grep -qx 'capture = kms' "$SUNSHINE_CONF"
  [[ "$output" == *"its web UI login isn't set, so apply leaves app-dev.lizardbyte.app.Sunshine.service as it is. On the host, run sunshine --creds <username> <password>, then dotfiles apply (RUNBOOK §14)"* ]] || false
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
  run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
  run "$MANAGER" preview sunshine
  [[ "$output" == *'sunshine --creds <username> <password>'* ]] || false
  [[ "$output" != *'apply enables it'* ]] || false
  run "$MANAGER" drift sunshine
  grep -qxF "app-config$(printf '\t')sunshine Sunshine credentials unset$(printf '\t')on the host: sunshine --creds <username> <password>, then dotfiles apply (RUNBOOK §14)" <<<"$output"
  [[ "$output" != *app-service* ]] || false
  printf '{\n    "username": "",\n    "password": ""\n}\n' > "$HOME/.config/sunshine/sunshine_state.json"
  run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
  sunshine_creds
  run "$MANAGER" install sunshine
  [ "$status" -eq 0 ]
  [ "$(grep -c '^systemctl --user enable --now app-dev.lizardbyte.app.Sunshine.service$' "$HOME/calls")" -eq 1 ]
  run "$MANAGER" drift sunshine
  [[ "$output" != *sunshine* ]] || false
  never_layers
}

@test "sunshine is left alone on a host target, on macOS, and on a host without rpm-ostree" {
  sunshine_host
  layer_sunshine
  export DOTFILES_APPS_INSTALL_TARGET=host
  run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  [[ "$output" == *'Sunshine is layered only on an image-based host with a box (installTarget = distrobox)'* ]] || false
  run "$MANAGER" drift sunshine
  [[ "$output" != *sunshine* ]] || false
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  rm "$HOME/bin/rpm-ostree"
  run "$MANAGER" install sunshine
  [ "$status" -eq 3 ]
  [[ "$output" == *'skipped: the host has no rpm-ostree'* ]] || false
  export DOTFILES_APPS_OS=darwin
  run "$MANAGER" preview sunshine
  [[ "$output" == *'no route for darwin'* ]] || false
  [ ! -e "$SUNSHINE_CONF" ]
  ! grep -q '^systemctl --user enable' "$HOME/calls" || false
}

@test "dotfiles apps lists sunshine as layered on the Bazzite host" {
  run "$CLI" list
  [[ "$output" == *'sunshine         off  layered Sunshine (Bazzite host only; dotfiles prints the rpm-ostree commands)'* ]] || false
}

# Sunshine's app list: Desktop and Steam Big Picture, both with the display switch, keeping env and Steam.
@test "sunshine apps.json: apply replaces the sample Low Res Desktop, keeps env and the Steam entry, and is then clean" {
  sunshine_host; layer_sunshine; sunshine_creds
  local A="$HOME/.config/sunshine/apps.json" tool="$HOME/.local/libexec/dotfiles/sunshine-display"
  cat > "$A" <<'JSON'
{"env":{"PATH":"$(PATH):$(HOME)/.local/bin","X":"1"},"apps":[{"name":"Desktop","image-path":"desktop.png"},
{"name":"Low Res Desktop","image-path":"desktop-alt.png","prep-cmd":[{"do":"xrandr --output HDMI-1 --mode 1920x1080","undo":"xrandr --output HDMI-1 --mode 1920x1200"}]},
{"name":"Steam Big Picture","detached":["setsid steam steam://open/bigpicture"],"prep-cmd":[{"do":"","undo":"setsid steam steam://close/bigpicture"}],"image-path":"steam.png","auto-detach":"true"}]}
JSON
  run "$MANAGER" drift sunshine
  grep -q $'^app-config\tsunshine apps.json changed\tdotfiles apply sets its apps in ' <<<"$output"
  run "$MANAGER" apply sunshine
  [ "$status" -eq 0 ]
  [[ "$output" == *"apps Desktop and Steam Big Picture in $A"* ]] || false
  [ "$(jq -c '[.apps[].name]' "$A")" = '["Desktop","Steam Big Picture"]' ]
  [ "$(jq -r .env.X "$A")" = 1 ]
  [ "$(jq -r '.apps[1]["auto-detach"]' "$A")" = true ]
  [ "$(jq -c '.apps[0]["prep-cmd"]' "$A")" = "[{\"do\":\"$tool match\",\"undo\":\"$tool restore\"}]" ]
  # Steam Big Picture switches the display first, then keeps its own close-on-undo entry and detached launch.
  [ "$(jq -c '.apps[1]["prep-cmd"]' "$A")" = "[{\"do\":\"$tool match\",\"undo\":\"$tool restore\"},{\"do\":\"\",\"undo\":\"setsid steam steam://close/bigpicture\"}]" ]
  [ "$(jq -r '.apps[1].detached[0]' "$A")" = 'setsid steam steam://open/bigpicture' ]
  ! grep -q xrandr "$A" || false
  run "$MANAGER" drift sunshine
  [[ "$output" != *apps.json* ]] || false
  rm "$A"
  run "$MANAGER" preview sunshine
  [[ "$output" == *'apps.json is unset; apply sets Desktop and Steam Big Picture'* ]] || false
  [ ! -e "$A" ]
  run "$MANAGER" apply sunshine
  [ "$(jq -r .env.PATH "$A")" = '$(PATH):$(HOME)/.local/bin' ]
  [ "$(jq -r '.apps[1].detached[0]' "$A")" = 'setsid steam steam://open/bigpicture' ]
  [ "$(jq -r '.apps[0]["prep-cmd"][0].do' "$A")" = "$tool match" ]
  [ "$(jq -r '.apps[1]["prep-cmd"][0].do' "$A")" = "$tool match" ]
  [ "$(jq -r '.apps[1]["prep-cmd"] | length' "$A")" = 2 ]
  never_layers
}

# sunshine-display: a stub gdctl prints $HOME/gdctl-show for `show --verbose` and logs every `set` it is asked to do.
# A stub gnome-session-inhibit logs its arguments and waits until killed, as the real one does with --inhibit-only.
# gdctl_show writes that output in the tree format gdctl show --verbose prints on the Bazzite host (gdctl 49):
# a monitor HDMI-1 with the given modes, the first one current, and one logical monitor per connector given.
DISPLAY_TOOL="$REPO/home/dot_local/libexec/dotfiles/executable_sunshine-display"
gdctl_stub() {
  export DOTFILES_SUNSHINE_DISPLAY_STATE="$HOME/display-state"
  printf '#!/bin/sh\nif [ "$1" = show ]; then cat "$HOME/gdctl-show"; else echo "$*" >> "$HOME/gdctl-calls"; fi\n' > "$HOME/bin/gdctl"
  chmod +x "$HOME/bin/gdctl"
  export DOTFILES_SUNSHINE_INHIBIT_STATE="$HOME/inhibit-state"
  printf '#!/bin/sh\nexec 3>&-\necho "$*" >> "$HOME/inhibit-calls"\nwhile :; do sleep 0.1; done\n' > "$HOME/bin/gnome-session-inhibit"
  chmod +x "$HOME/bin/gnome-session-inhibit"
}
# The PID the inhibitor state records, once it has become the inhibitor (match returns before setsid has exec'd),
# and whether it is running.
inhibitor_pid() {
  local pid i; pid="$(cat "$DOTFILES_SUNSHINE_INHIBIT_STATE")"
  for i in $(seq 50); do
    [[ "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" != *gnome-session-inhibit* ]] || break
    sleep 0.1
  done
  echo "$pid"
}
running() { kill -0 "$1" 2>/dev/null; }
gdctl_show() { # <scale> <transform> <logical-monitor connectors, comma-separated> <current mode> [other modes...]
  local scale="$1" transform="$2" lms="$3" m c; shift 3
  { echo 'Monitors:'
    echo '└──Monitor HDMI-1 (Dell Inc. 34")'
    echo '   ├──Vendor: DEL'
    echo "   ├──Modes ($#)"
    for m in "$@"; do
      echo "   │   ├──$m"
      echo "   │   │   ├──Dimension: ${m%@*}"
      echo "   │   │   ├──Refresh rate: ${m#*@}"
      if [ "$m" = "$1" ]; then
        echo '   │   │   └──Properties: (2)'
        echo '   │   │       ├──is-current ⇒  yes'
        echo '   │   │       └──is-preferred ⇒  yes'
      else
        echo '   │   │   └──Properties: (0)'
      fi
    done
    echo '   └──Properties: (1)'
    echo '       └──is-builtin ⇒  no'
    echo
    echo 'Logical monitors:'
    for c in ${lms//,/ }; do
      echo '└──Logical monitor #1'
      echo '   ├──Position: (0, 0)'
      echo "   ├──Scale: $scale"
      echo "   ├──Transform: $transform"
      echo '   ├──Primary: yes'
      echo '   ├──Monitors: (1)'
      echo "   │   └──$c (Dell Inc. 34\")"
      echo '   └──Properties: (0)'
    done
    echo
    echo 'Properties: (1)'
    echo '└──layout-mode ⇒  logical'
  } > "$HOME/gdctl-show"
}
@test "sunshine-display: match switches to the client's size at its requested rate, and restore puts back the exact mode before it" {
  gdctl_stub
  gdctl_show 1.25 90 HDMI-1 3440x1440@49.987 3440x1440@29.993 1920x1080@59.939 1920x1080@120.000 1920x1080@50.000 2560x1080@75.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/gdctl-calls")" = 'set --logical-monitor --primary --transform 90 --monitor HDMI-1 --mode 1920x1080@59.939' ]
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p "$HOME/gdctl-calls")" = 'set --logical-monitor --primary --scale 1.25 --transform 90 --monitor HDMI-1 --mode 3440x1440@49.987' ]
  [ ! -e "$DOTFILES_SUNSHINE_DISPLAY_STATE" ]
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$HOME/gdctl-calls")" -eq 2 ]
}
@test "sunshine-display: match takes an exact size only, at its fastest rate when none matches the client's" {
  gdctl_stub
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 1920x1080@60.000 2560x1080@60.000 2560x1080@75.000 2560x1440@60.000
  SUNSHINE_CLIENT_WIDTH=2560 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=120 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/gdctl-calls")" = 'set --logical-monitor --primary --transform normal --monitor HDMI-1 --mode 2560x1080@75.000' ]
  run "$DISPLAY_TOOL" restore
  rm "$HOME/gdctl-calls"
  SUNSHINE_CLIENT_WIDTH=2560 SUNSHINE_CLIENT_HEIGHT=1080 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/gdctl-calls")" = 'set --logical-monitor --primary --transform normal --monitor HDMI-1 --mode 2560x1080@75.000' ]
}
@test "sunshine-display: a failing gdctl set forgets the mode, so restore does nothing; both exit 0" {
  gdctl_stub
  printf '#!/bin/sh\n[ "$1" = show ] && cat "$HOME/gdctl-show" || { echo "$*" >> "$HOME/gdctl-calls"; exit 1; }\n' > "$HOME/bin/gdctl"
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 1920x1080@60.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *"gdctl couldn't switch HDMI-1"* ]] || false
  [ ! -e "$DOTFILES_SUNSHINE_DISPLAY_STATE" ]
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$HOME/gdctl-calls")" -eq 1 ]
}
@test "sunshine-display: without a mode of the client's size, already in it, without client variables, with two monitors or without gdctl, the display is left as it is and exits 0" {
  gdctl_stub
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 2560x1080@60.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'HDMI-1 has no 1920x1080 mode; display left as it is'* ]] || false
  SUNSHINE_CLIENT_WIDTH=3840 SUNSHINE_CLIENT_HEIGHT=2160 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'HDMI-1 has no 3840x2160 mode; display left as it is'* ]] || false
  [ ! -e "$HOME/gdctl-calls" ]
  [ ! -e "$DOTFILES_SUNSHINE_DISPLAY_STATE" ]
  [ ! -e "$DOTFILES_SUNSHINE_DISPLAY_STATE" ]
  gdctl_show 1.0 normal HDMI-1 1920x1080@60.000 1920x1080@50.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'HDMI-1 is already 1920x1080@60.000'* ]] || false
  run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'no client resolution from Sunshine; display left as it is'* ]] || false
  [ ! -e "$HOME/gdctl-calls" ]
  gdctl_show 1.0 normal HDMI-1,DP-1 3440x1440@49.987 1920x1080@60.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'2 monitors are enabled; display left as it is'* ]] || false
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/gdctl-calls" ]
  mkdir -p "$HOME/nogdctl"
  run env PATH="$HOME/nogdctl" SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 /bin/sh "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'no gdctl; display left as it is'* ]] || false
  run "$DISPLAY_TOOL" bogus
  [ "$status" -eq 2 ]
}
@test "sunshine-display: match holds an idle and suspend inhibitor in its own session on every path, and restore stops it" {
  [ "$(uname -s)" = Linux ] || skip "the idle inhibitor uses /proc and setsid, Linux only"
  gdctl_stub
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 1920x1080@60.000
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  pid="$(inhibitor_pid)"
  running "$pid"
  [ "$(ps -o sid= -p "$pid" | tr -d ' ')" = "$pid" ]
  [ "$(cat "$HOME/inhibit-calls")" = '--app-id sunshine --reason Sunshine stream --inhibit idle:suspend --inhibit-only' ]
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  sleep 0.3; ! running "$pid"
  [ ! -e "$DOTFILES_SUNSHINE_INHIBIT_STATE" ]
  # The early exits: no client size, already in the mode, no mode of that size, two monitors.
  for case in nosize same nomode two; do
    gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 2560x1080@60.000
    case $case in
      nosize) run "$DISPLAY_TOOL" match ;;
      same) SUNSHINE_CLIENT_WIDTH=3440 SUNSHINE_CLIENT_HEIGHT=1440 run "$DISPLAY_TOOL" match ;;
      nomode) SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 run "$DISPLAY_TOOL" match ;;
      two) gdctl_show 1.0 normal HDMI-1,DP-1 3440x1440@49.987 1920x1080@60.000
        SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 run "$DISPLAY_TOOL" match ;;
    esac
    [ "$status" -eq 0 ]
    pid="$(inhibitor_pid)"; running "$pid"
    run "$DISPLAY_TOOL" restore
    [ "$status" -eq 0 ]
    sleep 0.3; ! running "$pid"
    [ ! -e "$DOTFILES_SUNSHINE_INHIBIT_STATE" ]
  done
}
@test "sunshine-display: match stops an inhibitor left by a stream that ended uncleanly, but never a reused PID" {
  [ "$(uname -s)" = Linux ] || skip "the idle inhibitor uses /proc and setsid, Linux only"
  gdctl_stub
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987
  run "$DISPLAY_TOOL" match
  old="$(inhibitor_pid)"; running "$old"
  run "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  new="$(inhibitor_pid)"
  [ "$new" != "$old" ]; running "$new"
  sleep 0.3; ! running "$old"
  run "$DISPLAY_TOOL" restore
  sleep 0.3; ! running "$new"
  # A recorded PID that is now another process is left alone.
  sleep 1000 3>&- & other=$!
  echo "$other" > "$DOTFILES_SUNSHINE_INHIBIT_STATE"
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
  running "$other"
  [ ! -e "$DOTFILES_SUNSHINE_INHIBIT_STATE" ]
  kill "$other"
}
@test "sunshine-display: without gnome-session-inhibit, match says so and still switches the display; restore exits 0" {
  gdctl_stub
  rm "$HOME/bin/gnome-session-inhibit"
  gdctl_show 1.0 normal HDMI-1 3440x1440@49.987 1920x1080@60.000
  mkdir "$HOME/tools"
  for t in sh cat rm tr cut awk; do ln -s "$(command -v "$t")" "$HOME/tools/$t"; done
  run env PATH="$HOME/bin:$HOME/tools" SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 "$DISPLAY_TOOL" match
  [ "$status" -eq 0 ]
  [[ "$output" == *'no gnome-session-inhibit; the host may go idle during the stream'* ]] || false
  [ "$(cat "$HOME/gdctl-calls")" = 'set --logical-monitor --primary --transform normal --monitor HDMI-1 --mode 1920x1080@60.000' ]
  [ ! -e "$DOTFILES_SUNSHINE_INHIBIT_STATE" ]
  run "$DISPLAY_TOOL" restore
  [ "$status" -eq 0 ]
}
