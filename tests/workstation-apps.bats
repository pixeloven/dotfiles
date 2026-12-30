#!/usr/bin/env bats
# dotfiles apps (workstation apps): the catalog, preview, install, the chezmoi apply step, drift lines and vendor
# copies. Stub brew, apt-get, dpkg-query, sudo, curl, gpg, sha256sum, sha512sum, distrobox-export,
# distrobox-host-exec, xdg-mime, update-desktop-database, npm and chezmoi log their calls into a
# throwaway HOME; PATH leaves out the real ~/.local/bin and Homebrew, so nothing real is found,
# downloaded, installed or exported. The stub curl writes small stand-ins for Blender's tarball and
# Herdr's hc release archive. The Sunshine and Docker tests add stub rpm, rpm-ostree, systemctl and flatpak for the host.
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
  unset XDG_CONFIG_HOME XDG_STATE_HOME DOTFILES_APPS_INSTALL_TARGET DOTFILES_APPS_TABLE DOTFILES_APPS_EXT_TABLE FAIL_INSTALL BAD_KEY BAD_SUM FAIL_CURL CONTAINER_ID HC_STUB_VERSION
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
  # SUDO_ASKS=1: sudo needs a password, so sudo -n fails; sudo -V asks for none.
  printf '#!/bin/sh\n[ "$1" != -V ] || exit 0\n[ "$1" != -n ] || exit "${SUDO_ASKS:-0}"\nprintf "sudo %%s\\n" "$*" >> "$HOME/calls"\nexec "$@"\n' > "$HOME/bin/sudo"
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
  *) echo placeholder > "$out" ;;
esac
STUB
  # sha256sum and sha512sum: a download prints its pinned sum (PIN_SHA256 for Blender's tarball,
  # PIN_HC_SHA256 for hc's archive, PIN_SHA512 for a .deb), unless BAD_SUM names its extension;
  # anything else gets a sum that matches nothing.
  for bits in 256 512; do
    extra=""; [ "$bits" = 512 ] || extra=' $PIN_HC_SHA256 $PIN_OBSIDIAN_SHA256 $PIN_INFINITARY_SHA256 $PIN_OPENCLAW_SHA256 $PIN_EMOJI_SHA256 $PIN_FIXTURE_SHA256'
    cat > "$HOME/bin/sha${bits}sum" <<STUB
#!/bin/sh
case "\$1" in *.tar.xz) s="\$PIN_SHA256" ;; *.tar.gz) s="\$PIN_HC_SHA256" ;; *obsidian*.deb) s="\$PIN_OBSIDIAN_SHA256" ;; *infinitary*.deb) s="\$PIN_INFINITARY_SHA256" ;; *open-claw*.deb) s="\$PIN_OPENCLAW_SHA256" ;; *pinned.deb) s="\$PIN_FIXTURE_SHA256" ;; *.ttf) s="\$PIN_EMOJI_SHA256" ;; *.deb) s="\$PIN_SHA512" ;; *) s=none ;; esac
case " \$PIN_SHA${bits}$extra " in *" \$s "*) ;; *) s=wrong-algorithm ;; esac
[ "\${BAD_SUM:-}" != "\${1##*.}" ] || s=0000
printf '%s  %s\n' "\$s" "\$1"
STUB
  done
  # The vendors' published sums: blender.org's sha256 file for 5.3.1 and Comfy's latest-linux.yml for 1.4.0.
  export PIN_SHA256=32949925325bb85ee4273ea4c05841aa7abad81c5549c1543409f6824bc182fe
  # Herdr's published sha256 for hc 0.1.22 on linux-x86_64 (releases.herdr.dev/core/0.1.22/manifest.json).
  export PIN_HC_SHA256=3054ec3992ce80c5715d721caa9dcefa6056721d15dc113f4750afce763ba5df
  # GitHub's published sha256 for Obsidian's 1.15.1 amd64 package.
  export PIN_OBSIDIAN_SHA256=f77b6dfc8c040214f2febad2b1b9b051b6a838a47b0f4fb90a31cfcb79b8fcec
  # getinfinitary.com/downloads' published sha256 for Infinitary's 0.8.23 amd64 package.
  export PIN_INFINITARY_SHA256=797a8185ad4d7dd76d7cf0af7978051c87d051ee0833ad4697fa907e4cdf04dd
  # The sha256 in OpenClaw v2026.12.21's SHA256SUMS.linux-app.txt for its amd64 package.
  export PIN_OPENCLAW_SHA256=b2c0b1082d9f398982058b8bbea075032e92ac9bafd4fdc9ba4dbc113182e25e
  # NotoColorEmoji.ttf at googlefonts/noto-emoji's v2.051 tag, which publishes no sha256: taken from that file.
  export PIN_EMOJI_SHA256=72a635cb3d2f3524c51620cdde406b217204e8a6a06c6a096ff8ed4b5fd6e27b
  # The sha256 of the fixture extension package's .deb, which no vendor publishes: a made-up pin the stub prints.
  export PIN_FIXTURE_SHA256=1d58907e64cc82808cc22f3525edeec6a73fc1521d6b951b24b33b01f687dac4
  export PIN_SHA512=fb5bbdcaa7cf053b6bb281e32bf29348d60fc5e6cc39320055787a1b576a186804bc66cfb23e39e1c4f8d84e6efcf04bf4abdb451a7cd4bd9f1ddb66799e77f4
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
  # A fixture with a repeated id on several platforms and ids out of alphabetical order.
  printf '%s\n' '# id|platform|method|package|vendor|label|source|note' \
    'zed|darwin|cask|zed|app:Zed.app|-|https://example.invalid/zed|Editor' \
    'zed|linux|manual|-|-|-|https://example.invalid/zed|Manual' \
    'alpha|all|formula|alpha|bin:alpha|-|https://example.invalid/alpha|Tool' \
    'mid|all|formula|mid|bin:mid|-|https://example.invalid/mid|Tool' \
    'zed|linux-x86_64|manual|-|-|-|https://example.invalid/zed|Manual x86' \
    > "$HOME/order.tsv"
  DOTFILES_APPS_TABLE="$HOME/order.tsv" run "$MANAGER" ids
  [ "$status" -eq 0 ]
  [ "$output" = $'zed\nalpha\nmid' ]
  run "$MANAGER" ids
  [ "$status" -eq 0 ]
  [[ "$output" == *herdr-desktop* ]] || false
  [[ "$output" == *openclaw* ]] || false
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
  [[ "$output" == *'not installed (official tarball https://mirror.blender.org/release/'* ]] || false
  [[ "$output" == *'not installed (apt)'* ]] || false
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

BLENDER_URL=https://mirror.blender.org/release/Blender5.3/blender-5.3.1-linux-x64.tar.xz
COMFY_URL=https://download.todesktop.com/241130tqe9q3y/comfyui-desktop-2-1.4.0-build-2612235e8f4sqz4-amd64.deb

@test "in the box: Blender unpacks the pinned official tarball, then exports its launcher" {
  in_box
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL -o .*/blender-5\.3\.1-linux-x64\.tar\.xz $BLENDER_URL\$" "$HOME/calls"
  O="$HOME/.local/opt/blender" A="$HOME/.local/share/applications"
  [ -x "$O/blender-5.3.1-linux-x64/blender" ]
  [ "$(readlink "$O/current")" = blender-5.3.1-linux-x64 ]
  # The launcher calls the stable current link, so a pin bump needs no new export.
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
  [[ "$output" == *'installed (official tarball)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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
  for t in awk sed grep tr uname dirname readlink cat id mktemp mkdir rm mv ln cp chmod tar xz; do
    ln -s "$(command -v "$t")" "$HOME/sys/$t"
  done
  run env PATH="$HOME/bin:$HOME/sys" "$BASH" "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (official tarball)'* ]] || false
  [ -x "$HOME/.local/opt/blender/current/blender" ]
  [ -f "$HOME/.local/share/applications/blender.desktop" ]
  ! grep -q 'apt-get' "$HOME/calls" || false
}

@test "in the box: Comfy Desktop installs from Comfy's pinned package, then exports" {
  in_box
  run "$MANAGER" install comfyui
  [ "$status" -eq 0 ]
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
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
  [ "$(grep -c '^distrobox-export' "$HOME/calls")" -eq 1 ]
}

OBSIDIAN_URL=https://github.com/obsidianmd/obsidian-releases/releases/download/v1.15.1/obsidian_1.15.1_amd64.deb

@test "in the box: Obsidian installs from its pinned package, exports with its obsidian:// handler, and touches no vault" {
  in_box
  run "$MANAGER" install obsidian
  [ "$status" -eq 0 ]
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
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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

INFINITARY_URL=https://downloads.getinfinitary.com/releases/v0.8.23/infinitary-0.8.23-linux-amd64.deb

@test "in the box: Infinitary installs from its pinned package and exports with no link handler" {
  in_box
  run "$MANAGER" install infinitary
  [ "$status" -eq 0 ]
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
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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
  [[ "$output" == *'blender-5.3.1-linux-x64.tar.xz failed its sha256 check'* ]] || false
  [ ! -e "$HOME/.local/opt/blender/blender-5.3.1-linux-x64" ]
  [ ! -e "$HOME/.local/opt/blender/current" ]
  ! grep -q '^distrobox-export --app /' "$HOME/calls" || false
  grep -qx 'sudo apt-get install -y claude-desktop libsecret-1-0' "$HOME/calls"
}

OPENCLAW_URL=https://github.com/openclaw/openclaw/releases/download/v2026.12.21/OpenClaw-2026.12.21-amd64.deb
openclaw_cli() { mkdir -p "$HOME/.openclaw/bin"; printf '#!/bin/sh\n' > "$HOME/.openclaw/bin/openclaw"; chmod +x "$HOME/.openclaw/bin/openclaw"; }
systemctl_stub() { printf '#!/bin/sh\nprintf "systemctl %%s\\n" "$*" >> "$HOME/calls"\n' > "$HOME/bin/systemctl"; chmod +x "$HOME/bin/systemctl"; }

# Intent: OpenClaw shows emoji on Bazzite with nothing installed in the box.
EMOJI_URL=https://raw.githubusercontent.com/googlefonts/noto-emoji/v2.051/fonts/NotoColorEmoji.ttf

@test "OpenClaw's emoji font goes in the home folder, for new and existing installations, never through apt" {
  in_box
  F="$HOME/.local/share/fonts/NotoColorEmoji.ttf"
  run "$MANAGER" preview openclaw
  [ ! -e "$F" ]
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [ -f "$F" ]
  grep -q "^curl -fsSL -o .*/NotoColorEmoji\.ttf $EMOJI_URL\$" "$HOME/calls"
  ! grep -q fonts-noto "$HOME/calls" || false
  [ "$(ls -A "${F%/*}")" = NotoColorEmoji.ttf ]
  # An existing installation gets a missing font; one already there is not downloaded again.
  rm "$F"; : > "$HOME/calls"
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [ -f "$F" ]
  ! grep -q -e '^apt-get' -e '^sudo' "$HOME/calls" || false
  : > "$HOME/calls"
  run "$MANAGER" apply openclaw
  ! grep -q '^curl ' "$HOME/calls" || false
}

@test "on the Bazzite host: the emoji font still goes in the shared home folder, and only for OpenClaw" {
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  run "$MANAGER" apply obsidian
  [ ! -e "$HOME/.local/share/fonts" ]
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [ -f "$HOME/.local/share/fonts/NotoColorEmoji.ttf" ]
}

@test "a wrong emoji font sum installs no font" {
  in_box
  export BAD_SUM=ttf
  run "$MANAGER" install openclaw
  [ "$status" -eq 1 ]
  [[ "$output" == *'NotoColorEmoji.ttf failed its sha256 check'* ]] || false
  [ -z "$(ls -A "$HOME/.local/share/fonts")" ]
}

# Intent: a sudo that can't run at all never counts as able to run root steps.
on_terminal() { python3 -c 'import pty,subprocess,sys; m,s=pty.openpty(); sys.exit(subprocess.call(sys.argv[1:], stdin=s))' "$@"; }

@test "at a terminal, a sudo that can't run skips the root step; one that only asks for a password runs it" {
  in_box
  export SUDO_ASKS=1 DOTFILES_ROOT_STEPS="$HOME/root-steps"
  cp "$HOME/bin/sudo" "$HOME/sudo-ok"
  # What a sudo that isn't setuid root does, whatever it is asked.
  printf '#!/bin/sh\necho "sudo: /usr/bin/sudo must be owned by uid 0 and have the setuid bit set" >&2\nexit 1\n' > "$HOME/bin/sudo"
  run on_terminal "$MANAGER" install openclaw
  [ "$status" -eq 3 ]
  grep -qx 'in the box: dotfiles apps install openclaw' "$HOME/root-steps"
  ! grep -q '^apt-get ' "$HOME/calls" || false
  cp "$HOME/sudo-ok" "$HOME/bin/sudo"
  run on_terminal "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  grep -q '^apt-get install -y .*/open-claw_amd64\.deb$' "$HOME/calls"
}

@test "in the box: OpenClaw installs from its pinned package and exports; openclaw:// opens the export, and the app's own handler becomes its alias" {
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"; : > "$DOTFILES_APPS_NVIDIA"
  systemctl_stub
  A="$HOME/.local/share/applications" E="$HOME/.local/share/applications/ubuntu-dev-OpenClaw.desktop"
  H="$HOME/.local/share/applications/openclaw-desktop-handler.desktop"
  # The handler the app writes from the box runs a program only the box has; it becomes the alias.
  printf '[Desktop Entry]\nType=Application\nName=OpenClaw\nExec="/usr/bin/openclaw-desktop" %%u\nMimeType=x-scheme-handler/openclaw;\nNoDisplay=true\n' > "$H"
  run "$MANAGER" preview openclaw
  [[ "$output" == *'not installed (apt in the box, exported to the host menu)'* ]] || false
  run "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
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
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 2 ] # the package and the emoji font, once each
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
Path=$HOME
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
  cmp "$HOME/want" "$F"
  # Path: the home folder, as asked for this launcher, so a start from a folder later renamed can't break the gateway's helpers.
  # Its TMPDIR (and OPENCLAW_INTERNAL_WORKER_TMPDIR under it): an owner-only folder OpenClaw trusts, unlike the box's /tmp.
  [ "$(stat -c %a "$HOME/.openclaw/tmp" 2>/dev/null || stat -f %Lp "$HOME/.openclaw/tmp")" = 700 ]
  ! grep -q systemctl "$HOME/calls" || false
  # Already right: quiet and left as it is; changed: put back.
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [ -z "$(printf '%s\n' "$output" | grep -v '^openclaw: deprecated' || true)" ]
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

# Two rows that install one package, as core's openclaw and an extension's <extension>/openclaw install open-claw.
shared_openclaw() {
  in_box
  export DOTFILES_APPS_INSTALL_TARGET=distrobox
  mkdir -p "$HOME/.local/state/dotfiles" "$HOME/.config/autostart" "$HOME/.config/systemd/user"
  printf '%s\n' '# dotfiles-ext: generated' \
    'fix/openclaw|linux-x86_64|apt|open-claw|desktop:OpenClaw:OpenClaw:openclaw|-|https://example.invalid/openclaw|An extension row for the same package' \
    > "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
  G="$HOME/.config/autostart/openclaw-gateway-ubuntu-dev.desktop" U="$HOME/.config/systemd/user/openclaw-gateway.service"
  echo open-claw >> "$HOME/debs"
  : > "$G"
  printf '[Service]\nExecStart=/x gateway\n' > "$U"
}

@test "shared-package drift: the extension's row selected, core's not, never calls the app unselected, and core's OpenClaw rows stay with core's id" {
  shared_openclaw
  run "$MANAGER" drift fix/openclaw
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # The entry that starts the selected app is missing: the extension's own drift names it, never core's.
  rm "$G" "$U"
  printf '[Desktop Entry]\nExec=x\n' > "$HOME/.local/share/applications/ubuntu-dev-OpenClaw.desktop"
  openclaw_cli
  run "$MANAGER" drift fix/openclaw
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "shared-package drift: core's row selected, the extension's not, reports the app once and never calls it unselected" {
  shared_openclaw
  run "$MANAGER" drift openclaw
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<<"$output")" -eq 1 ]
  [[ "$output" == $'app-service\topenclaw openclaw-gateway.service\t'* ]] || false
  ! grep -q -e app-unselected -e app-autostart -e fix/openclaw <<<"$output" || false
}

@test "shared-package drift: both rows selected print one row naming the pair and the command to disable one" {
  shared_openclaw
  run "$MANAGER" drift openclaw fix/openclaw
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<<"$output")" -eq 2 ]
  [ "${lines[0]}" = $'app-shared\topenclaw fix/openclaw\tthese rows install open-claw: dotfiles apps disable fix/openclaw (or openclaw)' ]
  [[ "${lines[1]}" == $'app-service\topenclaw openclaw-gateway.service\t'* ]] || false
}

@test "shared-package drift: neither row selected still reports the installed package and the stale entry, once each" {
  shared_openclaw
  run "$MANAGER" drift
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-unselected' <<<"$output")" -eq 1 ]
  [ "$(grep -c '^app-service' <<<"$output")" -eq 1 ]
  grep -qxF "$(printf 'app-autostart\topenclaw %s\topenclaw is not selected but this entry still starts it at login: rm %s (or dotfiles apps enable openclaw)' "$G" "$G")" <<<"$output"
  [ "$(grep -c app-autostart <<<"$output")" -eq 1 ]
}

@test "shared-package drift: Homebrew rows that share a package print the unselected copy once, or none beside a selected row" {
  mkdir -p "$HOME/.local/state/dotfiles"
  printf '%s\n' '# dotfiles-ext: generated' \
    'alpha/tool|all|formula|alpha-tool|bin:alpha-tool|-|https://example.invalid/alpha|An example tool' \
    'beta/tool|all|formula|alpha-tool|bin:alpha-tool|-|https://example.invalid/beta|The same formula' \
    > "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
  echo "formula alpha-tool" >> "$HOME/installed"
  mkdir -p "$HOME/.local/bin"; : > "$HOME/.local/bin/alpha-tool"; chmod +x "$HOME/.local/bin/alpha-tool"
  run "$MANAGER" drift
  [ "$output" = "$(printf 'app-unselected\talpha/tool\tdotfiles apps enable alpha/tool (or /codify)\napp-unselected-vendor\talpha/tool %s/.local/bin/alpha-tool\tdotfiles apps enable alpha/tool, then dotfiles apps vendor remove alpha/tool' "$HOME")" ]
  run "$MANAGER" drift beta/tool
  [ "$output" = "$(printf 'app-vendor\tbeta/tool %s/.local/bin/alpha-tool\tdotfiles apps vendor remove beta/tool' "$HOME")" ]
}

# An extension's apt row in the pinned .deb form (docs/workstation-apps.md, "Pinned .deb rows"): the upstream version,
# sha256 and URL after the desktop fields. Its sum is the one the stub sha256sum prints for the staged pinned.deb.
DEB_URL='https://example.invalid/fixture/fixture-tool-2.4.0-amd64.deb?token=a1&v=2.4.0;x=$(id)'
deb_row() { # <package> <desktop fields> [sha256, default the one the stub prints] [version]
  mkdir -p "$HOME/.local/state/dotfiles"
  printf '%s\n' '# dotfiles-ext: generated' \
    "fix/tool|linux-x86_64|apt|$1|$2;deb:${4:-2.4.0}:${3:-$PIN_FIXTURE_SHA256}:$DEB_URL|-|https://example.invalid/tool|An extension row for a vendor that publishes only a .deb" \
    > "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
}

@test "pinned .deb form: a package with no core recipe fetches its row's URL, checks its sha256 and installs the file with apt-get" {
  deb_row fixture-tool desktop:::
  run "$MANAGER" install fix/tool
  [ "$status" -eq 0 ]
  grep -q "^curl -fsSL -o .*/pinned\\.deb $DEB_URL\$" "$HOME/calls"
  grep -q '^sudo apt-get install -y .*/pinned\.deb$' "$HOME/calls"
  ! grep -q 'apt-get install -y fixture-tool' "$HOME/calls" || false
  ! grep -q '^distrobox-export' "$HOME/calls" || false
}

@test "pinned .deb form: a sha256 mismatch installs nothing" {
  deb_row fixture-tool desktop::: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  run "$MANAGER" install fix/tool
  [ "$status" -eq 1 ]
  [[ "$output" == *'pinned.deb failed its sha256 check (expected aaaaaaaa'* ]] || false
  ! grep -q 'apt-get install' "$HOME/calls" || false
}

@test "pinned .deb form: a malformed pin stops before any download, and never falls back to another install route" {
  for bad in "2.4.0:nothex:$DEB_URL" "2.4.0:$PIN_FIXTURE_SHA256:http://example.invalid/x.deb" "2.4.0:$PIN_FIXTURE_SHA256:--output=/tmp/x" "2.4.0:$PIN_FIXTURE_SHA256:" "::"; do
    : > "$HOME/calls"
    mkdir -p "$HOME/.local/state/dotfiles"
    printf '%s\n' '# dotfiles-ext: generated' \
      "fix/tool|linux-x86_64|apt|open-claw|desktop:::;deb:$bad|-|https://example.invalid/tool|Malformed pin" \
      > "$HOME/.local/state/dotfiles/workstation-apps.ext.tsv"
    run "$MANAGER" install fix/tool
    [ "$status" -eq 1 ]
    [[ "$output" == *'pin is not valid'* ]] || false
    ! grep -q -e '^curl' -e 'apt-get install' "$HOME/calls" || false
  done
}

@test "pinned .deb form: drift reports a copy below its pin with a verified local-file update, and none at the pin or with an epoch and Debian revision" {
  deb_row fixture-tool desktop:::
  echo fixture-tool >> "$HOME/debs"
  printf 'fixture-tool 2.3.0-1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  [[ "$output" == $'app-outdated\tfix/tool 2.3.0\tolder than the pinned 2.4.0: '* ]] || false
  ! [[ "$output" == *only-upgrade* ]] || false
  printf 'fixture-tool 1:2.4.0-1ubuntu1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The update command drift prints, run as printed from a folder holding a file of the same name, with a sha256sum
# that really checks (the stub in PATH only prints a pinned sum).
printed_update() { # <sha256 the row pins>
  deb_row fixture-tool desktop::: "$1"
  echo fixture-tool >> "$HOME/debs"
  printf 'fixture-tool 2.3.0-1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  cmdline="${output#*pinned 2.4.0: }"
  mkdir -p "$HOME/realbin" "$HOME/work"
  printf '#!/bin/sh\nexec shasum -a 256 "$@"\n' > "$HOME/realbin/sha256sum"; chmod +x "$HOME/realbin/sha256sum"
  echo mine > "$HOME/work/pinned.deb"
  : > "$HOME/calls"
  export PATH="$HOME/realbin:$PATH"
  cd "$HOME/work"
  run bash -c "$cmdline"
  staged="$(sed -n 's/^curl -fsSLo \([^ ]*\) .*/\1/p' "$HOME/calls")"
  [ -n "$staged" ]
  [ "$(cat "$HOME/work/pinned.deb")" = mine ]
  [ "$(sed -n 's/^curl -fsSLo [^ ]* //p' "$HOME/calls")" = "$DEB_URL" ]
  [ ! -e "$(dirname "$staged")" ]
}

@test "pinned .deb form: the printed update installs the verified staged file with apt-get, from a private folder it removes, and keeps the URL one word" {
  printed_update "$(printf 'placeholder\n' | shasum -a 256 | cut -d' ' -f1)"
  [ "$status" -eq 0 ]
  grep -qx "sudo apt-get install -y $staged" "$HOME/calls"
  [ "$staged" != "$HOME/work/pinned.deb" ]
}

@test "pinned .deb form: the printed update fails, calls no apt-get and still removes its folder when the download's sha256 is wrong" {
  printed_update aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -ne 0 ]
  ! grep -q 'apt-get' "$HOME/calls" || false
}

@test "pinned .deb form: an upstream version with a hyphen is accepted and compared as upstream" {
  deb_row fixture-tool desktop::: "$PIN_FIXTURE_SHA256" 2.4.0-rc
  echo fixture-tool >> "$HOME/debs"
  printf 'fixture-tool 2.4.0-rc-1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf 'fixture-tool 2.3.9-1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift fix/tool
  [[ "$output" == $'app-outdated\tfix/tool 2.3.9\tolder than the pinned 2.4.0-rc: '* ]] || false
}

@test "pinned .deb form: drift names a malformed pin once for an uninstalled selected row, with no install to run, and goes on to other apps" {
  deb_row fixture-tool desktop::: nothex
  run "$MANAGER" drift fix/tool codex
  [ "$status" -eq 0 ]
  [ "$(grep -c . <<<"$output")" -eq 2 ]
  grep -q $'^app-version\tfix/tool pin\t' <<<"$output"
  grep -qx $'app-missing\tcodex\tdotfiles apps install codex' <<<"$output"
  ! grep -q 'app-missing.fix/tool' <<<"$output" || false
}

@test "pinned .deb form: a malformed pin on an already installed package still fails preview, install and apply, and drift names it" {
  deb_row fixture-tool desktop::: nothex
  echo fixture-tool >> "$HOME/debs"
  printf 'fixture-tool 2.4.0-1\n' > "$HOME/deb-versions"
  for c in preview install apply; do
    run "$MANAGER" "$c" fix/tool
    [ "$status" -eq 1 ]
    [[ "$output" == *'pin is not valid'* ]] || false
  done
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  [[ "$output" == $'app-version\tfix/tool pin\t'* ]] || false
}

@test "pinned .deb form: preview of an outdated installed copy names the same local-file update, in the box too" {
  in_box
  deb_row fixture-tool desktop:::
  echo fixture-tool >> "$HOME/debs"
  printf 'fixture-tool 2.3.0-1\n' > "$HOME/deb-versions"
  run "$MANAGER" preview fix/tool
  [ "$status" -eq 0 ]
  [[ "$output" == *"older than the pinned 2.4.0: in the box: (d=\"\$(mktemp -d)\" || exit 1; trap "* ]] || false
  ! [[ "$output" == *only-upgrade* ]] || false
}

# Core's OpenClaw-only steps, in the box with NVIDIA, its CLI present and a user service the app left behind.
openclaw_box() { # <desktop fields>
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"; : > "$DOTFILES_APPS_NVIDIA"
  systemctl_stub
  openclaw_cli
  deb_row open-claw "$1"
  mkdir -p "$HOME/.config/systemd/user"
  printf '[Service]\nExecStart=/x gateway\n' > "$HOME/.config/systemd/user/openclaw-gateway.service"
  E="$HOME/.local/share/applications/ubuntu-dev-OpenClaw.desktop"
  H="$HOME/.local/share/applications/openclaw-desktop-handler.desktop"
  G="$HOME/.config/autostart/openclaw-gateway-ubuntu-dev.desktop"
}

@test "core's OpenClaw steps: an extension row with empty desktop fields leaves the pack's launcher and alias as they are, and core writes no font, entry or drift row" {
  openclaw_box desktop:::
  printf '[Desktop Entry]\nName=Pack launcher\nExec=/pack/openclaw %%u\n' > "$E"
  printf '[Desktop Entry]\nName=Pack alias\nExec=/pack/openclaw %%u\nNoDisplay=true\n' > "$H"
  cp "$E" "$HOME/E.want"; cp "$H" "$HOME/H.want"
  run "$MANAGER" apply fix/tool
  [ "$status" -eq 0 ]
  grep -q 'apt-get install -y .*/pinned\.deb$' "$HOME/calls"
  cmp "$E" "$HOME/E.want"
  cmp "$H" "$HOME/H.want"
  ! grep -q '^distrobox-export' "$HOME/calls" || false
  [ ! -e "$HOME/.local/share/fonts/NotoColorEmoji.ttf" ]
  [ ! -e "$G" ]
  run "$MANAGER" drift fix/tool
  [ "$status" -eq 0 ]
  ! grep -q -e '^app-service' -e '^app-autostart' <<<"$output" || false
}

@test "core's OpenClaw steps: an extension row that asks for generic export gets it, with no OpenClaw environment, handler alias, font or entry" {
  openclaw_box desktop:OpenClaw:OpenClaw:openclaw
  printf '[Desktop Entry]\nName=OpenClaw\nExec="/usr/bin/openclaw-desktop" %%u\nNoDisplay=true\n' > "$H"
  cp "$H" "$HOME/H.want"
  run "$MANAGER" apply fix/tool
  [ "$status" -eq 0 ]
  grep -qx 'distrobox-export --app OpenClaw' "$HOME/calls"
  [ -f "$E" ]
  ! grep -q WEBKIT_DISABLE_DMABUF_RENDERER "$E" || false
  cmp "$H" "$HOME/H.want"
  [ -f "$HOME/.local/share/applications/OpenClaw.desktop" ]
  [ ! -e "$HOME/.local/share/fonts/NotoColorEmoji.ttf" ]
  [ ! -e "$G" ]
}

@test "core's OpenClaw steps: with core's row selected they run as before, beside an unselected extension row" {
  openclaw_box desktop:OpenClaw:OpenClaw:openclaw
  run "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  grep -q WEBKIT_DISABLE_DMABUF_RENDERER "$E"
  [ -f "$HOME/.local/share/fonts/NotoColorEmoji.ttf" ]
  [ -f "$G" ]
  run "$MANAGER" drift openclaw
  [ "$status" -eq 0 ]
  [[ "$output" == $'app-service\topenclaw openclaw-gateway.service\t'* ]] || false
}

@test "apply with openclaw selected prints one deprecation line naming the extension path; install and other apps print none" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  in_box
  export DOTFILES_APPS_NVIDIA="$HOME/nvidia-version"; : > "$DOTFILES_APPS_NVIDIA"
  systemctl_stub
  line='openclaw: deprecated; core v2.0.0 drops the app row, the dotfiles openclaw command and lib/openclaw*.sh. Carry them in an extension instead (docs/workstation-apps.md#openclaw-is-deprecated)'
  run --separate-stderr "$MANAGER" apply openclaw
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$stderr" | grep -c '^openclaw: deprecated')" -eq 1 ]
  [[ "$stderr" == *"$line"* ]] || false
  run --separate-stderr "$MANAGER" install openclaw
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"openclaw: deprecated"* ]] || false
  run --separate-stderr "$MANAGER" apply
  [[ "$stderr" != *"openclaw: deprecated"* ]] || false
}

@test "openclaw routes: the pinned package on Linux x86_64 only; no macOS row, and the pin is the official sum; no AppImage route" {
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
  mkdir -p "$HOME/.local/opt/blender/blender-5.3.1-linux-x64"
  printf '#!/bin/sh\n' > "$HOME/.local/opt/blender/blender-5.3.1-linux-x64/blender"
  chmod +x "$HOME/.local/opt/blender/blender-5.3.1-linux-x64/blender"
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

@test "a pinned apt app older than its pin is app-outdated, with the upgrade; apply never upgrades it" {
  in_box
  echo comfyui-desktop-2 >> "$HOME/debs"
  echo 'comfyui-desktop-2 1.1.9-2611063zxyb71c9' > "$HOME/deb-versions"
  UP='in the box: sudo apt-get update && sudo apt-get install --only-upgrade comfyui-desktop-2'
  run "$MANAGER" drift comfyui
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"comfyui 1.1.9"$'\t'"older than the pinned 1.4.0: $UP" ]
  run "$MANAGER" preview comfyui
  [ "$status" -eq 0 ]
  [[ "$output" == *"installed (apt 1.1.9, older than the pinned 1.4.0: $UP)"* ]] || false
  : > "$HOME/calls"
  run "$MANAGER" apply comfyui
  [ "$status" -eq 0 ]
  ! grep -q -e '^apt-get' -e '^curl' "$HOME/calls" || false
  # Not selected: app-unselected only.
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\tcomfyui\t'* ]] || false
  [[ "$output" != *app-outdated* ]] || false
  # At the pin, or newer from Comfy's apt source, with or without an epoch: nothing.
  for v in 1.4.0-2612235e8f4sqz4 1.4.1-2612240abc 1:1.5.0-x; do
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

@test "on an apt-based host the upgrade is native; apt apps from a vendor's repository pin nothing" {
  echo comfyui-desktop-2 >> "$HOME/debs"
  echo claude-desktop >> "$HOME/debs"
  printf 'comfyui-desktop-2 1.1.9-x\nclaude-desktop 0.0.1-1\n' > "$HOME/deb-versions"
  run "$MANAGER" drift comfyui claude-desktop
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"comfyui 1.1.9"$'\t'"older than the pinned 1.4.0: sudo apt-get update && sudo apt-get install --only-upgrade comfyui-desktop-2" ]
}

@test "a tarball app the current link runs older than its pin is app-outdated; a newer one is left alone" {
  in_box
  O="$HOME/.local/opt/blender"
  mkdir -p "$O/blender-5.2.0-linux-x64"
  printf '#!/bin/sh\n' > "$O/blender-5.2.0-linux-x64/blender"; chmod +x "$O/blender-5.2.0-linux-x64/blender"
  ln -s blender-5.2.0-linux-x64 "$O/current"
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"blender 5.2.0"$'\t'"older than the pinned 5.3.1: dotfiles apps install blender" ]
  run "$MANAGER" drift
  [ "$output" = "app-unselected"$'\t'"blender"$'\t'"dotfiles apps enable blender (or /codify)" ]
  run "$MANAGER" preview blender
  [[ "$output" == *'installed (official tarball 5.2.0, older than the pinned 5.3.1: dotfiles apps install blender)'* ]] || false
  ! grep -q '^curl' "$HOME/calls" 2>/dev/null || false
  # The action it names brings it to the pin.
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [ "$(readlink "$O/current")" = blender-5.3.1-linux-x64 ]
  run "$MANAGER" drift blender
  [ -z "$output" ]
  # A newer copy is not outdated, and install leaves it in place.
  mkdir -p "$O/blender-5.4.1-linux-x64"
  printf '#!/bin/sh\n' > "$O/blender-5.4.1-linux-x64/blender"; chmod +x "$O/blender-5.4.1-linux-x64/blender"
  rm -rf "$O/blender-5.3.1-linux-x64"
  ln -sfn blender-5.4.1-linux-x64 "$O/current"
  run "$MANAGER" drift blender
  [ -z "$output" ]
  : > "$HOME/calls"
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (official tarball 5.4.1, newer than the pinned 5.3.1, so it is left as it is)'* ]] || false
  [ "$(readlink "$O/current")" = blender-5.4.1-linux-x64 ]
  ! grep -q '^curl' "$HOME/calls" || false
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

@test "herdr-core installs the pinned hc release into ~/.local/bin with an hc link, once" {
  B="$HOME/.local/bin"
  run "$MANAGER" preview herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'not installed (pinned release 0.1.22, https://releases.herdr.dev/core/0.1.22/herdr-core-linux-x86_64.tar.gz, sha256 checked)'* ]] || false
  ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (herdr-core 0.1.22, the pinned release)'* ]] || false
  grep -q '^curl -fsSL -o .*/herdr-core-linux-x86_64\.tar\.gz https://releases\.herdr\.dev/core/0\.1\.22/herdr-core-linux-x86_64\.tar\.gz$' "$HOME/calls"
  [ "$("$B/herdr-core" --version)" = "hc 0.1.22" ]
  [ "$(readlink "$B/hc")" = herdr-core ]
  [ ! -e "$B/LICENSE" ]
  ! ls -A "$B" | grep -q '^\.' || false
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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
  [[ "$output" == *'installed (herdr-core 0.1.22, the pinned release)'* ]] || false
  [ "$(grep -c '^curl ' "$HOME/calls")" -eq 1 ]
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

@test "an hc already installed is left alone, whatever its version; drift reports a version off the pin" {
  B="$HOME/.local/bin"
  mkdir -p "$B"
  printf '#!/bin/sh\necho "hc 0.1.23"\n' > "$B/herdr-core"; chmod +x "$B/herdr-core"
  cp "$B/herdr-core" "$HOME/kept"
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *'installed (herdr-core 0.1.23; the catalog pins 0.1.22, so it is left as it is)'* ]] || false
  ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
  cmp "$HOME/kept" "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$status" -eq 0 ]
  [[ "$output" == *$'app-version\therdr-core 0.1.23\tthe catalog pins 0.1.22: move the pin in lib/workstation-apps.tsv'* ]] || false
  [[ "$output" != *app-missing* ]] || false
  run "$MANAGER" drift
  [[ "$output" == *$'app-unselected\therdr-core\tdotfiles apps enable herdr-core (or /codify)'* ]] || false
  [[ "$output" != *app-version* ]] || false
  printf '#!/bin/sh\necho "hc 0.1.22"\n' > "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [ -z "$output" ]
  rm "$B/herdr-core"
  run "$MANAGER" drift herdr-core
  [[ "$output" == *$'app-missing\therdr-core\tdotfiles apps install herdr-core'* ]] || false
}

@test "an hc older than the pin is app-outdated, with how to bring it to the pin" {
  B="$HOME/.local/bin"
  mkdir -p "$B"
  printf '#!/bin/sh\necho "hc 0.1.21"\n' > "$B/herdr-core"; chmod +x "$B/herdr-core"
  A="older than the pinned 0.1.22: bring it to 0.1.22 with the vendor's own updater, or rm ~/.local/bin/herdr-core, then dotfiles apps install herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$status" -eq 0 ]
  [ "$output" = "app-outdated"$'\t'"herdr-core 0.1.21"$'\t'"$A" ]
  run "$MANAGER" preview herdr-core
  [[ "$output" == *"installed (herdr-core 0.1.21, $A)"* ]] || false
  run "$MANAGER" install herdr-core
  [ "$status" -eq 0 ]
  ! grep -q '^curl ' "$HOME/calls" 2>/dev/null || false
  # A copy elsewhere on PATH is not ours to remove.
  mv "$B/herdr-core" "$HOME/bin/herdr-core"
  run "$MANAGER" drift herdr-core
  [ "$output" = "app-outdated"$'\t'"herdr-core 0.1.21"$'\t'"older than the pinned 0.1.22: bring it to 0.1.22 with the vendor's own updater" ]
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

@test "herdr-core routes: the pinned release on Linux x86_64 only" {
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
  [[ "$output" == *"herdr-core       off  pinned release herdr-core (~/.local/bin; on Bazzite the host and the box share it)"* ]] || false
}

@test "the shipped herdr-core pin matches its URL" {
  awk -F '|' '$1 == "herdr-core" && $3 == "release"' "$REPO/lib/workstation-apps.tsv" > "$HOME/rows"
  [ "$(wc -l < "$HOME/rows")" -eq 1 ]
  while IFS='|' read -r _ _ _ _ vendor _ source _; do
    IFS=: read -r kind pin sum url <<<"$vendor"
    [ "$kind" = release ] && [ "$pin" = 0.1.22 ]
    [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || false
    [ "$url" = "https://releases.herdr.dev/core/$pin/herdr-core-linux-x86_64.tar.gz" ]
    [ "$source" = "https://releases.herdr.dev/core/$pin/manifest.json" ]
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
  render() { PATH="$ORIG_PATH" chezmoi --source "$REPO" --config "$HOME/render.toml" execute-template --override-data "{\"chezmoi\":{\"os\":\"${RENDER_OS:-linux}\"}}" < "$REPO/home/.chezmoiscripts/run_before_01-workstation-apps.sh.tmpl"; }
  # Elsewhere than Linux, nothing selected renders nothing. On Linux it still renders, so apply can remove a daily
  # agent CLI upgrade job left by an earlier selection.
  for sel in '[data]' '[data]\nworkstationApps = []' '[data]\nworkstationApps = "codex"'; do
    printf "$sel\n" > "$HOME/render.toml"
    RENDER_OS=darwin run render
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    run render
    [ "$status" -eq 0 ]
    [[ "$output" == *'/lib/workstation-apps.sh" apply'* ]] || false
    [[ "$output" != *'apply codex'* ]] || false
  done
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

# Docker's engine on the Bazzite host, as asked for: dotfiles declares the packages, the service and the group, and
# you run one command, then reboot. The Sunshine stand-ins, with an rpm that takes several names, the system
# service's state in $HOME/svc-enabled, and $HOME/group-docker as the host's docker group.
docker_host() {
  sunshine_host
  cat > "$HOME/bin/rpm" <<'STUB'
#!/bin/sh
printf 'rpm %s\n' "$*" >> "$HOME/calls"
[ "$1 $2" = "-q --qf" ] || exit 2
shift 3
rc=0
for p; do if [ -f "$HOME/rpm-$p" ]; then cat "$HOME/rpm-$p"; else echo "package $p is not installed"; rc=$((rc + 1)); fi; done
exit "$rc"
STUB
  cat > "$HOME/bin/systemctl" <<'STUB'
#!/bin/sh
printf 'systemctl %s\n' "$*" >> "$HOME/calls"
[ "$*" = "is-enabled docker.service" ] || exit 2
if [ -f "$HOME/svc-enabled" ]; then echo enabled; else echo disabled; exit 1; fi
STUB
  printf '#!/bin/sh\n[ "$*" = "group docker" ] && [ -f "$HOME/group-docker" ] || exit 2\ncat "$HOME/group-docker"\n' > "$HOME/bin/getent"
  chmod +x "$HOME/bin/rpm" "$HOME/bin/systemctl" "$HOME/bin/getent"
}
layer_docker() { # the versions Docker's Fedora 45 repository had on 2026-12-24
  echo 29.10.2 | tee "$HOME/rpm-docker-ce" > "$HOME/rpm-docker-ce-cli"
  echo 2.4.3 > "$HOME/rpm-containerd.io"
  echo 0.39.1 > "$HOME/rpm-docker-buildx-plugin"
  echo 5.8.1 > "$HOME/rpm-docker-compose-plugin"
}
DOCKER_COMMAND='    sudo sh -c '\''curl -fsSL -o /etc/yum.repos.d/docker-ce.repo https://download.docker.com/linux/fedora/docker-ce.repo && rpm-ostree install --idempotent docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin && { grep -q ^docker: /etc/group || getent group docker >> /etc/group || groupadd --system docker; } && usermod -aG docker "$SUDO_USER" && ln -sf /usr/lib/systemd/system/docker.service /etc/systemd/system/multi-user.target.wants/docker.service'\'

@test "docker-engine, not layered: apply prints one command for the packages, the group and the service, then a reboot, and runs none" {
  docker_host
  run "$MANAGER" apply docker-engine
  [ "$status" -eq 0 ]
  [ "$(grep -A1 -xF -- "$DOCKER_COMMAND" <<<"$output" | tail -n 1)" = '    systemctl reboot' ]
  [ "$(grep -c sudo <<<"$output")" -eq 1 ]
  run "$MANAGER" drift docker-engine
  grep -q $'^app-missing\tdocker-engine\tdotfiles apps install docker-engine prints ' <<<"$output"
  # One package missing is not layered: the same command adds it.
  layer_docker; rm "$HOME/rpm-docker-compose-plugin"
  run "$MANAGER" install docker-engine
  [ "$status" -eq 3 ]
  grep -qxF -- "$DOCKER_COMMAND" <<<"$output"
  never_layers
}

@test "docker-engine, layered: apply and drift are quiet once its service is on and you are in its group, and print each missing step" {
  docker_host; layer_docker
  # A group from the package alone has no members; another member whose name starts with yours is not you.
  echo "docker:x:970:$(id -un)2" > "$HOME/group-docker"
  run "$MANAGER" apply docker-engine
  [ "$status" -eq 0 ]
  grep -qxF '    sudo systemctl enable --now docker.service' <<<"$output"
  grep -qxF "    sudo sh -c '{ grep -q ^docker: /etc/group || getent group docker >> /etc/group || groupadd --system docker; } && usermod -aG docker \"\$SUDO_USER\"'" <<<"$output"
  [[ "$output" != *rpm-ostree* ]] || false
  run "$MANAGER" drift docker-engine
  grep -q $'^app-service\tdocker-engine docker.service disabled\ton the host: sudo systemctl enable --now docker.service' <<<"$output"
  grep -q $'^app-config\tdocker-engine docker group unset\ton the host: sudo sh -c ' <<<"$output"
  : > "$HOME/svc-enabled"
  echo "docker:x:970:someone,$(id -un)" > "$HOME/group-docker"
  run "$MANAGER" apply docker-engine
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$MANAGER" drift docker-engine
  [[ "$output" != *docker* ]] || false
  run "$MANAGER" preview docker-engine
  [[ "$output" == *'installed (layered docker-ce 29.10.2; docker.service enabled, you are in the docker group)'* ]] || false
  ! grep -q '^systemctl enable' "$HOME/calls" || false
  never_layers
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

# The daily agent CLI upgrade job (docs/workstation-apps.md, "Agent CLI upgrades"): the host's systemd user timer,
# its service into the box, the program it runs there, and the drift line. The stub systemctl keeps the timer's
# state in $HOME/timer-state (enabled or not) and $HOME/timer-active, like the host's user manager would.
# RELOAD_FAIL makes daemon-reload fail, NO_START makes enable --now leave the timer inactive.
JOB=dotfiles-cli-upgrade
job_systemctl() {
  cat > "$HOME/bin/systemctl" <<'STUB'
#!/bin/sh
printf 'systemctl %s\n' "$*" >> "$HOME/calls"
case "$*" in
  *daemon-reload*) [ -z "${RELOAD_FAIL:-}" ] || exit 1 ;;
  *is-enabled*) [ -s "$HOME/timer-state" ] && { cat "$HOME/timer-state"; exit 0; }; echo "Failed to get unit file state" >&2; exit 1 ;;
  *is-active*) [ -s "$HOME/timer-active" ] && { cat "$HOME/timer-active"; exit 0; }; echo inactive; exit 3 ;;
  *"enable --now"*)
    [ -x "$HOME/.local/libexec/dotfiles/cli-upgrade" ] && echo "runner-present" >> "$HOME/calls" || echo "runner-absent" >> "$HOME/calls"
    echo enabled > "$HOME/timer-state"; [ -n "${NO_START:-}" ] || echo active > "$HOME/timer-active" ;;
  *"disable --now"*) [ -z "${DISABLE_FAIL:-}" ] || exit 1; echo disabled > "$HOME/timer-state"; : > "$HOME/timer-active" ;;
esac
STUB
  chmod +x "$HOME/bin/systemctl"
}

@test "in the box: apply installs the runner, then writes a daily timer and a service that upgrades exactly the selected CLIs" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  run "$MANAGER" apply herdr-cli codex claude-code blender
  [ "$status" -eq 0 ]
  cmp "$REPO/lib/cli-upgrade.sh" "$HOME/.local/libexec/dotfiles/cli-upgrade"
  [ -x "$HOME/.local/libexec/dotfiles/cli-upgrade" ]
  grep -qx "ExecStart=/usr/bin/distrobox-enter -n ubuntu-dev -- $HOME/.local/libexec/dotfiles/cli-upgrade formula:herdr cask:codex cask:claude-code@latest" "$U/$JOB.service"
  grep -qx 'Type=oneshot' "$U/$JOB.service"
  grep -qx 'OnCalendar=daily' "$U/$JOB.timer"
  grep -qx 'Persistent=true' "$U/$JOB.timer"
  grep -qx 'WantedBy=timers.target' "$U/$JOB.timer"
  grep -qx "host-exec systemctl --user daemon-reload" "$HOME/calls"
  grep -qx "host-exec systemctl --user enable --now $JOB.timer" "$HOME/calls"
  # The timer is enabled only once its program exists
  grep -qx runner-present "$HOME/calls"
  ! grep -qx runner-absent "$HOME/calls" || false
  [[ "$output" == *"daily upgrade of herdr-cli codex claude-code enabled"* ]] || false
  # A selection of one CLI names only its package.
  : > "$HOME/calls"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  grep -qx "ExecStart=/usr/bin/distrobox-enter -n ubuntu-dev -- $HOME/.local/libexec/dotfiles/cli-upgrade cask:codex" "$U/$JOB.service"
  [[ "$output" == *"daily upgrade job updated for codex"* ]] || false
  # Working and unchanged: reloaded again (a failed reload is retried), but nothing is enabled twice.
  : > "$HOME/calls"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  ! grep -q 'enable --now' "$HOME/calls" || false
  [[ "$output" != *"daily upgrade"* ]] || false
}

@test "apply never enables the timer when the host's manager can't be reloaded, or when the timer doesn't start, and says what to run" {
  in_box; job_systemctl
  RELOAD_FAIL=1 run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"on the host: systemctl --user daemon-reload && systemctl --user enable --now $JOB.timer"* ]] || false
  ! grep -q 'enable --now' "$HOME/calls" || false
  # The next apply retries the reload, and an enabled timer that is not active is not taken for working.
  NO_START=1 run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  # The diagnosis and the repair command, each on its own, so a wrong state or a wrong command fails alone
  [[ "$output" == *"timer is enabled but inactive"* ]] || false
  [[ "$output" == *"systemctl --user daemon-reload && systemctl --user enable --now $JOB.timer"* ]] || false
  [[ "$output" != *"enabled (log"* ]] || false
  # No systemctl at all
  printf '#!/bin/sh\nexit 1\n' > "$HOME/bin/systemctl"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not reach the host's systemd"* ]] || false
}

@test "apply writes no job on a host install, outside the box or with no CLI selected" {
  job_systemctl
  U="$HOME/.config/systemd/user"
  run "$MANAGER" apply codex   # installTarget = host
  [ "$status" -eq 0 ]
  [ ! -e "$U" ]
  export DOTFILES_APPS_INSTALL_TARGET=distrobox   # the box machine's host side
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [ ! -e "$U" ]
  in_box
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [ ! -e "$U" ]
  ! grep -q systemctl "$HOME/calls" || false
}

@test "apply takes the job away when the CLIs are deselected, the selection is empty, or the machine leaves distrobox" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  for later in "apply blender" "apply" ; do
    run "$MANAGER" apply codex
    [ "$status" -eq 0 ]
    [ -f "$U/$JOB.timer" ]
    [ -f "$U/$JOB.service" ]
    : > "$HOME/calls"
    run "$MANAGER" $later
    [ "$status" -eq 0 ]
    [ ! -e "$U/$JOB.timer" ]
    [ ! -e "$U/$JOB.service" ]
    grep -qx "host-exec systemctl --user disable --now $JOB.timer" "$HOME/calls"
    [[ "$output" == *"removed the daily agent CLI upgrade job"* ]] || false
  done
  # An apply with nothing selected is quiet when there is no job to remove
  run "$MANAGER" apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # The same selection under installTarget = host, as after leaving distrobox
  run "$MANAGER" apply codex
  [ -f "$U/$JOB.timer" ]
  export DOTFILES_APPS_INSTALL_TARGET=host
  rm -f "$DOTFILES_APPS_CONTAINER_MARKER"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [ ! -e "$U/$JOB.timer" ]
  [ ! -e "$U/$JOB.service" ]
}

@test "drift reports one line for a missing, stale, runner-less, disabled or inactive job, with a repair that works, and none for a working one" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  line() { [ "$status" -eq 0 ] && [ "$(grep -c '^app-upgrade-job' <<<"$output")" -eq 1 ]; }
  run "$MANAGER" drift codex herdr-cli
  line
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' missing\tthe daily upgrade of codex herdr-cli is missing: dotfiles apply, in the box'* ]] || false
  run "$MANAGER" apply codex herdr-cli
  [ "$status" -eq 0 ]
  run "$MANAGER" drift codex herdr-cli
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
  # The selection changed since the units were written
  run "$MANAGER" drift codex herdr-cli claude-code
  line
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' stale\t'*'dotfiles apply, in the box'* ]] || false
  # The runner is gone: apply puts it back, so that is what drift says
  rm "$HOME/.local/libexec/dotfiles/cli-upgrade"
  run "$MANAGER" drift codex herdr-cli
  line
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' runner missing\t'*'dotfiles apply, in the box'* ]] || false
  run "$MANAGER" apply codex herdr-cli
  run "$MANAGER" drift codex herdr-cli
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
  # A runner older than the repo's
  echo '#!/bin/sh' > "$HOME/.local/libexec/dotfiles/cli-upgrade"
  run "$MANAGER" drift codex herdr-cli
  line
  [[ "$output" == *"$JOB stale"* ]] || false
  run "$MANAGER" apply codex herdr-cli
  # Disabled, and enabled but not running: the host command that repairs each
  echo disabled > "$HOME/timer-state"; : > "$HOME/timer-active"
  run "$MANAGER" drift codex herdr-cli
  line
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' disabled\tthe daily upgrade of codex herdr-cli is disabled: on the host: systemctl --user daemon-reload && systemctl --user enable --now '"$JOB.timer"* ]] || false
  echo enabled > "$HOME/timer-state"
  run "$MANAGER" drift codex herdr-cli
  line
  [[ "$output" == *"$JOB enabled but inactive"*"systemctl --user enable --now $JOB.timer"* ]] || false
  # No CLI selected but the job is still there
  run "$MANAGER" drift blender
  line
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' unselected\t'* ]] || false
  # The machine left distrobox with the job still written: still one line
  DOTFILES_APPS_INSTALL_TARGET=host run "$MANAGER" drift codex
  line
  [[ "$output" == *"$JOB unselected"* ]] || false
  rm -f "$U/$JOB.timer" "$U/$JOB.service"
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
}

@test "drift reports no upgrade job for a host install" {
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
}

# The program the service runs, with a stub brew and a stand-in process table.
upgrade_brew() { # installed: formula herdr; casks from $HOME/casks (default codex and claude-code@latest); BREW_FAIL names a failing kind
  [ -f "$HOME/casks" ] || printf 'codex\nclaude-code@latest\n' > "$HOME/casks"
  cat > "$HOME/bin/brew" <<'STUB'
#!/bin/sh
printf 'brew %s\n' "$*" >> "$HOME/calls"
case "$1" in
  list) [ "${LIST_FAIL:-}" != "$2" ] || { echo "Error: cannot list" >&2; exit 1; }
    case "$2" in --formula) echo herdr ;; --cask) cat "$HOME/casks" ;; esac ;;
  upgrade) echo "upgrading $* [dependents-check=${HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK:-} cleanup=${HOMEBREW_NO_INSTALL_CLEANUP:-}]"
    [ "${BREW_FAIL:-}" != "$2" ] || { echo "Error: boom" >&2; exit 1; } ;;
esac
STUB
  chmod +x "$HOME/bin/brew"
}
fake_process() { # <pid> <argv...> : a /proc entry owned by us
  local d="$HOME/proc/$1"; shift
  mkdir -p "$d"; printf '%s\0' "$@" > "$d/cmdline"
}
UPGRADE="$REPO/lib/cli-upgrade.sh"

@test "cli-upgrade upgrades the named packages, casks greedily, without dependents or cleanup, and logs to the state folder" {
  upgrade_brew; mkdir -p "$HOME/proc"; export DOTFILES_CLI_UPGRADE_PROC="$HOME/proc"
  fake_process 100 grep -r brew /etc
  fake_process 101 vim brew
  run "$UPGRADE" formula:herdr cask:codex cask:claude-code@latest
  [ "$status" -eq 0 ]
  grep -qx 'brew upgrade --formula herdr' "$HOME/calls"
  grep -qx 'brew upgrade --cask --greedy codex claude-code@latest' "$HOME/calls"
  # one inventory per kind
  [ "$(grep -c '^brew list' "$HOME/calls")" -eq 2 ]
  L="$HOME/.local/state/dotfiles/cli-upgrade.log"
  grep -q 'brew upgrade --formula herdr$' "$L"
  grep -q '^upgrading upgrade --cask --greedy codex claude-code@latest \[dependents-check=1 cleanup=1\]$' "$L"
  grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+[+-][0-9]{4} done \(exit 0\)$' "$L"
  # XDG_STATE_HOME moves the log
  export XDG_STATE_HOME="$HOME/st"
  run "$UPGRADE" cask:codex
  [ -f "$HOME/st/dotfiles/cli-upgrade.log" ]
}

@test "cli-upgrade upgrades an installed unversioned claude-code cask without switching channels" {
  upgrade_brew; mkdir -p "$HOME/proc"; export DOTFILES_CLI_UPGRADE_PROC="$HOME/proc"
  printf 'codex\nclaude-code\n' > "$HOME/casks"
  run "$UPGRADE" cask:codex cask:claude-code@latest
  [ "$status" -eq 0 ]
  grep -qx 'brew upgrade --cask --greedy codex claude-code' "$HOME/calls"
  ! grep -q 'not installed' "$HOME/.local/state/dotfiles/cli-upgrade.log" || false
}

@test "cli-upgrade skips the run while another Homebrew process runs" {
  upgrade_brew; mkdir -p "$HOME/proc"; export DOTFILES_CLI_UPGRADE_PROC="$HOME/proc"
  # An apply's brew bundle, a user's `brew install` (bash running the script), and Homebrew's own ruby
  for case in "/home/linuxbrew/.linuxbrew/bin/brew bundle" "/bin/bash /home/linuxbrew/.linuxbrew/bin/brew install foo" \
      "/home/linuxbrew/.linuxbrew/Homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby -W1 -- /home/linuxbrew/.linuxbrew/Homebrew/Library/Homebrew/brew.rb upgrade"; do
    rm -rf "$HOME/proc"; mkdir -p "$HOME/proc"; : > "$HOME/calls"
    # shellcheck disable=SC2086 # the words are the process's argv
    fake_process 200 $case
    run "$UPGRADE" cask:codex
    [ "$status" -eq 0 ]
    [ ! -s "$HOME/calls" ]
    grep -q 'skipped: another Homebrew process is running (pid 200)$' "$HOME/.local/state/dotfiles/cli-upgrade.log"
  done
}

@test "cli-upgrade leaves out a package that isn't installed, and exits non-zero with the failure logged when brew fails" {
  upgrade_brew; mkdir -p "$HOME/proc"; export DOTFILES_CLI_UPGRADE_PROC="$HOME/proc"
  L="$HOME/.local/state/dotfiles/cli-upgrade.log"
  run "$UPGRADE" cask:codex cask:missing
  [ "$status" -eq 0 ]
  grep -qx 'brew upgrade --cask --greedy codex' "$HOME/calls"
  grep -q 'skipped cask missing: not installed' "$L"
  : > "$HOME/calls"
  BREW_FAIL=--formula run "$UPGRADE" formula:herdr cask:codex
  [ "$status" -eq 1 ]
  grep -q 'failed: brew upgrade --formula exited 1$' "$L"
  # The cask still upgrades after the formula failed
  grep -qx 'brew upgrade --cask --greedy codex' "$HOME/calls"
  run "$UPGRADE" 'cask:bad name'
  [ "$status" -eq 2 ]
  run "$UPGRADE"
  [ "$status" -eq 2 ]
}

@test "cli-upgrade logs a failed inventory instead of calling the package not installed, fails the run, and still tries the other kind" {
  upgrade_brew; mkdir -p "$HOME/proc"; export DOTFILES_CLI_UPGRADE_PROC="$HOME/proc"
  L="$HOME/.local/state/dotfiles/cli-upgrade.log"
  LIST_FAIL=--formula run "$UPGRADE" formula:herdr cask:codex
  [ "$status" -eq 1 ]
  grep -q 'failed: brew list --formula exited 1$' "$L"
  ! grep -q 'skipped formula herdr' "$L" || false
  ! grep -q '^brew upgrade --formula' "$HOME/calls" || false
  grep -qx 'brew upgrade --cask --greedy codex' "$HOME/calls"
}

@test "preview and a one-off install leave the saved daily upgrade job alone; only apply reconciles it" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  cp "$U/$JOB.service" "$HOME/service.before"
  : > "$HOME/calls"
  run "$MANAGER" preview herdr-cli blender
  [ "$status" -eq 0 ]
  run "$MANAGER" install herdr-cli
  [ "$status" -eq 0 ]
  run "$MANAGER" install blender
  [ "$status" -eq 0 ]
  cmp "$U/$JOB.service" "$HOME/service.before"
  [ -f "$U/$JOB.timer" ]
  if grep -q systemctl "$HOME/calls"; then false; fi
  # Without a saved job a one-off install doesn't write one either
  rm -f "$U/$JOB.timer" "$U/$JOB.service"
  run "$MANAGER" install codex
  [ "$status" -eq 0 ]
  [ ! -e "$U/$JOB.timer" ]
}

@test "a failed stop keeps the job's units and says so; the next apply removes it, and drift reports it meanwhile" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  DISABLE_FAIL=1 run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not stop the daily agent CLI upgrade job on the host"* ]] || false
  [[ "$output" != *"removed the daily"* ]] || false
  [ -f "$U/$JOB.timer" ]
  [ -f "$U/$JOB.service" ]
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [[ "$output" == *"$JOB unselected"* ]] || false
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed the daily agent CLI upgrade job"* ]] || false
  [ ! -e "$U/$JOB.timer" ]
  [ ! -e "$U/$JOB.service" ]
}

@test "a masked timer is diagnosed, never overridden: apply and drift name the unmask, not the enable command" {
  in_box; job_systemctl
  echo masked > "$HOME/timer-state"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"timer is masked: the host masks the timer"*"systemctl --user unmask $JOB.timer"* ]] || false
  if grep -q 'enable --now' "$HOME/calls"; then false; fi
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-upgrade-job' <<<"$output")" -eq 1 ]
  [[ "$output" == *"$JOB masked"*"systemctl --user unmask $JOB.timer"* ]] || false
  [[ "$output" != *"enable --now"* ]] || false
}

@test "the real apply hook, rendered for Linux with nothing selected, removes a job left by an earlier selection" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  run "$MANAGER" apply codex
  [ -f "$U/$JOB.timer" ]
  printf '[data]\ninstallTarget = "distrobox"\nworkstationApps = []\n' > "$HOME/render.toml"
  PATH="$ORIG_PATH" chezmoi --source "$REPO" --config "$HOME/render.toml" execute-template --override-data '{"chezmoi":{"os":"linux"}}' < "$REPO/home/.chezmoiscripts/run_before_01-workstation-apps.sh.tmpl" > "$HOME/hook.sh"
  run sh "$HOME/hook.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed the daily agent CLI upgrade job"* ]] || false
  [ ! -e "$U/$JOB.timer" ]
  [ ! -e "$U/$JOB.service" ]
}

@test "a timer the user masked (a unit linked to /dev/null) is never written over or deleted; apply and drift report it" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  mkdir -p "$U"
  ln -s /dev/null "$U/$JOB.timer"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [ "$(readlink "$U/$JOB.timer")" = /dev/null ]
  [ ! -e "$U/$JOB.service" ]
  [ ! -e "$HOME/.local/libexec/dotfiles/cli-upgrade" ]
  [[ "$output" == *"you masked $JOB.timer, which dotfiles never overrides: on the host, systemctl --user unmask $JOB.timer, then dotfiles apply"* ]] || false
  if grep -q -e 'enable --now' -e daemon-reload "$HOME/calls"; then false; fi
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-upgrade-job' <<<"$output")" -eq 1 ]
  [[ "$output" == *$'app-upgrade-job\t'"$JOB"$' masked\t'*"unmask $JOB.timer, then"* ]] || false
  # Deselected: the mask stays, and nothing is reported as left over
  : > "$HOME/calls"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [ "$(readlink "$U/$JOB.timer")" = /dev/null ]
  [[ "$output" != *removed* ]] || false
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
  # Masked service beside a real timer: also kept
  rm "$U/$JOB.timer"; ln -s /dev/null "$U/$JOB.service"; printf '# Written by dotfiles (workstation-apps): do not edit\n[Timer]\n' > "$U/$JOB.timer"
  run "$MANAGER" apply blender
  [ "$(readlink "$U/$JOB.service")" = /dev/null ]
  [ ! -e "$U/$JOB.timer" ]
}

@test "an empty unit (systemd's other mask) and a masked service alone are kept; the message names the masked unit" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  mkdir -p "$U"
  : > "$U/$JOB.timer"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [ ! -s "$U/$JOB.timer" ]
  [ ! -e "$U/$JOB.service" ]
  [[ "$output" == *"you masked $JOB.timer, which"* ]] || false
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-upgrade-job' <<<"$output")" -eq 1 ]
  [[ "$output" == *"$JOB masked"* ]] || false
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [ -e "$U/$JOB.timer" ]
  [ ! -s "$U/$JOB.timer" ]
  rm "$U/$JOB.timer"
  # Only the service masked: the repair names the service
  ln -s /dev/null "$U/$JOB.service"
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"you masked $JOB.service, which dotfiles never overrides: on the host, systemctl --user unmask $JOB.service, then"* ]] || false
  [[ "$output" != *"unmask $JOB.timer"* ]] || false
  [ ! -e "$U/$JOB.timer" ]
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"$JOB masked"*"unmask $JOB.service, then"* ]] || false
  [[ "$output" != *"unmask $JOB.timer"* ]] || false
}

@test "a unit dotfiles didn't write at the job's names is never removed or written over" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  mkdir -p "$U"
  printf '[Timer]\nOnCalendar=weekly\n' > "$U/$JOB.timer"
  ln -s "$HOME/elsewhere.service" "$U/$JOB.service"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [[ "$output" != *removed* ]] || false
  grep -qx 'OnCalendar=weekly' "$U/$JOB.timer"
  [ -L "$U/$JOB.service" ]
  # Selected: apply refuses to write over them and says which, and drift reports it once
  run "$MANAGER" apply codex
  [ "$status" -eq 0 ]
  [[ "$output" == *"$JOB.timer $JOB.service in $U wasn't written by dotfiles and is left alone"* ]] || false
  grep -qx 'OnCalendar=weekly' "$U/$JOB.timer"
  [ ! -e "$HOME/.local/libexec/dotfiles/cli-upgrade" ]
  run "$MANAGER" drift codex
  [ "$status" -eq 0 ]
  [ "$(grep -c '^app-upgrade-job' <<<"$output")" -eq 1 ]
  [[ "$output" == *"not dotfiles' own"* ]] || false
  # With nothing selected they are not a leftover job
  run "$MANAGER" drift blender
  [ "$status" -eq 0 ]
  [[ "$output" != *app-upgrade-job* ]] || false
}

@test "withdrawing dotfiles' service leaves a timer of the user's at the same name, and its enablement, alone" {
  in_box; job_systemctl
  U="$HOME/.config/systemd/user"
  mkdir -p "$U"
  printf '[Timer]\nOnCalendar=weekly\n' > "$U/$JOB.timer"
  printf '# Written by dotfiles (workstation-apps): do not edit\n[Service]\nExecStart=/bin/true\n' > "$U/$JOB.service"
  echo enabled > "$HOME/timer-state"
  run "$MANAGER" apply blender
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed the daily agent CLI upgrade job"* ]] || false
  [ ! -e "$U/$JOB.service" ]
  grep -qx 'OnCalendar=weekly' "$U/$JOB.timer"
  [ "$(cat "$HOME/timer-state")" = enabled ]
  if grep -q 'disable --now' "$HOME/calls"; then false; fi
}
