#!/usr/bin/env bash
# Workstation app catalog (lib/workstation-apps.tsv): preview, install, drift and vendor copies.
# Usage: workstation-apps.sh ids | routes
#        workstation-apps.sh preview|install [--saved] [app...]
#        workstation-apps.sh apply [app...]      the chezmoi apply step for the saved selection
#        workstation-apps.sh drift [app...]      kind<TAB>target<TAB>action lines for bin/drift
#        workstation-apps.sh vendor [app...] | vendor remove <app>...
# Routes: formula and cask install with Homebrew (inside the box when installTarget = distrobox).
# apt installs a vendor's Ubuntu package (inside the box on Bazzite, where distrobox-export then
# puts it in the host menu; natively on an apt-based host). installer runs a vendor's official
# Linux installer into ~/.local when the app is missing (in the box on Bazzite: Herdr desktop runs there, its
# launcher exported to the host menu and its core kept in the box). tarball unpacks a vendor's official Linux
# tarball, checked against its pinned sha256, into ~/.local/opt/<package> (in the box on Bazzite, where
# distrobox-export puts its launcher in the host menu). release puts the one program in a vendor's
# official release archive, pinned by version and sha256, into ~/.local/bin when it is missing (the shared
# home, so on Bazzite the host and the box run the same copy). layered is a package layered onto the Bazzite
# host's image (rpm-ostree) from a vendor's COPR or repo file: dotfiles never layers it, it prints the commands for
# you to run on the host, and once it is layered apply keeps its settings and user service (Sunshine), or checks its
# system service and group (Docker's engine). manual is never automated.
# On Bazzite every app but the layered ones installs in the box. An app whose vendor would run its background part
# as a systemd user service runs it from an XDG autostart entry inside the box instead (OpenClaw's gateway), because
# the box's systemctl --user reaches the host's user manager and would run it on the host.
# With installTarget = distrobox, apply also keeps a daily systemd user timer that upgrades the selected agent CLIs
# (claude-code, codex, herdr-cli) in the box, which Homebrew doesn't do for them (cli_upgrade_job below).
# An app named on the command line must be in the catalog; with --saved (and
# for apply and drift) an ID the catalog no longer has is a retired app: warned about and skipped.
# Copies of a Homebrew-routed app that Homebrew doesn't manage are left alone and reported; only
# `vendor remove`, after you confirm, uninstalls them. Never execute this output as shell code.
# Extensions add rows: dotfiles apply writes them, IDs prefixed <extension>/, to
# ${XDG_STATE_HOME:-~/.local/state}/dotfiles/workstation-apps.ext.tsv, read after the catalog (docs/extensions.md).
# Test seams: DOTFILES_APPS_OS, _ARCH, _TABLE, _EXT_TABLE, _CONTAINER_MARKER, _APPLICATIONS, _INSTALL_TARGET,
# _ROOT (prefix for /etc and /usr/share/keyrings in the apt recipes), _PROC (the process table drift reads),
# _NVIDIA (the file whose presence means an NVIDIA driver is loaded).
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/root-steps.sh
. "$repo/lib/root-steps.sh"
table="${DOTFILES_APPS_TABLE:-$repo/lib/workstation-apps.tsv}"
case "${XDG_STATE_HOME:-}" in /*) ext_table="$XDG_STATE_HOME" ;; *) ext_table="$HOME/.local/state" ;; esac
ext_table="${DOTFILES_APPS_EXT_TABLE:-$ext_table/dotfiles/workstation-apps.ext.tsv}"
tables=("$table")
[ ! -f "$ext_table" ] || tables+=("$ext_table")
cmd="${1:-preview}"
[ "$#" -eq 0 ] || shift
os="${DOTFILES_APPS_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
arch="${DOTFILES_APPS_ARCH:-$(uname -m)}"
case "$arch" in aarch64) arch=arm64 ;; esac
case "$os" in darwin|linux) ;; *) echo "workstation-apps: unsupported OS: $os" >&2; exit 2 ;; esac
target="${DOTFILES_APPS_INSTALL_TARGET:-host}"
case "$target" in host|distrobox) ;; *) echo "workstation-apps: invalid installTarget: $target" >&2; exit 2 ;; esac
in_box=false
[ ! -e "${DOTFILES_APPS_CONTAINER_MARKER:-/run/.containerenv}" ] || in_box=true
apps_dir="${DOTFILES_APPS_APPLICATIONS:-/Applications}"
root="${DOTFILES_APPS_ROOT:-}"
box="${CONTAINER_ID:-ubuntu-dev}"

ids() { awk -F '|' '!/^#/ && NF && !seen[$1]++ {print $1}' "${tables[@]}"; }
known() { grep -qxF -- "$1" < <(ids); }
row() { # <id> : the catalog row for this OS and arch (os-arch, then os, then all)
  awk -F '|' -v id="$1" -v os="$os" -v arch="$arch" '
    $1 == id {
      if ($2 == "all") base=$0
      if ($2 == os) platform=$0
      if ($2 == os "-" arch) exact=$0
    }
    END { if (exact) print exact; else if (platform) print platform; else if (base) print base }
  ' "${tables[@]}"
}
fields() { # <id> : sets method package vendor label source note (method empty: no row here)
  local record
  record="$(row "$1")"
  app_id="$1" method="" package="" vendor="" label="" source="" note=""
  [ -n "$record" ] || return 0
  IFS='|' read -r _ _ method package vendor label source note <<<"$record"
  return 0
}
# OpenClaw's own steps (emoji font, launcher and its environment, link handler alias, gateway autostart entry, user-service
# and missing-autostart drift) belong to core's openclaw row alone. An extension's row for the same package carries its own
# copies, so core's never run for it and never double them.
core_openclaw() { [ "$app_id" = openclaw ] && [ "$package" = open-claw ]; }
tag() { [ "$label" = community ] && printf ' [community]' || true; }

# Homebrew: allowed on a host target, or inside a container (the box) for a distrobox target.
brew_here() { [ "$target" = host ] || $in_box; }
brew_lists=""
brew_installed() { # <method> <package> : a cask's channel (<cask>@latest) is also met by <cask> itself
  if [ -z "$brew_lists" ]; then
    brew_lists="$({ brew list --formula 2>/dev/null | sed 's/^/formula /'; brew list --cask 2>/dev/null | sed 's/^/cask /'; } || true)"
    brew_lists="${brew_lists:-none}"
  fi
  grep -qxF -e "$1 $2" -e "$1 ${2%@*}" <<<"$brew_lists"
}
brew_prefix="" brew_real=""
under_brew() { # <path> : Homebrew's own copy; an npm global under Homebrew's Node is not
  if [ -z "$brew_prefix" ]; then
    brew_prefix="$(brew --prefix 2>/dev/null || echo /nonexistent-brew)"
    brew_real="$(cd -P "$brew_prefix" 2>/dev/null && pwd || echo "$brew_prefix")"
  fi
  case "$1" in "$brew_prefix"/*) ;; *) return 1 ;; esac
  case "$(resolve "$1")" in "$brew_real"/lib/node_modules/*) return 1 ;; esac
  return 0
}

# apt: the box's (installTarget = distrobox), or an apt-based host's. Never the Bazzite host.
apt_skip() { # prints why apt apps can't install here; nothing when they can
  [ "$os" = linux ] || { echo "apt apps are Linux only"; return 0; }
  if [ "$target" = distrobox ] && ! $in_box; then echo "installTarget is distrobox and this is the host; apt apps install in the box"; return 0; fi
  if box_only && [ "$target" != distrobox ]; then echo "$package is managed only in the Bazzite box (installTarget = distrobox); install it yourself here"; return 0; fi
  command -v apt-get >/dev/null 2>&1 && command -v dpkg-query >/dev/null 2>&1 || echo "needs apt (Debian or Ubuntu)"
}
box_only() { # apt packages managed only in the box, never natively on an apt-based host
  case "$package" in code) return 0 ;; esac
  return 1
}
apt_installed() { grep -q 'install ok installed' < <(dpkg-query -W -f='${Status}' "$1" 2>/dev/null); }
# An apt package dotfiles installs from a pinned .deb has a pin; one from a vendor's apt repository tracks it.
apt_pin() { # <package> : the version the catalog pins (its recipe installs that .deb), or nothing
  if [ "$1" = "$package" ] && deb_form; then deb_paths 2>/dev/null && echo "$pin"; return 0; fi
  case "$1" in comfyui-desktop-2) echo 1.4.0 ;; esac
}
# An apt row whose vendor publishes only a .deb pins it in its vendor field, after the desktop fields:
# desktop:<command or app name>:<desktop id>:<link scheme>;deb:<upstream version>:<sha256>:<url>
# The row has the form once it names ;deb:, so a malformed pin stops instead of falling through to another install route.
deb_form() { case "$vendor" in *';deb:'*) return 0 ;; *) return 1 ;; esac; }
deb_paths() { # sets pin, sum and url from a valid deb form; says what is wrong and fails otherwise
  IFS=: read -r pin sum url <<<"${vendor#*;deb:}"
  [[ "$pin" =~ ^[0-9][0-9A-Za-z.+~-]*$ ]] && [[ "$sum" =~ ^[0-9a-f]{64}$ ]] && [[ "$url" =~ ^https://[^[:space:]]+$ ]] && return 0
  echo "workstation-apps: $package: the row's ;deb:<version>:<sha256>:<url> pin is not valid (a version, a 64-digit lowercase sha256 and an https URL); not installing it" >&2
  return 1
}
install_deb() { # the row's pinned .deb: download into a fresh folder, check its sha256, then apt-get install it
  local pin sum url tmp rc
  deb_paths || return 1
  tmp="$(mktemp -d)" || return 1
  if fetch_verified "$url" 256 "$sum" "$tmp/pinned.deb"; then as_root apt-get install -y "$tmp/pinned.deb"; else false; fi
  rc=$?; rm -rf "$tmp"; return "$rc"
}
apt_version() { # <package> : the installed upstream version (no epoch, no Debian revision), or nothing
  local v
  v="$(dpkg-query -W -f='${Version}' "$1" 2>/dev/null)" || return 0
  v="${v#*:}"
  printf '%s' "${v%-*}"
}
apt_outdated() { # sets have and pin; true when $package is installed older than its pin
  pin="$(apt_pin "$package")" have=""
  [ -n "$pin" ] || return 1
  have="$(apt_version "$package")"
  [ -n "$have" ] && ! at_least "$have" "$pin"
}
apt_upgrade() { # the command that brings $package to its pin
  local pin sum url
  if deb_form; then # no apt source holds the .deb: download the pin, check it and install the file
    deb_paths 2>/dev/null || { printf 'fix the row'"'"'s ;deb: pin in the catalog first'; return 0; }
    # The URL comes from a pack's row: %q makes it one literal word, and the file lands in a private folder, never over
    # a file of the caller's.
    # shellcheck disable=SC2016 # the command's own $d and $(...) expand when it is run, not here
    # The folder is removed by an EXIT trap in a subshell, so the command's own status is the download, check or apt
    # result, never the cleanup's.
    printf '%s(d="$(mktemp -d)" || exit 1; trap "rm -rf \"\$d\"" EXIT; curl -fsSLo "$d/pinned.deb" %q && echo "%s  $d/pinned.deb" | sha256sum -c - && sudo apt-get install -y "$d/pinned.deb")' \
      "$([ "$target" = distrobox ] && echo 'in the box: ')" "$url" "$sum"
    return 0
  fi
  # Its vendor's apt source, added by the pinned .deb
  printf '%ssudo apt-get update && sudo apt-get install --only-upgrade %s' "$([ "$target" = distrobox ] && echo 'in the box: ')" "$package"
}
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; } # callers check root_ok first
in_box_prefix() { if $in_box; then printf 'in the box: '; fi; }
fetch_verified() { # <url> <256|512> <pinned sum> <file> : download, then keep the file only if its sum matches
  local got
  curl -fsSL -o "$4" "$1" || return 1
  got="$("sha$2sum" "$4" 2>/dev/null)" || got=""
  got="${got%% *}"
  if [ -z "$3" ] || [ "$got" != "$3" ]; then
    echo "workstation-apps: ${4##*/} failed its sha$2 check (expected ${3:-a pinned sum}, got ${got:-none}); not installing it" >&2
    rm -f "$4"; return 1
  fi
}
emoji_font() { # Noto Color Emoji for OpenClaw's window, in the home folder's fonts: no root, nothing installed in the box
  local dir="$HOME/.local/share/fonts" tmp rc=0
  [ ! -f "$dir/NotoColorEmoji.ttf" ] || return 0
  # Downloaded beside its final name, so an interrupted run never leaves a partial font there.
  mkdir -p "$dir" && tmp="$(mktemp -d "$dir/.download.XXXXXX")" || return 1
  fetch_verified https://raw.githubusercontent.com/googlefonts/noto-emoji/v2.051/fonts/NotoColorEmoji.ttf 256 \
    72a635cb3d2f3524c51620cdde406b217204e8a6a06c6a096ff8ed4b5fd6e27b "$tmp/NotoColorEmoji.ttf" &&
    mv "$tmp/NotoColorEmoji.ttf" "$dir/NotoColorEmoji.ttf" || rc=1
  rm -rf "$tmp"
  return "$rc"
}
apt_recipe() { # <package> : the vendor's documented Ubuntu install, plus libsecret for the keyring
  local key list tmp fpr
  if deb_form; then install_deb; return; fi
  case "$1" in
    claude-desktop) # Anthropic's signed apt repository; the key is checked against its fingerprint
      key="$root/usr/share/keyrings/claude-desktop-archive-keyring.asc"
      list="$root/etc/apt/sources.list.d/claude-desktop.list"
      if [ ! -s "$list" ]; then
        as_root apt-get install -y curl gnupg || return 1
        as_root curl -fsSLo "$key" https://downloads.claude.ai/claude-desktop/key.asc || return 1
        fpr="$(gpg --show-keys --with-colons "$key" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
        if [ "$fpr" != 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE ]; then
          echo "workstation-apps: unexpected key fingerprint for claude-desktop (${fpr:-none}); not adding the repository" >&2
          as_root rm -f "$key"; return 1
        fi
        echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" |
          as_root tee "$list" >/dev/null || return 1
        as_root apt-get update || return 1
      fi
      as_root apt-get install -y claude-desktop libsecret-1-0 ;;
    code) # Microsoft's signed apt repository for VS Code, as Microsoft documents it; the key is checked
      # against its fingerprint. The package's postinst sees this source and adds no second one.
      key="$root/usr/share/keyrings/microsoft.gpg"
      list="$root/etc/apt/sources.list.d/vscode.sources"
      if [ ! -s "$list" ]; then
        as_root apt-get install -y curl gnupg || return 1
        tmp="$(mktemp -d)"
        curl -fsSL -o "$tmp/microsoft.asc" https://packages.microsoft.com/keys/microsoft.asc || { rm -rf "$tmp"; return 1; }
        fpr="$(gpg --show-keys --with-colons "$tmp/microsoft.asc" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
        if [ "$fpr" != BC528686B50D79E339D3721CEB3E94ADBE1229CF ]; then
          echo "workstation-apps: unexpected key fingerprint for Microsoft's repository (${fpr:-none}); not adding it" >&2
          rm -rf "$tmp"; return 1
        fi
        if ! { gpg --dearmor < "$tmp/microsoft.asc" > "$tmp/microsoft.gpg" && as_root install -m 644 "$tmp/microsoft.gpg" "$key"; }; then
          rm -rf "$tmp"; return 1
        fi
        rm -rf "$tmp"
        printf 'Types: deb\nURIs: https://packages.microsoft.com/repos/code\nSuites: stable\nComponents: main\nArchitectures: amd64,arm64,armhf\nSigned-By: /usr/share/keyrings/microsoft.gpg\n' |
          as_root tee "$list" >/dev/null || return 1
        as_root apt-get update || return 1
      fi
      as_root apt-get install -y code libsecret-1-0 ;;
    comfyui-desktop-2) # Comfy's Ubuntu package, pinned with the sha512 from Comfy's latest-linux.yml;
      # its postinst adds Comfy's apt source, so apt updates it from then on. No models are set up.
      tmp="$(mktemp -d)"
      fetch_verified "https://download.todesktop.com/241130tqe9q3y/comfyui-desktop-2-$(apt_pin comfyui-desktop-2)-build-2612235e8f4sqz4-amd64.deb" 512 \
        fb5bbdcaa7cf053b6bb281e32bf29348d60fc5e6cc39320055787a1b576a186804bc66cfb23e39e1c4f8d84e6efcf04bf4abdb451a7cd4bd9f1ddb66799e77f4 \
        "$tmp/comfyui-desktop-2_amd64.deb" &&
        as_root apt-get install -y "$tmp/comfyui-desktop-2_amd64.deb"
      local rc=$?; rm -rf "$tmp"; return "$rc" ;;
    obsidian) # Obsidian's Ubuntu package from its GitHub release, pinned with the sha256 GitHub publishes for it.
      # Obsidian has no apt source; it updates itself in the app, so the pin only sets the first install.
      tmp="$(mktemp -d)"
      fetch_verified https://github.com/obsidianmd/obsidian-releases/releases/download/v1.15.1/obsidian_1.15.1_amd64.deb 256 \
        f77b6dfc8c040214f2febad2b1b9b051b6a838a47b0f4fb90a31cfcb79b8fcec \
        "$tmp/obsidian_amd64.deb" &&
        as_root apt-get install -y "$tmp/obsidian_amd64.deb"
      local rc=$?; rm -rf "$tmp"; return "$rc" ;;
    infinitary) # Infinitary's Ubuntu package, pinned with the sha256 getinfinitary.com/downloads publishes for it.
      # Infinitary has no apt source. On an Ubuntu host it updates itself in the app, so there the pin only sets the
      # first install; in the box its updater (pkexec) can't run, so a new version comes from bumping this pin.
      tmp="$(mktemp -d)"
      fetch_verified https://downloads.getinfinitary.com/releases/v0.8.23/infinitary-0.8.23-linux-amd64.deb 256 \
        797a8185ad4d7dd76d7cf0af7978051c87d051ee0833ad4697fa907e4cdf04dd \
        "$tmp/infinitary_amd64.deb" &&
        as_root apt-get install -y "$tmp/infinitary_amd64.deb" libsecret-1-0
      local rc=$?; rm -rf "$tmp"; return "$rc" ;;
    open-claw) # OpenClaw's Ubuntu package from its GitHub release, pinned with the sha256 in that release's
      # SHA256SUMS.linux-app.txt. OpenClaw has no apt source, so a new version comes from moving this pin.
      tmp="$(mktemp -d)"
      fetch_verified https://github.com/openclaw/openclaw/releases/download/v2026.12.21/OpenClaw-2026.12.21-amd64.deb 256 \
        b2c0b1082d9f398982058b8bbea075032e92ac9bafd4fdc9ba4dbc113182e25e \
        "$tmp/open-claw_amd64.deb" &&
        as_root apt-get install -y "$tmp/open-claw_amd64.deb"
      local rc=$?; rm -rf "$tmp"; return "$rc" ;;
    chatgpt) # OpenAI's Ubuntu package; its postinst adds OpenAI's apt repository for updates
      tmp="$(mktemp -d)"
      curl -fsSL -o "$tmp/chatgpt_amd64.deb" https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_amd64.deb &&
        as_root apt-get install -y "$tmp/chatgpt_amd64.deb" libsecret-1-0
      local rc=$?; rm -rf "$tmp"; return "$rc" ;;
    *) as_root apt-get install -y "$1" ;;
  esac
}
on_host() { # <cmd>... : run on the host; from the box through distrobox-host-exec, from $HOME
  if $in_box; then (cd "$HOME" && distrobox-host-exec "$@"); else "$@"; fi
}
refresh_icon_cache() { # Linux only: GNOME misses new hicolor icons until the host's cache is rebuilt
  local dir="$HOME/.local/share/icons/hicolor"
  [ "$os" = linux ] && [ -f "$dir/icon-theme.cache" ] || return 0
  on_host gtk-update-icon-cache -f -t "$dir" >/dev/null 2>&1 || true
}
export_vendor() { # an apt row's desktop:<command or app name>:<desktop id>:<link scheme>, exported from the box
  local cmdname desktop scheme
  IFS=: read -r _ cmdname desktop scheme <<<"${vendor%%;deb:*}"
  [ -n "$desktop" ] || return 0
  export_app "$cmdname" "$desktop" "$scheme" || return 1
  case "$package" in
    infinitary) infinitary_icon; infinitary_launcher; infinitary_autostart ;;
    open-claw) ! core_openclaw || { openclaw_launcher; openclaw_gateway_autostart; } ;;
  esac
}
autostart_dir() { # the XDG autostart folder: $XDG_CONFIG_HOME/autostart, or ~/.config/autostart
  local c="${XDG_CONFIG_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  printf '%s/autostart' "$c"
}
box_autostart() { # the autostart entry dotfiles writes in the box for $package, if it writes one
  case "$package" in
    infinitary) printf '%s/%s-infinitary.desktop' "$(autostart_dir)" "$box" ;;
    open-claw) ! core_openclaw || printf '%s/openclaw-gateway-%s.desktop' "$(autostart_dir)" "$box" ;;
  esac
}
plain_path() { [[ "$1" =~ ^/[A-Za-z0-9._/+-]+$ ]]; } # a path that needs no quoting in an Exec line
changed=false
write_if_changed() { # <file> : stdin into <file> when it differs (sets changed); fails only when it can't write
  local tmp
  changed=false
  mkdir -p "${1%/*}" && tmp="$(mktemp "${1%/*}/.${1##*/}.XXXXXX")" || return 1
  cat > "$tmp" || { rm -f "$tmp"; return 1; }
  if cmp -s "$tmp" "$1"; then rm -f "$tmp"; return 0; fi
  chmod 644 "$tmp" && mv "$tmp" "$1" && changed=true
}
# Infinitary's package ships its icon only as a 1024x1024 PNG, a size hicolor's index.theme doesn't list, so
# GNOME can't resolve Icon=infinitary. Put one where the theme looks: the app's own SVG under scalable when this
# version ships it, else the PNG under 512x512 (GTK scales it). Kept in step every run; then refresh the cache.
infinitary_svg=opt/infinitary/resources/self-source/.claude/skills/infinitary-design/assets/app-icon.svg
infinitary_icon() {
  local dir="$HOME/.local/share/icons/hicolor" src dest
  [ "$os" = linux ] || return 0
  if [ -f "$root/$infinitary_svg" ]; then src="$root/$infinitary_svg" dest="$dir/scalable/apps/infinitary.svg"
  elif [ -f "$root/usr/share/icons/hicolor/1024x1024/apps/infinitary.png" ]; then
    src="$root/usr/share/icons/hicolor/1024x1024/apps/infinitary.png" dest="$dir/512x512/apps/infinitary.png"
  else return 0
  fi
  cmp -s "$src" "$dest" && return 0
  if ! { mkdir -p "${dest%/*}" && cp "$src" "$dest"; }; then
    echo "workstation-apps: could not install Infinitary's icon at $dest" >&2; return 0
  fi
  refresh_icon_cache
}
# Infinitary's diagnostics default off: the menu launcher starts it with INFINITARY_TELEMETRY=0, which empties
# its diagnostics destination whatever its Sharing switch says. In the box: the exported launcher's Exec runs the
# app through env. On an Ubuntu host: a copy of the package's launcher in ~/.local/share/applications, which
# shadows /usr/share/applications/infinitary.desktop and survives the app's self-updates. Rewritten every run.
# In the box the Exec also names Infinitary's data folder with Chromium's --user-data-dir. A window started with
# no first mate running otherwise hands the first mate to `systemctl --user`, which from the box reaches the
# host's user manager: it writes a host unit whose ExecStart is the box-only /opt/infinitary path, the host fails
# it (203/EXEC) every 10 s, and the first mate never runs. With the folder named, the window starts no service and
# runs its first mate itself, on the same folder; the first mate then stops when the window quits.
infinitary_env="INFINITARY_TELEMETRY=0"
infinitary_unit=com.getinfinitary.infinitary.run.service
infinitary_data_dir() { # Infinitary's data folder: $XDG_CONFIG_HOME/infinitary, or ~/.config/infinitary
  local c="${XDG_CONFIG_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  printf '%s/infinitary' "$c"
}
infinitary_launcher() {
  local apps="$HOME/.local/share/applications" file src dir
  [ "$os" = linux ] || return 0
  infinitary_stale_unit
  if $in_box; then
    file="$apps/$box-infinitary.desktop"
    [ -f "$file" ] || return 0
    dir="$(infinitary_data_dir)"
    # Only a path that needs no quoting in an Exec line; anything else keeps the launcher as it is.
    if ! plain_path "$dir"; then
      echo "workstation-apps: Infinitary's data folder $dir needs quoting in a launcher; its menu launcher is left as it is" >&2
      return 0
    fi
    # Exec: env INFINITARY_TELEMETRY=0 after the box's "--", and --user-data-dir=<folder> just before %U (any
    # earlier --user-data-dir, for a folder since moved, replaced). A launcher already right is not rewritten.
    write_if_changed "$file" < <(awk -v env="env $infinitary_env" -v flag="--user-data-dir=$dir" '
      /^Exec=/ && / -- / {
        line = $0
        gsub(/ --user-data-dir=[^ ]*/, "", line)
        sub(/ +$/, "", line) # distrobox-export ends the line in "%U ", which would hide the field code
        if (index(line, " " env " ") == 0) sub(/ -- */, " -- " env " ", line)
        if (match(line, / +%[uUfF]$/)) line = substr(line, 1, RSTART - 1) " " flag " " substr(line, RSTART + RLENGTH - 2)
        else line = line " " flag
        $0 = line
      }
      { print }' "$file")
    return 0
  fi
  src="$root/usr/share/applications/infinitary.desktop" file="$apps/infinitary.desktop"
  [ -f "$src" ] || return 0
  if [ -e "$file" ] && ! grep -q '^X-Dotfiles-Env-Of=' "$file"; then
    echo "workstation-apps: $file belongs to another install; Infinitary's menu launcher keeps its diagnostics setting" >&2
    return 0
  fi
  mkdir -p "$apps"
  sed -e "s|^Exec=|Exec=env $infinitary_env |" -e "/^\[Desktop Entry\]/{p;s|.*|X-Dotfiles-Env-Of=$src|;}" "$src" > "$file"
  update-desktop-database "$apps" >/dev/null 2>&1 || true
}
# The host unit an in-box window wrote before its launcher named the data folder: its ExecStart is a program only
# the box has, so the host retries it forever. When the host can't run that program, stop the unit and remove it.
# Only this unit, only then; a unit the host can run (Infinitary installed on an Ubuntu host) is left alone.
infinitary_stale_unit() {
  local c unit exe
  c="${XDG_CONFIG_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  unit="$c/systemd/user/$infinitary_unit"
  [ -f "$unit" ] || return 0
  exe="$(sed -n 's/^ExecStart=[-@:+!]*//p' "$unit" | head -n 1)"
  case "$exe" in \"*) exe="${exe#\"}"; exe="${exe%%\"*}" ;; *) exe="${exe%%[[:space:]]*}" ;; esac
  [ -n "$exe" ] || return 0
  on_host test -x "$exe" 2>/dev/null && return 0
  echo "workstation-apps: removing $unit: the host can't run its $exe (written by Infinitary's window in the box)"
  on_host systemctl --user stop "$infinitary_unit" >/dev/null 2>&1 || true
  rm -f "$unit"
  on_host systemctl --user daemon-reload >/dev/null 2>&1 || true
  on_host systemctl --user reset-failed "$infinitary_unit" >/dev/null 2>&1 || true
}
# Infinitary at login, in the box: its own Settings > Start at login writes ~/.config/autostart/infinitary.desktop
# with the box-only /opt/infinitary launcher and no data folder, which the host's session can't start (and which, run
# in the box, would bring back the host unit above). dotfiles writes its own entry under another name instead, with
# the exported launcher's Exec, so the first mate starts in the window at login. Rewritten when it differs.
infinitary_autostart() {
  local src="$HOME/.local/share/applications/$box-infinitary.desktop" exec
  [ "$target" = distrobox ] && $in_box && [ -f "$src" ] || return 0
  exec="$(sed -n 's/^Exec=//p' "$src" | head -n 1 | sed -E 's/ +%[uUfF]( |$)/\1/g; s/ +$//')"
  case "$exec" in *" -- "*--user-data-dir=*) ;; *) return 0 ;; esac # a launcher left as it was (above) starts nothing at login
  write_if_changed "$(box_autostart)" < <(
    printf '[Desktop Entry]\nType=Application\nName=Infinitary (on %s)\nComment=Starts Infinitary inside the %s box at login; its first mate runs in the window\nExec=%s\nIcon=infinitary\nTerminal=false\nX-GNOME-Autostart-enabled=true\n' \
      "$box" "$box" "$exec") ||
    echo "workstation-apps: could not write Infinitary's autostart entry in $(autostart_dir)" >&2
  return 0
}
# OpenClaw in the box. Its package launcher is exported to the host menu (ubuntu-dev-OpenClaw.desktop), which is also
# its openclaw:// default. The app writes its own handler, openclaw-desktop-handler.desktop, with the box-only
# /usr/bin/openclaw-desktop when it starts; that name becomes a hidden alias of the exported launcher (export_app), but
# never the default, since the app rewrites it.
openclaw_desktop=OpenClaw
openclaw_handler=openclaw-desktop-handler
openclaw_cli="$HOME/.openclaw/bin/openclaw"
# The package's own CLI installer, with no gateway probe, service change or onboarding. Opening the app first instead,
# with no OpenClaw config yet, starts its local setup, which registers the gateway as a host service.
openclaw_cli_step="in the box, run /usr/lib/OpenClaw/install-cli.sh --runtime-only"
openclaw_env() { # OpenClaw's WebKit leaks file descriptors under NVIDIA's driver and crashes within seconds (before the fix);
  # newer releases set this themselves (openclaw/openclaw#216837) and keep a value already set
  [ ! -e "${DOTFILES_APPS_NVIDIA:-/proc/driver/nvidia/version}" ] || echo WEBKIT_DISABLE_DMABUF_RENDERER=1
}
openclaw_launcher() { # the menu launcher starts the app with openclaw_env, kept in step every run
  local apps="$HOME/.local/share/applications" env file src alias
  [ "$os" = linux ] || return 0
  env="$(openclaw_env)"
  if $in_box; then
    file="$apps/$box-$openclaw_desktop.desktop" alias="$apps/$openclaw_handler.desktop"
    [ -f "$file" ] || return 0
    write_if_changed "$file" < <(awk -v env="$env" '
      /^Exec=/ && / -- / {
        line = $0
        gsub(/env WEBKIT_DISABLE_DMABUF_RENDERER=1 +/, "", line)
        if (env != "") sub(/ -- +/, " -- env " env " ", line)
        if (line !~ / %[uUfF]( |$)/) line = line " %u"
        $0 = line
      }
      { print }' "$file") || return 1
    # The hidden alias is a copy of the exported launcher: keep it in step.
    if $changed && [ -f "$alias" ] && grep -q '^X-Dotfiles-Alias-Of=' "$alias"; then write_alias "$file" "$alias" || return 1; fi
    return 0
  fi
  # An Ubuntu host: with NVIDIA, a copy of the package's launcher in ~/.local/share/applications shadows it.
  src="$root/usr/share/applications/$openclaw_desktop.desktop" file="$apps/$openclaw_desktop.desktop"
  if [ -e "$file" ] && ! grep -q '^X-Dotfiles-Env-Of=' "$file"; then
    [ -z "$env" ] || echo "workstation-apps: $file belongs to another install; OpenClaw's menu launcher keeps its environment" >&2
    return 0
  fi
  if [ -z "$env" ] || [ ! -f "$src" ]; then
    [ ! -e "$file" ] || { rm -f "$file"; update-desktop-database "$apps" >/dev/null 2>&1 || true; }
    return 0
  fi
  write_if_changed "$file" < <(sed -e "s|^Exec=|Exec=env $env |" -e "/^\[Desktop Entry\]/{p;s|.*|X-Dotfiles-Env-Of=$src|;}" "$src") || return 1
  ! $changed || update-desktop-database "$apps" >/dev/null 2>&1 || true
}
# The desktop app can't run the gateway itself: on Linux it hands it to a systemd user service, which from the box
# would land on the host's user manager and run the gateway on the host. In the box (installTarget = distrobox), an
# XDG autostart entry starts `openclaw gateway run` inside the box at login instead, and the app attaches to that
# gateway. It is written once the package's /usr/lib/OpenClaw/install-cli.sh (or an earlier launch of the app) has put
# the CLI in ~/.openclaw/bin. TMPDIR: the box's /tmp is owned by the host's root (nobody in the box), which OpenClaw refuses
# for plugin work, so the gateway uses its own owner-only ~/.openclaw/tmp. Some paths (doctor maintenance, worker
# temp roots) ignore TMPDIR and use OPENCLAW_INTERNAL_WORKER_TMPDIR, else /tmp/openclaw, so that is set too.
# Path: without it, gio launch starts the gateway in the caller's folder; the gateway keeps that path for the helpers
# it spawns, which fail once the folder is renamed or removed. distrobox-enter carries it into the box.
openclaw_gateway_autostart() {
  local entry tmpdir="$HOME/.openclaw/tmp"
  [ "$target" = distrobox ] && $in_box || return 0
  entry="$(box_autostart)"
  if [ ! -x "$openclaw_cli" ]; then
    echo "workstation-apps: openclaw: its gateway's autostart entry waits for $openclaw_cli: $openclaw_cli_step, then dotfiles apply (docs/workstation-apps.md, OpenClaw)"
    return 0
  fi
  if ! plain_path "$HOME"; then
    echo "workstation-apps: $HOME needs quoting in a launcher; OpenClaw's gateway autostart entry is not written" >&2
    return 0
  fi
  [ -d "$tmpdir" ] || mkdir -m 700 "$tmpdir" || return 1
  write_if_changed "$entry" < <(
    printf '[Desktop Entry]\nType=Application\nName=OpenClaw Gateway (on %s)\nComment=Starts the OpenClaw Gateway inside the %s box at login (no systemd service)\nExec=/usr/bin/distrobox-enter -n %s -- env TMPDIR=%s OPENCLAW_INTERNAL_WORKER_TMPDIR=%s/openclaw %s gateway run\nPath=%s\nTerminal=false\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n' \
      "$box" "$box" "$box" "$tmpdir" "$tmpdir" "$openclaw_cli" "$HOME") || return 1
  ! $changed || [ "$cmd" != apply ] || echo "workstation-apps: openclaw: wrote $entry; it starts the gateway in the box at the next login (on the host, gio launch $entry starts it now)"
}
# On Bazzite (installTarget = distrobox), as kind<TAB>target<TAB>action drift lines: what would run these apps on the
# host, whether or not they are selected (an OpenClaw user service, Infinitary's own Start at login entry); for a
# selected app, what would not start it at login; once an app is no longer selected, dotfiles' autostart entry that
# still starts it at login (disabling leaves it in place). Read from the shared home, so from the host or the box alike.
box_app_drift() { # <id> <selected: true or false>
  local id="$1" c="${XDG_CONFIG_HOME:-}" u entry
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  entry="$(box_autostart)"
  case "$package" in
    infinitary)
      [ ! -e "$(autostart_dir)/infinitary.desktop" ] ||
        printf 'app-autostart\t%s %s\t%s\n' "$id" "$(autostart_dir)/infinitary.desktop" \
          "Infinitary's own Start at login runs a box-only path the host can't start: turn it off in Infinitary's Settings (or delete the file); while $id is selected, dotfiles' $box-infinitary.desktop starts it at login" ;;
    open-claw)
      ! core_openclaw || for u in "$c/systemd/user/openclaw-gateway.service" "$c"/systemd/user/openclaw-node*.service; do
        [ -f "$u" ] || continue
        printf 'app-service\t%s %s\t%s\n' "$id" "${u##*/}" \
          "on Bazzite OpenClaw runs no service (while $id is selected, its gateway starts in the box at login): on the host, systemctl --user disable --now ${u##*/}, then rm $u"
      done ;;
  esac
  if ! $2; then
    [ -z "$entry" ] || [ ! -e "$entry" ] ||
      printf 'app-autostart\t%s %s\t%s\n' "$id" "$entry" "$id is not selected but this entry still starts it at login: rm $entry (or dotfiles apps enable $id)"
    return 0
  fi
  core_openclaw && [ -f "$HOME/.local/share/applications/$box-$openclaw_desktop.desktop" ] && [ ! -f "$entry" ] || return 0
  if [ -x "$openclaw_cli" ]; then printf 'app-autostart\t%s %s missing\t%s\n' "$id" "$entry" "dotfiles apply, in the box"
  else printf 'app-autostart\t%s %s missing\t%s\n' "$id" "$entry" "$openclaw_cli_step, then dotfiles apply in the box"; fi
}
# The daily Agent CLI upgrade job (docs/workstation-apps.md, "Agent CLI upgrades"). Homebrew's claude-code@latest and
# codex casks don't update themselves, so on Bazzite (installTarget = distrobox) a systemd user timer upgrades the
# selected CLIs (claude-code, codex, herdr-cli) once a day. The timer lives on the host, the one place a scheduler
# keeps running while the box is stopped; its service starts the box and runs ~/.local/libexec/dotfiles/cli-upgrade
# in it, which runs brew there. The units sit in the shared home, so apply in the box writes them, and the host's
# systemctl (through distrobox-host-exec) enables them.
cli_upgrade_name=dotfiles-cli-upgrade
cli_upgrade_script() { printf '%s/.local/libexec/dotfiles/cli-upgrade' "$HOME"; }
cli_upgrade_unit_dir() {
  local c="${XDG_CONFIG_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  printf '%s/systemd/user' "$c"
}
cli_upgrade_job_wanted() { # sets job_ids and job_args from the picked apps: the selected CLIs' Homebrew packages
  local id
  job_ids=() job_args=()
  for id in ${picked[@]+"${picked[@]}"}; do
    case "$id" in claude-code|codex|herdr-cli) ;; *) continue ;; esac
    fields "$id"
    case "$method" in formula|cask) job_ids+=("$id"); job_args+=("$method:$package") ;; esac
  done
}
cli_upgrade_service() {
  printf '# Written by dotfiles (workstation-apps): do not edit; dotfiles apply rewrites it.\n[Unit]\nDescription=Upgrade the box'"'"'s Homebrew agent CLIs (%s)\n\n[Service]\nType=oneshot\nExecStart=/usr/bin/distrobox-enter -n %s -- %s %s\n' \
    "${job_ids[*]}" "$box" "$(cli_upgrade_script)" "${job_args[*]}"
}
cli_upgrade_timer() {
  printf '# Written by dotfiles (workstation-apps): do not edit; dotfiles apply rewrites it.\n[Unit]\nDescription=Upgrade the box'"'"'s Homebrew agent CLIs daily\n\n[Timer]\nOnCalendar=daily\nRandomizedDelaySec=1h\n# a run missed while the PC was off happens at the next start\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n'
}
cli_upgrade_timer_state() { # working, or what the host's manager says; nothing when it can't be asked
  local e a
  e="$(on_host systemctl --user is-enabled "$cli_upgrade_name.timer" 2>/dev/null || true)"
  a="$(on_host systemctl --user is-active "$cli_upgrade_name.timer" 2>/dev/null || true)"
  [ -n "$e$a" ] || return 0
  if [ "$e" = enabled ] && [ "$a" = active ]; then echo working
  elif [ "$e" = enabled ]; then echo "enabled but ${a:-not active}"
  else echo "${e:-not enabled}"; fi
}
# What `systemctl --user enable --now` can repair; a mask or any other state it can't is diagnosed, never overridden.
cli_upgrade_repairable() { case "$1" in disabled|"not enabled"|"enabled but "*) return 0 ;; *) return 1 ;; esac; }
cli_upgrade_repair() { # <state> : the words that follow "is <state>:" in a warning or drift line
  local host="systemctl --user daemon-reload && systemctl --user enable --now $cli_upgrade_name.timer"
  if cli_upgrade_repairable "$1"; then printf 'on the host: %s' "$host"
  else case "$1" in
    masked*) printf 'the host masks the timer, which dotfiles never overrides: on the host, systemctl --user unmask %s.timer, then dotfiles apply' "$cli_upgrade_name" ;;
    *) printf 'on the host, find out why: systemctl --user status %s.timer' "$cli_upgrade_name" ;;
  esac; fi
}
# A mask the user made is a unit file linked to /dev/null or an empty one (systemd.unit); it is their opt-out, so
# dotfiles never writes over or deletes it. dotfiles owns only the regular files it wrote, which start with its marker.
cli_upgrade_marker='# Written by dotfiles (workstation-apps)'
cli_upgrade_is_mask() { { [ -L "$1" ] && [ "$(readlink "$1")" = /dev/null ]; } || { [ -f "$1" ] && [ ! -L "$1" ] && [ ! -s "$1" ]; }; }
cli_upgrade_is_own() { [ -f "$1" ] && [ ! -L "$1" ] && [[ "$(head -n 1 "$1" 2>/dev/null)" == "$cli_upgrade_marker"* ]]; }
cli_upgrade_masked_units() { # <unit dir> : the masked units of the job, by name
  local u
  for u in "$cli_upgrade_name.timer" "$cli_upgrade_name.service"; do
    if cli_upgrade_is_mask "$1/$u"; then printf '%s\n' "$u"; fi
  done
}
cli_upgrade_masked() { [ -n "$(cli_upgrade_masked_units "$1")" ]; }
cli_upgrade_foreign() { # <unit dir> : a unit at the job's names that is neither a mask nor dotfiles' own
  local u f
  for u in "$cli_upgrade_name.timer" "$cli_upgrade_name.service"; do
    f="$1/$u"
    if { [ -e "$f" ] || [ -L "$f" ]; } && ! cli_upgrade_is_mask "$f" && ! cli_upgrade_is_own "$f"; then printf '%s\n' "$u"; fi
  done
}
cli_upgrade_unmask_words() { # <unit dir>
  local units
  units="$(cli_upgrade_masked_units "$1" | tr '\n' ' ')"
  printf 'you masked %s, which dotfiles never overrides: on the host, systemctl --user unmask %s, then dotfiles apply' "${units% }" "${units% }"
}
cli_upgrade_own_units() { # <unit dir> : the unit files dotfiles wrote there
  local f
  for f in "$1/$cli_upgrade_name.timer" "$1/$cli_upgrade_name.service"; do
    if cli_upgrade_is_own "$f"; then printf '%s\n' "$f"; fi
  done
}
cli_upgrade_leftover() { [ -n "$(cli_upgrade_own_units "$1")" ]; }
cli_upgrade_remove() { # <unit dir> <why> : stop the timer, then delete the units; success is reported only once both are done
  local d="$1" f
  # Only dotfiles' own timer is stopped: a timer of the user's at that name keeps its state and enablement
  if cli_upgrade_is_own "$d/$cli_upgrade_name.timer" && ! on_host systemctl --user disable --now "$cli_upgrade_name.timer" >/dev/null 2>&1; then
    # Deleting the files now would leave a timer loaded on the host that nothing can then stop
    echo "workstation-apps: could not stop the daily agent CLI upgrade job on the host, so its units stay for the next apply: on the host, systemctl --user disable --now $cli_upgrade_name.timer" >&2
    return 1
  fi
  cli_upgrade_own_units "$d" | while IFS= read -r f; do rm -f "$f"; done
  if cli_upgrade_leftover "$d"; then
    echo "workstation-apps: could not delete the daily agent CLI upgrade job's units in $d; it is stopped, delete them by hand" >&2
    return 1
  fi
  on_host systemctl --user daemon-reload >/dev/null 2>&1 ||
    echo "workstation-apps: the host's systemd still lists the removed upgrade job until its next reload: on the host, systemctl --user daemon-reload" >&2
  echo "workstation-apps: removed the daily agent CLI upgrade job: $2"
}
cli_upgrade_job() { # apply only: in the box with a CLI selected, write the runner and units and start the timer; otherwise take the job away
  local d runner src changed_any=false state
  [ "$cmd" = apply ] && [ "$os" = linux ] || return 0
  cli_upgrade_job_wanted
  d="$(cli_upgrade_unit_dir)"
  if [ "$target" != distrobox ] || [ "${#job_ids[@]}" -eq 0 ]; then
    # Deselected, or the machine left distrobox: nothing may keep upgrading outside the selection
    ! cli_upgrade_leftover "$d" || cli_upgrade_remove "$d" "no agent CLI is selected for the box" || true
    return 0
  fi
  $in_box || return 0
  if cli_upgrade_masked "$d"; then
    echo "workstation-apps: the daily agent CLI upgrade job is not written: $(cli_upgrade_unmask_words "$d")" >&2
    return 0
  fi
  if [ -n "$(cli_upgrade_foreign "$d")" ]; then
    echo "workstation-apps: the daily agent CLI upgrade job is not written: $(cli_upgrade_foreign "$d" | tr '\n' ' ')in $d wasn't written by dotfiles and is left alone; move it away, then dotfiles apply" >&2
    return 0
  fi
  if ! plain_path "$HOME"; then
    echo "workstation-apps: $HOME needs quoting in a unit; the daily agent CLI upgrade job is not written" >&2
    return 0
  fi
  # The runner first: the timer must never be enabled before the program it starts exists. It is the repo's own
  # file, copied here because `dotfiles apps enable` runs scripts only and chezmoi would not install it.
  runner="$(cli_upgrade_script)" src="$repo/lib/cli-upgrade.sh"
  if ! { write_if_changed "$runner" < "$src" && chmod 755 "$runner"; }; then
    echo "workstation-apps: could not install $runner; the daily upgrade job is not enabled" >&2
    return 0
  fi
  ! $changed || changed_any=true
  write_if_changed "$d/$cli_upgrade_name.service" < <(cli_upgrade_service) || { echo "workstation-apps: could not write $d/$cli_upgrade_name.service" >&2; return 0; }
  ! $changed || changed_any=true
  write_if_changed "$d/$cli_upgrade_name.timer" < <(cli_upgrade_timer) || { echo "workstation-apps: could not write $d/$cli_upgrade_name.timer" >&2; return 0; }
  ! $changed || changed_any=true
  # Reloaded on every apply, so a reload that failed last time is retried
  if ! on_host systemctl --user daemon-reload >/dev/null 2>&1; then
    echo "workstation-apps: could not reach the host's systemd; $(cli_upgrade_repair disabled)" >&2
    return 0
  fi
  state="$(cli_upgrade_timer_state)"
  if [ "$state" = working ]; then
    ! $changed_any || echo "workstation-apps: daily upgrade job updated for ${job_ids[*]}"
    return 0
  fi
  if cli_upgrade_repairable "$state" || [ -z "$state" ]; then
    on_host systemctl --user enable --now "$cli_upgrade_name.timer" >/dev/null 2>&1 || true
    state="$(cli_upgrade_timer_state)"
  fi
  if [ "$state" = working ]; then
    echo "workstation-apps: daily upgrade of ${job_ids[*]} enabled (log: ${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/cli-upgrade.log)"
  else
    echo "workstation-apps: the daily upgrade job's timer is ${state:-unknown}: $(cli_upgrade_repair "${state:-not enabled}")" >&2
  fi
}
cli_upgrade_drift() { # one drift line when the job is missing, out of step with the selection, or not running
  local d state="" ts fix="dotfiles apply, in the box"
  [ "$os" = linux ] || return 0
  cli_upgrade_job_wanted
  d="$(cli_upgrade_unit_dir)"
  if [ "$target" != distrobox ] || [ "${#job_ids[@]}" -eq 0 ]; then
    # Left behind by a deselection or a switch to the host target
    cli_upgrade_leftover "$d" || return 0
    printf 'app-upgrade-job\t%s unselected\t%s\n' "$cli_upgrade_name" "no agent CLI is selected for the box but its daily upgrade job is still written: dotfiles apply"
    return 0
  fi
  if cli_upgrade_masked "$d"; then state=masked; fix="$(cli_upgrade_unmask_words "$d")"
  elif [ -n "$(cli_upgrade_foreign "$d")" ]; then state="not dotfiles' own"; fix="$(cli_upgrade_foreign "$d" | tr '\n' ' ')in $d wasn't written by dotfiles: move it away, then dotfiles apply"
  elif [ ! -f "$d/$cli_upgrade_name.timer" ] || [ ! -f "$d/$cli_upgrade_name.service" ]; then state=missing
  elif [ ! -x "$(cli_upgrade_script)" ]; then state="runner missing"
  elif ! cli_upgrade_service | cmp -s - "$d/$cli_upgrade_name.service" || ! cli_upgrade_timer | cmp -s - "$d/$cli_upgrade_name.timer" ||
    ! cmp -s "$repo/lib/cli-upgrade.sh" "$(cli_upgrade_script)"; then state=stale
  else
    ts="$(cli_upgrade_timer_state)"
    # Nothing printed means the host's systemctl couldn't be asked (no distrobox-host-exec): not a finding
    [ -z "$ts" ] || [ "$ts" = working ] || { state="$ts"; fix="$(cli_upgrade_repair "$ts")"; }
  fi
  [ -n "$state" ] || return 0
  printf 'app-upgrade-job\t%s %s\t%s\n' "$cli_upgrade_name" "$state" "the daily upgrade of ${job_ids[*]} is $state: $fix"
}
write_alias() { # <exported .desktop> <alias .desktop> : the alias, a hidden copy marked as an alias of the exported one
  { sed '/^NoDisplay=/d; /^X-Dotfiles-Alias-Of=/d' "$1" | awk -v of="${1##*/}" '
      { print } /^\[Desktop Entry\]/ && !done { print "NoDisplay=true"; print "X-Dotfiles-Alias-Of=" of; done = 1 }'; } > "$2.tmp" &&
    mv "$2.tmp" "$2"
}
link_alias() { # <desktop id> : the launcher name an app writes for its links, when it isn't <desktop id>.desktop
  if [ "$1" = "$openclaw_desktop" ] && core_openclaw; then echo "$openclaw_handler"; else echo "$1"; fi
}
box_handler() { # <.desktop> : a link handler the app wrote itself from the box, with a program only the box has
  # (OpenClaw's openclaw-desktop-handler.desktop runs /usr/bin/openclaw-desktop), so the host can't open links with it
  core_openclaw || return 1
  case "${1##*/}" in "$openclaw_handler.desktop") grep -Eq '^Exec="?/usr/bin/openclaw-desktop"?( |$)' "$1" ;; *) return 1 ;; esac
}
export_app() { # <command, app name or .desktop file> <desktop id> [link scheme] : in the box only: launcher in the
  # host menu and, for an app with a link scheme, a link handler the app's own rewrite matches
  local cmdname="$1" desktop="$2" scheme="${3:-}" apps exported alias default
  $in_box || return 0
  apps="$HOME/.local/share/applications" exported="$apps/$box-$desktop.desktop" alias="$apps/$(link_alias "$desktop").desktop"
  # ChatGPT, for one, registers for http and https; keep the host's browser as their default.
  local s web=""
  for s in http https; do web="$web $s=$(on_host xdg-mime query default "x-scheme-handler/$s" 2>/dev/null || true)"; done
  if [ ! -f "$exported" ]; then
    distrobox-export --app "$cmdname" >/dev/null || { echo "workstation-apps: distrobox-export --app $cmdname failed" >&2; return 1; }
    [ -f "$exported" ] || { echo "workstation-apps: distrobox-export wrote no $exported" >&2; return 1; }
  fi
  # Each app with a link scheme rewrites its link default to <desktop>.desktop on every start. A hidden alias with
  # that name opens the box's copy and is the default, unless another install already owns the name (then it wins
  # for now). OpenClaw instead rewrites a handler file of its own (link_alias's name): its alias takes over that file,
  # and the default stays on the exported launcher. An app without a scheme gets no alias.
  default="$box-$desktop.desktop"
  if [ -z "$scheme" ]; then :
  elif [ ! -e "$alias" ] || grep -q '^X-Dotfiles-Alias-Of=' "$alias" || box_handler "$alias"; then
    write_alias "$exported" "$alias"
    [ "$alias" != "$apps/$desktop.desktop" ] || default="${alias##*/}"
  elif [ "$alias" = "$apps/$desktop.desktop" ]; then
    echo "workstation-apps: $alias belongs to another install; $scheme:// links may open it until it is removed" >&2
  else
    echo "workstation-apps: $alias belongs to another install; left alone, and $scheme:// links open $default" >&2
  fi
  [ -z "$scheme" ] || on_host xdg-mime default "$default" "x-scheme-handler/$scheme" || true
  # distrobox-export's own refresh can fail silently; refresh the host's link-handler index here.
  on_host update-desktop-database "$apps" || true
  for s in $web; do
    [ -n "${s#*=}" ] || continue
    [ "$(on_host xdg-mime query default "x-scheme-handler/${s%%=*}" 2>/dev/null || true)" = "${s#*=}" ] ||
      on_host xdg-mime default "${s#*=}" "x-scheme-handler/${s%%=*}" || true
  done
  refresh_icon_cache
}

# installer: a vendor's official Linux installer into ~/.local (shared with the box), when missing. With
# installTarget = distrobox it runs in the box, where the app then runs too (installer_box).
installer_installed() { [ -x "$HOME/.local/bin/$1" ] || command -v "$1" >/dev/null 2>&1; }
installer_skip() { # prints why installer apps can't install here; nothing when they can
  [ "$os" = linux ] || { echo "the installer route is Linux only"; return 0; }
  if [ "$target" = distrobox ] && ! $in_box; then echo "installTarget is distrobox and this is the host; installer apps install and run in the box"; fi
}
installer_box() { # in the box only (installTarget = distrobox): what an installer app needs to run there
  [ "$target" = distrobox ] && $in_box || return 0
  case "$package" in herdr-app) herdr_box ;; esac
}

# Herdr desktop on Bazzite runs in the box, like the apt apps: its window is drawn on the host, and everything it starts
# runs in the box. hc starts its core and terminal holders as systemd user units whenever it finds
# $XDG_RUNTIME_DIR/systemd/private, and the box shares the host's /run/user/$UID, so a core Herdr started in the box
# would still run on the host. Its core is therefore ~/.local/libexec/herdr-box/herdr-core (chezmoi writes it), which
# gives hc a private runtime dir without that socket: hc then runs as plain processes in the box. Here: the launcher
# ~/.local/libexec/herdr-box/herdr-app exported to the host menu, the installer's host launcher made a hidden alias of
# it, and Herdr's `core` setting pointed at the wrapper. Herdr's own updater keeps both the app and hc current.
herdr_box_dir="$HOME/.local/libexec/herdr-box"
herdr_settings() { # Herdr desktop's settings.json (its home: $XDG_CONFIG_HOME/herdr-app, or ~/.config/herdr-app)
  local c="${XDG_CONFIG_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.config" ;; esac
  printf '%s/herdr-app/settings.json\n' "$c"
}
herdr_box() {
  local apps="$HOME/.local/share/applications" src="$HOME/.local/share/dotfiles/herdr-app.desktop" host settings
  host="$apps/herdr-app.desktop"
  mkdir -p "${src%/*}" "$apps" || return 1
  printf '[Desktop Entry]\nType=Application\nName=Herdr\nComment=Terminals and coding agents that keep running\nExec=%s\nIcon=herdr-app\nTerminal=false\nCategories=Development;\nStartupWMClass=herdr-app\n' \
    "$herdr_box_dir/herdr-app" > "$src.tmp" && mv "$src.tmp" "$src" || return 1
  export_app "$src" herdr-app || return 1
  # Herdr's installer writes herdr-app.desktop, which runs the app on the host. It becomes a hidden launcher for the
  # box's copy, so a dock favourite and the window's app id (herdr-app) open Herdr in the box too.
  if [ ! -e "$host" ] || grep -q '^X-Dotfiles-Alias-Of=' "$host" || grep -qx "Exec=$HOME/.local/bin/herdr-app" "$host"; then
    write_alias "$apps/$box-herdr-app.desktop" "$host" || return 1
    on_host update-desktop-database "$apps" || true
  else
    echo "workstation-apps: $host belongs to another install; it may still start Herdr on the host" >&2
  fi
  # Herdr writes settings.json itself (zoom, sounds), so only the `core` key is set.
  settings="$(herdr_settings)"
  command -v jq >/dev/null 2>&1 || { echo "workstation-apps: jq is needed to set Herdr's core in $settings" >&2; return 1; }
  mkdir -p "${settings%/*}" || return 1
  [ -s "$settings" ] || echo '{}' > "$settings" || return 1
  [ "$(jq -r '.core // empty' "$settings" 2>/dev/null)" != "$herdr_box_dir/herdr-core" ] || return 0
  if ! jq --arg core "$herdr_box_dir/herdr-core" '.core = $core' "$settings" > "$settings.tmp" 2>/dev/null; then
    rm -f "$settings.tmp"; echo "workstation-apps: $settings isn't valid JSON; Herdr's core setting is not changed" >&2; return 1
  fi
  mv "$settings.tmp" "$settings"
}
herdr_host_runs() { # Bazzite: what still runs Herdr on the host, as kind<TAB>target<TAB>action drift lines
  local proc="${DOTFILES_APPS_PROC:-/proc}" d pid a0 a1 kind apps="$HOME/.local/share/applications" settings core
  # Processes: the box shares the host's process table; a box process sees /run/.containerenv in its root.
  for d in "$proc"/[0-9]*; do
    # argv[0] and argv[1] only: a host distrobox-enter or podman client names the box's program later in its argv
    a0="" a1=""
    { IFS= read -r -d '' a0; IFS= read -r -d '' a1; } 2>/dev/null < "$d/cmdline" || true
    case "$a0" in
      herdr-app|*/herdr-app) kind=herdr-desktop ;;
      herdr-core|*/herdr-core) [ "$a1" = serve ] || continue; kind=herdr-core ;;
      *) continue ;;
    esac
    [ -O "$d" ] || continue
    [ ! -e "$d/root/run/.containerenv" ] || continue
    pid="${d##*/}"
    case "$kind" in
      herdr-desktop) printf 'app-host-run\therdr-desktop pid %s\t%s\n' "$pid" \
        "quit Herdr, then open \"Herdr (on $box)\" from the app menu (RUNBOOK §12)" ;;
      herdr-core) printf 'app-host-run\therdr-core pid %s\t%s\n' "$pid" \
        "on the host: ~/.local/bin/herdr-core server stop (its terminals are parked), then open Herdr from the app menu (RUNBOOK §12)" ;;
    esac
  done
  installer_installed herdr-app || return 0
  # The launchers and the core setting dotfiles apply in the box writes.
  if [ ! -f "$apps/$box-herdr-app.desktop" ] || { [ -f "$apps/herdr-app.desktop" ] && ! grep -q '^X-Dotfiles-Alias-Of=' "$apps/herdr-app.desktop"; }; then
    printf 'app-host-launch\therdr-desktop %s\t%s\n' "$apps/herdr-app.desktop" "dotfiles apply, in the box"
  fi
  settings="$(herdr_settings)"
  core="$(jq -r '.core // empty' "$settings" 2>/dev/null || true)"
  [ "$core" = "$herdr_box_dir/herdr-core" ] ||
    printf 'app-host-launch\therdr-desktop core %s\t%s\n' "${core:-unset}" "dotfiles apply, in the box (Herdr closed)"
}
run_installer() { # <url>
  local tmp rc
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/install.sh" "$1" && sh "$tmp/install.sh"
  rc=$?; rm -rf "$tmp"; return "$rc"
}

# tarball: a vendor's official Linux tarball, pinned by sha256, unpacked into ~/.local/opt/<package>
# (the shared home, so it survives a box rebuild). Its launcher calls the stable current link.
tarball_skip() { # prints why tarball apps can't install here; nothing when they can
  [ "$os" = linux ] || { echo "tarball apps are Linux only"; return 0; }
  if [ "$target" = distrobox ] && ! $in_box; then echo "installTarget is distrobox and this is the host; tarball apps install in the box"; fi
}
tarball_paths() { # sets sum url opt top from $vendor (tarball:<sha256>:<url>) and $package
  IFS=: read -r _ sum url <<<"$vendor"
  opt="$HOME/.local/opt/$package" top="${url##*/}"
  top="${top%.tar.*}"
}
tarball_installed() { tarball_paths; [ -x "$opt/$top/$package" ]; }
tarball_dir_version() { # <unpacked top dir> : its version, the first dotted number in its name (blender-5.3.0-linux-x64)
  grep -oE '[0-9]+(\.[0-9]+)+' <<<"$1" | head -n 1 || true
}
tarball_current() { # sets pin and have: the pinned version and the one the current link runs, when that isn't the pin
  local cur
  tarball_paths
  pin="$(tarball_dir_version "$top")" have=""
  [ -x "$opt/current/$package" ] || return 0
  cur="$(readlink "$opt/current" 2>/dev/null)" || return 0
  [ "$cur" = "$top" ] || have="$(tarball_dir_version "$cur")"
}
tarball_libs() { # the shared libraries $package's official build loads; apt installs the missing ones where it can
  local libs=() missing=() l
  case "$package" in blender) libs=(libxi6 libsm6 libxkbcommon0 libxrender1 libxxf86vm1 libxfixes3 libgl1) ;; esac
  [ "${#libs[@]}" -gt 0 ] && [ -z "$(apt_skip)" ] || return 0
  for l in "${libs[@]}"; do apt_installed "$l" || missing+=("$l"); done
  [ "${#missing[@]}" -gt 0 ] || return 0
  if ! root_ok; then root_defer "$(in_box_prefix)sudo apt-get install -y ${missing[*]}"; return 0; fi
  as_root apt-get install -y "${missing[@]}"
}
unpack_tarball() { # download and check the pinned tarball, then move it into place; a failure leaves none
  local tmp stage rc=0
  [ -n "$sum" ] && [ -n "$top" ] || { echo "workstation-apps: the $package row needs tarball:<sha256>:<url>" >&2; return 1; }
  tmp="$(mktemp -d)"
  if ! { mkdir -p "$opt" && stage="$(mktemp -d "$opt/.unpack.XXXXXX")"; }; then rm -rf "$tmp"; return 1; fi
  if fetch_verified "$url" 256 "$sum" "$tmp/${url##*/}" && tar -xf "$tmp/${url##*/}" -C "$stage" &&
    [ -x "$stage/$top/$package" ]; then
    rm -rf "${opt:?}/$top" && mv "$stage/$top" "$opt/$top" || rc=1
  else
    rc=1
  fi
  rm -rf "$tmp" "$stage"
  return "$rc"
}
tarball_launcher() { # current -> this version; <package>.desktop from the tarball's own entry, with full paths
  local own="$HOME/.local/share/applications/$package.desktop"
  [ -f "$opt/$top/$package.desktop" ] || { echo "workstation-apps: $top has no $package.desktop" >&2; return 1; }
  ln -sfn "$top" "$opt/current" &&
    sed -e "s|^Exec=[^ ]*|Exec=\"$opt/current/$package\"|" -e "s|^Icon=\(.*\)\$|Icon=$opt/current/\1.svg|" \
      -e '/^TryExec=/d' -e '/^X-Dotfiles-Tarball=/d' "$opt/$top/$package.desktop" > "$opt/$package.desktop.tmp" &&
    echo "X-Dotfiles-Tarball=$package" >> "$opt/$package.desktop.tmp" &&
    mv "$opt/$package.desktop.tmp" "$opt/$package.desktop" || return 1
  if $in_box; then export_app "$opt/$package.desktop" "$package"; return; fi
  # Natively, the launcher goes in the user's menu, unless another install already owns the name.
  if [ -e "$own" ] && ! grep -q '^X-Dotfiles-Tarball=' "$own"; then
    echo "workstation-apps: $own belongs to another install; left alone" >&2
  else
    mkdir -p "${own%/*}" && cp "$opt/$package.desktop" "$own" || return 1
    update-desktop-database "${own%/*}" >/dev/null 2>&1 || true
  fi
  refresh_icon_cache
}

# release: a vendor's official release archive holding one program, pinned by version and sha256, into
# ~/.local/bin (the shared home: on Bazzite the host and the box run the same copy). Only a missing copy is
# installed. One already there, older or newer (Herdr's own updater moves hc on), is left alone: replacing
# a running program is its vendor's job, so drift reports the difference instead.
release_paths() { # sets pin sum url from $vendor (release:<version>:<sha256>:<url>)
  IFS=: read -r _ pin sum url <<<"$vendor"
}
release_links() { # the extra names a release program gets in ~/.local/bin, when nothing else has them
  case "$package" in herdr-core) echo hc ;; esac
}
release_installed() { [ -x "$HOME/.local/bin/$package" ] || command -v "$package" >/dev/null 2>&1; }
release_version() { # the installed copy's version (the last word of <program> --version), or nothing
  local exe="$HOME/.local/bin/$package"
  [ -x "$exe" ] || exe="$(command -v "$package" 2>/dev/null)" || return 0
  "$exe" --version 2>/dev/null | awk 'NF { print $NF; exit }' || true
}
install_release() { # download and check the pinned archive, then put its program in place; a failure leaves none
  local tmp bin="$HOME/.local/bin" l rc=0
  [ -n "$pin" ] && [ -n "$sum" ] && [ -n "$url" ] || { echo "workstation-apps: the $package row needs release:<version>:<sha256>:<url>" >&2; return 1; }
  tmp="$(mktemp -d)"
  if fetch_verified "$url" 256 "$sum" "$tmp/${url##*/}" && tar -xzf "$tmp/${url##*/}" -C "$tmp" && [ -f "$tmp/$package" ] &&
    mkdir -p "$bin" && cp "$tmp/$package" "$bin/.$package.new" && chmod 755 "$bin/.$package.new"; then
    # Checked where it will run: a temp dir can be mounted noexec.
    if [ "$("$bin/.$package.new" --version 2>/dev/null | awk 'NF { print $NF; exit }')" = "$pin" ]; then
      mv -f "$bin/.$package.new" "$bin/$package" || rc=1
    else
      echo "workstation-apps: the downloaded $package doesn't run here as version $pin; not installing it" >&2; rc=1
    fi
  else
    rc=1
  fi
  rm -rf "$tmp" "$bin/.$package.new"
  [ "$rc" -eq 0 ] || return 1
  for l in $(release_links); do
    if [ -e "$bin/$l" ] || [ -L "$bin/$l" ] || command -v "$l" >/dev/null 2>&1; then
      [ "$(readlink "$bin/$l" 2>/dev/null)" = "$package" ] || echo "workstation-apps: another $l is already installed; $package is in $bin as $package only" >&2
    else
      ln -s "$package" "$bin/$l" || return 1
    fi
  done
}

# layered: packages layered onto the Bazzite host's image (rpm-ostree) from a vendor's COPR or repo file, with
# installTarget = distrobox only. dotfiles never layers anything: while a package is missing it prints the commands for
# you to run on the host (the repo file, rpm-ostree install, a reboot). Once it is layered, apply sets the settings
# dotfiles owns in its config file and, once its web UI login is set, enables its user service, from the host or the
# box (through distrobox-host-exec). A copy older than the row's minimum version is never configured or enabled.
# A package with a system service (layered_system) needs root for its service and group too, so those are part of the
# one command printed before the reboot, and apply only checks them afterwards.
layered_paths() { # sets copr (<owner>/<project>) and min, or repo_url, from $vendor (the catalog's header has both forms)
  copr="" min="" repo_url=""
  case "$vendor" in
    repo:*) repo_url="${vendor#repo:}" ;;
    *) IFS=: read -r _ copr min <<<"$vendor" ;;
  esac
}
layered_skip() { # prints why layered apps can't be managed here; nothing when they can
  [ "$os" = linux ] || { echo "layered apps are Linux only"; return 0; }
  [ "$target" = distrobox ] || { echo "$package is layered only on an image-based host with a box (installTarget = distrobox); install it yourself here"; return 0; }
  on_host sh -c 'command -v rpm-ostree' >/dev/null 2>&1 || echo "the host has no rpm-ostree"
}
layered_seen="" layered_have=""
layered_version() { # the host's installed version of $package's first name, or nothing when any of them is missing
  if [ "$layered_seen" != "$package" ]; then
    layered_seen="$package"
    # shellcheck disable=SC2086 # a layered row's package names are space-separated; rpm -q fails if one is missing
    layered_have="$(on_host rpm -q --qf '%{VERSION}\n' $package 2>/dev/null)" || layered_have=""
    layered_have="${layered_have%%$'\n'*}"
  fi
  printf '%s' "$layered_have"
}
at_least() { # <version> <minimum> : version sort puts the minimum first
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]
}
layered_commands() { # the commands that layer $package, for the host's Fedora release
  local rel owner="${copr%/*}" project="${copr#*/}"
  if [ -n "$repo_url" ]; then
    # One command for the whole setup, in one root shell: layering takes minutes, long enough for a second sudo to ask
    # for the password again. Every part of it is safe to run again.
    printf "    sudo sh -c 'curl -fsSL -o /etc/yum.repos.d/%s %s && rpm-ostree install --idempotent %s" "${repo_url##*/}" "$repo_url" "$package"
    ! layered_system || printf ' && %s && %s' "$(layered_group_step)" "$(layered_enable_step)"
    printf "'\n    systemctl reboot\n"
    return 0
  fi
  rel="$(on_host rpm -E %fedora 2>/dev/null)" || rel=""
  # shellcheck disable=SC2016 # printed for you to paste on the host, where it expands
  case "$rel" in '' | *[!0-9]*) rel='$(rpm -E %fedora)' ;; esac
  printf '    sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:%s:%s.repo https://copr.fedorainfracloud.org/coprs/%s/repo/fedora-%s/%s-%s-fedora-%s.repo\n' \
    "$owner" "$project" "$copr" "$rel" "$owner" "$project" "$rel"
  printf '    sudo rpm-ostree install %s\n    systemctl reboot\n' "$package"
}
layered_runbook() { # the RUNBOOK section with its first setup
  case "$package" in Sunshine) echo "RUNBOOK §14" ;; "docker-ce "*) echo "RUNBOOK §16" ;; esac
}
layered_service() { # the service a layered package ships
  case "$package" in
    Sunshine) echo app-dev.lizardbyte.app.Sunshine.service ;;
    "docker-ce "*) echo docker.service ;;
  esac
}
layered_system() { # its service is a system service, used through a group (layered_group); else a user service
  [ -n "$(layered_group)" ]
}
layered_group() { # the system group whose members may use the service
  case "$package" in "docker-ce "*) echo docker ;; esac
}
layered_group_step() { # the root shell's commands that add you, its sudo caller, to that group
  local g; g="$(layered_group)"
  # On an image-based host a package's group lands in /usr/lib/group, and usermod then exits 0 without adding anyone:
  # it edits /etc/group only. So the group goes there first, with the image's GID when it has one.
  # shellcheck disable=SC2016 # printed for you to paste on the host, where it expands
  printf '{ grep -q ^%s: /etc/group || getent group %s >> /etc/group || groupadd --system %s; } && usermod -aG %s "$SUDO_USER"' "$g" "$g" "$g" "$g"
}
layered_enable_step() { # the root shell's command that enables the service from the next boot
  # systemctl enable refuses a unit the running image doesn't have yet, so this makes the link it would make. It goes
  # after the install, because Docker's package resets its service to Fedora's default, disabled, as it installs.
  printf 'ln -sf /usr/lib/systemd/system/%s /etc/systemd/system/multi-user.target.wants/%s' "$(layered_service)" "$(layered_service)"
}
layered_member() { # you are in that group, whether or not this login has it yet
  local members
  members="$(on_host getent group "$(layered_group)" 2>/dev/null)" || return 1
  case ",${members##*:}," in *",$(id -un),"*) return 0 ;; esac
  return 1
}
layered_system_todo() { # drift kind<TAB>what is unset<TAB>the command for it, for each system step a layered package lacks
  local svc state
  svc="$(layered_service)"
  state="$(layered_enabled "$svc")"
  [ "$state" = enabled ] || printf 'app-service\t%s %s\tsudo systemctl enable --now %s\n' "$svc" "${state:-unknown}" "$svc"
  layered_member || printf 'app-config\t%s group unset\t%s\n' "$(layered_group)" "sudo sh -c '$(layered_group_step)'"
}
layered_conf() { # the config file dotfiles sets keys in (key = value lines the app's own UI also writes)
  case "$package" in Sunshine) echo "$HOME/.config/sunshine/sunshine.conf" ;; esac
}
layered_creds() { # the app's web UI login is set (Sunshine: a username and password hash in its credentials file)
  local f
  case "$package" in
    Sunshine)
      f="$HOME/.config/sunshine/sunshine_state.json"
      [ -f "$f" ] && grep -Eq '"username"[[:space:]]*:[[:space:]]*"[^"]' "$f" && grep -Eq '"password"[[:space:]]*:[[:space:]]*"[^"]' "$f" ;;
  esac
}
layered_creds_step() { # what to run on the host to set that login
  case "$package" in Sunshine) echo "sunshine --creds <username> <password>" ;; esac
}
layered_settings() { # the key<TAB>value pairs dotfiles owns in that file
  case "$package" in
    Sunshine) # KMS capture works unattended (no portal approval); NVENC on NVIDIA, at preset P4 (Sunshine's default is
      # the fastest, P1) with spatial AQ for quality; nothing opened past the LAN
      printf 'capture\tkms\n'
      [ ! -e "${DOTFILES_APPS_NVIDIA:-/proc/driver/nvidia/version}" ] || printf 'encoder\tnvenc\nnvenc_preset\t4\nnvenc_spatial_aq\tenabled\n'
      printf 'upnp\tdisabled\norigin_web_ui_allowed\tlan\n' ;;
  esac
}
conf_get() { # <file> <key> : the value of the last "key = value" line, or nothing
  [ -f "$1" ] || return 0
  awk -v k="$2" '{ line = $0; sub(/^[ \t]+/, "", line) } index(line, k) == 1 {
      rest = substr(line, length(k) + 1); if (rest !~ /^[ \t]*=/) next
      sub(/^[ \t]*=[ \t]*/, "", rest); sub(/[ \t\r]+$/, "", rest); v = rest } END { print v }' "$1"
}
conf_set() { # <file> <key> <value> : one "key = value" line in place of any others; other lines are kept
  awk -v k="$2" -v v="$3" '{ line = $0; sub(/^[ \t]+/, "", line) }
      index(line, k) == 1 && substr(line, length(k) + 1) ~ /^[ \t]*=/ { if (!done) print k " = " v; done = 1; next }
      { print } END { if (!done) print k " = " v }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}
# Sunshine's app list (apps.json): exactly Desktop and Steam Big Picture. The prep command of
# both switches the display to the client's resolution for the stream and back after it
# (sunshine-display, in ~/.local/libexec/dotfiles); it runs before Steam opens, so Big Picture sizes itself to the new mode.
# The env block and the rest of the Steam entry are kept from the file, or Sunshine's defaults.
layered_apps_file() {
  case "$package" in Sunshine) echo "$HOME/.config/sunshine/apps.json" ;; esac
}
layered_apps_want() { # the apps.json dotfiles wants, from the current one; fails without jq or on a broken file
  local f cur='{}'
  f="$(layered_apps_file)"
  command -v jq >/dev/null 2>&1 || return 1
  if [ -s "$f" ]; then cur="$(jq -c . "$f" 2>/dev/null)" || return 1; fi
  jq -n --argjson cur "$cur" --arg tool "$HOME/.local/libexec/dotfiles/sunshine-display" '
    {do: ($tool + " match"), undo: ($tool + " restore")} as $match | {
    env: ($cur.env // {PATH: "$(PATH):$(HOME)/.local/bin"}),
    apps: [
      {name: "Desktop", "image-path": "desktop.png", "prep-cmd": [$match]},
      ((($cur.apps // []) | map(select(.name? == "Steam Big Picture")) | first)
        // {name: "Steam Big Picture", detached: ["setsid steam steam://open/bigpicture"],
            "prep-cmd": [{do: "", undo: "setsid steam steam://close/bigpicture"}], "image-path": "steam.png"}
        | .["prep-cmd"] = [$match] + ((.["prep-cmd"] // []) | map(select(. != $match))))
    ] } + ($cur | del(.env, .apps))'
}
layered_apps_drifted() { # prints why apps.json differs from what dotfiles wants; nothing when it matches
  local f want
  f="$(layered_apps_file)"
  [ -n "$f" ] || return 0
  [ -f "$f" ] || { echo "unset"; return 0; }
  want="$(layered_apps_want)" || { echo "unreadable"; return 0; }
  [ "$(jq -S . "$f" 2>/dev/null)" = "$(jq -S . <<<"$want")" ] || echo "changed"
}
layered_apps_configure() { # <id> : write apps.json when it differs; prints the change
  local f want
  f="$(layered_apps_file)"
  [ -n "$(layered_apps_drifted)" ] || return 0
  command -v jq >/dev/null 2>&1 || { echo "workstation-apps: jq is needed to set Sunshine's apps in $f" >&2; return 1; }
  want="$(layered_apps_want)" || { echo "workstation-apps: $f isn't valid JSON; fix or remove it" >&2; return 1; }
  mkdir -p "${f%/*}" && printf '%s\n' "$want" > "$f.tmp" && mv "$f.tmp" "$f" || return 1
  echo "workstation-apps: $1: apps Desktop and Steam Big Picture in $f"
}
layered_drifted() { # key<TAB>found<TAB>wanted for each owned setting that differs
  local conf k v have
  conf="$(layered_conf)"
  [ -n "$conf" ] || return 0
  while IFS=$'\t' read -r k v; do
    [ -n "$k" ] || continue
    have="$(conf_get "$conf" "$k")"
    [ "$have" = "$v" ] || printf '%s\t%s\t%s\n' "$k" "${have:-unset}" "$v"
  done <<<"$(layered_settings)"
}
layered_configure() { # <id> : set the owned settings; prints each change
  local conf k v
  conf="$(layered_conf)"
  [ -n "$conf" ] || return 0
  while IFS=$'\t' read -r k _ v; do
    [ -n "$k" ] || continue
    mkdir -p "${conf%/*}" && { [ -f "$conf" ] || : > "$conf"; } && conf_set "$conf" "$k" "$v" || return 1
    echo "workstation-apps: $1: $k = $v in $conf"
  done <<<"$(layered_drifted)"
}
layered_enabled() { # the service's state (enabled, disabled, not-found...)
  if layered_system; then on_host systemctl is-enabled "$1" 2>/dev/null || true
  else on_host systemctl --user is-enabled "$1" 2>/dev/null || true; fi
}
layered_others() { # kind<TAB>where for other installs of the same app on the host
  case "$package" in
    Sunshine) # Bazzite's ujust setup-sunshine installs the Flatpak or Homebrew's sunshine
      ! on_host flatpak info dev.lizardbyte.app.Sunshine >/dev/null 2>&1 || printf 'flatpak\tdev.lizardbyte.app.Sunshine\n'
      [ ! -e "$HOME/.config/systemd/user/homebrew.sunshine.service" ] || printf 'homebrew\t%s\n' "$HOME/.config/systemd/user/homebrew.sunshine.service" ;;
  esac
}
layered_others_action() { # <kind> : how to remove that copy
  case "$1" in
    flatpak|homebrew) echo "on the host: ujust setup-sunshine uninstall (RUNBOOK §14)" ;;
  esac
}
layered_drift() { # <id> : a selected layered app that is missing, too old, not set up, or beside another copy
  local id="$1" have svc state k o v
  layered_paths
  have="$(layered_version)"
  while IFS=$'\t' read -r k o; do
    [ -z "$k" ] || printf 'app-vendor\t%s %s %s\t%s\n' "$id" "$k" "$o" "$(layered_others_action "$k")"
  done <<<"$(layered_others)"
  if [ -z "$have" ]; then
    printf 'app-missing\t%s\t%s\n' "$id" "dotfiles apps install $id prints the rpm-ostree commands to run on the host ($(layered_runbook))"
    return 0
  fi
  if layered_system; then
    while IFS=$'\t' read -r k o v; do
      [ -z "$k" ] || printf '%s\t%s %s\ton the host: %s (%s)\n' "$k" "$id" "$o" "$v" "$(layered_runbook)"
    done <<<"$(layered_system_todo)"
    return 0
  fi
  if ! at_least "$have" "$min"; then
    printf 'app-version\t%s %s\t%s\n' "$id" "$have" \
      "older than $min, the minimum with its security fixes: on the host, sudo rpm-ostree upgrade, then systemctl reboot"
    return 0
  fi
  if layered_creds; then
    svc="$(layered_service)"
    state="$(layered_enabled "$svc")"
    [ "$state" = enabled ] || printf 'app-service\t%s %s %s\t%s\n' "$id" "$svc" "${state:-unknown}" "dotfiles apply enables it"
  else
    printf 'app-config\t%s %s credentials unset\t%s\n' "$id" "$package" "on the host: $(layered_creds_step), then dotfiles apply (RUNBOOK §14)"
  fi
  while IFS=$'\t' read -r k o v; do
    [ -z "$k" ] || printf 'app-config\t%s %s=%s\t%s\n' "$id" "$k" "$o" "dotfiles apply sets $k = $v in $(layered_conf)"
  done <<<"$(layered_drifted)"
  o="$(layered_apps_drifted)"
  [ -z "$o" ] || printf 'app-config\t%s apps.json %s\t%s\n' "$id" "$o" "dotfiles apply sets its apps in $(layered_apps_file)"
}
install_layered() { # <id> : 0 layered and set up, 3 left for you, 1 failed
  local id="$1" have svc state changes k o v
  layered_paths
  have="$(layered_version)"
  while IFS=$'\t' read -r k o; do
    [ -n "$k" ] || continue
    say "$id" "also installed: $k $o; $(layered_others_action "$k")"
  done <<<"$(layered_others)"
  if [ -z "$have" ]; then
    say "$id" "not layered on the host. dotfiles never layers packages; on the host, run:"
    layered_commands
    [ "$cmd" = preview ] || echo "    then run dotfiles apply again ($(layered_runbook))"
    return 3
  fi
  if layered_system; then
    changes="$(layered_system_todo)"
    if [ -n "$changes" ]; then
      while IFS=$'\t' read -r _ o v; do
        say "$id" "layered, but $o. On the host, run:"
        printf '    %s\n' "$v"
      done <<<"$changes"
      # A login keeps the groups it started with.
      case "$changes" in *app-config*) echo "    then log out and back in, so your login has the group" ;; esac
      return 3
    fi
    say "$id" "installed (layered ${package%% *} $have; $(layered_service) enabled, you are in the $(layered_group) group)"
    return 0
  fi
  if ! at_least "$have" "$min"; then
    say "$id" "$package $have is older than $min, the minimum with its security fixes, so dotfiles leaves its settings and service as they are. On the host: sudo rpm-ostree upgrade, then systemctl reboot"
    return 3
  fi
  svc="$(layered_service)"
  if [ "$cmd" = preview ]; then
    while IFS=$'\t' read -r k o v; do
      [ -z "$k" ] || say "$id" "$k is ${o}; apply sets $k = $v"
    done <<<"$(layered_drifted)"
    o="$(layered_apps_drifted)"
    [ -z "$o" ] || say "$id" "apps.json is ${o}; apply sets Desktop and Steam Big Picture"
    if ! layered_creds; then
      say "$id" "its web UI login isn't set, so apply leaves $svc as it is. On the host, run $(layered_creds_step), then dotfiles apply (RUNBOOK §14)"
      return 3
    fi
    state="$(layered_enabled "$svc")"
    [ "$state" = enabled ] || say "$id" "$svc is ${state:-unknown}; apply enables it"
    say "$id" "installed (layered $package $have)"; return 0
  fi
  changes="$(layered_configure "$id")" || { say "$id" "failed: setting $package's config in $(layered_conf)" >&2; return 1; }
  o="$(layered_apps_configure "$id")" || { say "$id" "failed: setting $package's apps in $(layered_apps_file)" >&2; return 1; }
  changes="$changes${changes:+${o:+$'\n'}}$o"
  [ -z "$changes" ] || echo "$changes"
  if ! layered_creds; then
    say "$id" "its web UI login isn't set, so apply leaves $svc as it is. On the host, run $(layered_creds_step), then dotfiles apply (RUNBOOK §14)"
    return 3
  fi
  state="$(layered_enabled "$svc")"
  if [ "$state" != enabled ]; then
    [ "$cmd" != apply ] || echo "workstation-apps: $id: systemctl --user enable --now $svc"
    on_host systemctl --user enable --now "$svc" || { say "$id" "failed: systemctl --user enable --now $svc" >&2; return 1; }
  elif [ -n "$changes" ] && on_host systemctl --user -q is-active "$svc" 2>/dev/null; then
    # Restarting would end a stream in progress, so the running copy keeps its settings until you restart it.
    echo "workstation-apps: $id: $package reads its config at start; when no one is streaming, on the host: systemctl --user restart $svc"
  fi
  say "$id" "installed (layered $package $have; $svc enabled)"
}

resolve() { # <path> : follow symlinks with plain readlink (no -f on older macOS)
  local p="$1" l d n=0
  while [ -L "$p" ] && [ "$n" -lt 20 ]; do
    l="$(readlink "$p")"
    case "$l" in /*) p="$l" ;; *) p="$(dirname "$p")/$l" ;; esac
    n=$((n + 1))
  done
  if d="$(cd -P "$(dirname "$p")" 2>/dev/null && pwd)"; then p="$d/${p##*/}"; fi
  printf '%s\n' "$p"
}
copies() { # <id> : vendor copies of its Homebrew-routed app, as kind<TAB>path<TAB>extra lines
  local kind name extra p seen=""
  fields "$1"
  case "$method" in formula|cask) ;; *) return 0 ;; esac
  IFS=: read -r kind name extra <<<"$vendor"
  case "$kind" in
    bin)
      for p in $(type -a -p "$name" 2>/dev/null) "$HOME/.local/bin/$name"; do
        [ -e "$p" ] || [ -L "$p" ] || continue
        case " $seen " in *" $p "*) continue ;; esac
        seen="$seen $p"
        under_brew "$p" && continue
        printf 'bin\t%s\t%s\n' "$p" "$extra"
      done ;;
    app)
      [ "$os" = darwin ] && [ -d "$apps_dir/$name" ] || return 0
      brew_installed "$method" "$package" && return 0
      printf 'app\t%s\t\n' "$apps_dir/$name" ;;
  esac
}
npm_package() { # <resolved path> : the global npm package that owns it, if any
  local rest="${1##*/node_modules/}" first
  [ "$rest" != "$1" ] || return 0
  first="${rest%%/*}"
  case "$first" in @*) rest="${rest#*/}"; printf '%s/%s\n' "$first" "${rest%%/*}" ;; *) printf '%s\n' "$first" ;; esac
}
owner() { # <path> : sets pkg and npm_prefix; npm_prefix only for an npm global (<prefix>/lib/node_modules)
  local real
  real="$(resolve "$1")"; pkg="$(npm_package "$real")"; npm_prefix=""
  case "$real" in */lib/node_modules/*) npm_prefix="${real%%/lib/node_modules/*}" ;; esac
}
describe() { # kind path extra : one readable line for a vendor copy
  local pkg npm_prefix
  case "$1" in
    app) echo "$2 (app bundle Homebrew doesn't manage)" ;;
    bin)
      owner "$2"
      if [ -n "$npm_prefix" ]; then echo "$2 (global npm package $pkg)"
      elif [ -n "$pkg" ]; then echo "$2 (global package $pkg from another package manager, such as bun or yarn)"
      else echo "$2 (vendor installer)"; fi ;;
  esac
}

saved=false
if [ "${1:-}" = --saved ]; then saved=true; shift; fi
case "$cmd" in apply|drift) saved=true ;; esac
picked=()
check_ids() { # validate before anything installs; with --saved, retired IDs warn and are skipped
  local id
  for id in "$@"; do
    if known "$id"; then picked+=("$id"); continue; fi
    $saved || { echo "workstation-apps: unknown app: $id (try dotfiles apps list)" >&2; exit 2; }
    [ "$cmd" = drift ] && continue
    echo "workstation-apps: $id is no longer in the catalog; skipped. Remove it from the selection with: dotfiles apps disable $id" >&2
  done
}

said=""
say() { # <id> <status> : apply prints one line per status, and nothing for an app already installed
  if [ "$cmd" = apply ]; then
    case "$2" in installed*) ;; *) echo "workstation-apps: $1: $2" ;; esac
    return 0
  fi
  if [ "$said" != "$1" ]; then
    local pkg="${package#-}"
    said="$1"
    printf '%s [%s/%s]: %s%s%s — %s\n  %s\n' "$1" "$os" "$arch" "${method:-none}" "${pkg:+ $pkg}" "$(tag)" "$note" "$source"
  fi
  printf '  %s\n' "$2"
}
install_one() { # <id> : 0 installed or present, 3 left for you, 1 failed
  local id="$1" c p x found="" have="" pin=""
  fields "$id"
  case "$method" in
    manual) say "$id" "manual: not automated here"; return 3 ;;
    formula|cask)
      if ! brew_here; then
        say "$id" "skipped: installTarget is distrobox and this is the host; Homebrew apps install in the box"; return 3
      fi
      command -v brew >/dev/null 2>&1 || { say "$id" "skipped: Homebrew not found"; return 3; }
      if brew_installed "$method" "$package"; then say "$id" "installed (Homebrew)"; return 0; fi
      found="$(copies "$id")"
      if [ -n "$found" ]; then
        while IFS=$'\t' read -r c p x; do say "$id" "found $(describe "$c" "$p" "$x")"; done <<<"$found"
        say "$id" "skipped so there is one copy: dotfiles apps vendor remove $id, then install again"
        return 3
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed"; return 0; }
      [ "$cmd" != apply ] || echo "workstation-apps: $id: brew install --$method $package"
      brew install "--$method" "$package" || { say "$id" "failed: brew install --$method $package" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed (Homebrew)" ;;
    apt)
      # Before apt_skip: the box shares the home folder, so the host can put the font there too.
      if core_openclaw && [ "$cmd" != preview ]; then
        emoji_font || { say "$id" "failed: the emoji font" >&2; return 1; }
      fi
      local why; why="$(apt_skip)"
      [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
      # Before the installed fast path, so a broken pin shows up on a machine that already has the package.
      if deb_form && ! deb_paths; then say "$id" "failed: its ;deb: pin is not valid" >&2; return 1; fi
      if apt_installed "$package"; then
        [ "$cmd" = preview ] || export_vendor || { say "$id" "failed: exporting $package to the host menu" >&2; return 1; }
        if apt_outdated; then say "$id" "installed (apt $have, older than the pinned $pin: $(apt_upgrade))"
        else say "$id" "installed (apt)"; fi
        return 0
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (apt$($in_box && echo ' in the box, exported to the host menu'))"; return 0; }
      if ! root_ok; then
        root_defer "$(in_box_prefix)dotfiles apps install $id"
        say "$id" "skipped: apt install $package needs root"; return 3
      fi
      [ "$cmd" != apply ] || echo "workstation-apps: $id: apt install $package"
      apt_recipe "$package" || { say "$id" "failed: apt install $package" >&2; return 1; }
      export_vendor || { say "$id" "failed: exporting $package to the host menu" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed (apt)" ;;
    tarball)
      local why; why="$(tarball_skip)"
      [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
      if tarball_installed; then
        [ "$cmd" = preview ] || tarball_libs || { say "$id" "failed: apt install of $package's libraries" >&2; return 1; }
        [ "$cmd" = preview ] || tarball_launcher || { say "$id" "failed: the $package launcher" >&2; return 1; }
        say "$id" "installed (official tarball)"; return 0
      fi
      tarball_current
      if [ -n "$have" ] && [ -n "$pin" ] && ! at_least "$pin" "$have"; then
        say "$id" "installed (official tarball $have, newer than the pinned $pin, so it is left as it is)"; return 0
      fi
      if [ -n "$have" ] && [ -n "$pin" ]; then
        [ "$cmd" != preview ] || { say "$id" "installed (official tarball $have, older than the pinned $pin: dotfiles apps install $id)"; return 0; }
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (official tarball $url$($in_box && echo ', in the box, exported to the host menu'))"; return 0; }
      [ "$cmd" != apply ] || echo "workstation-apps: $id: downloading $url (sha256 checked)"
      unpack_tarball || { say "$id" "failed: $url" >&2; return 1; }
      tarball_libs || { say "$id" "failed: apt install of $package's libraries" >&2; return 1; }
      tarball_launcher || { say "$id" "failed: the $package launcher" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed (official tarball)" ;;
    release)
      [ "$os" = linux ] || { say "$id" "skipped: the release route is Linux only"; return 3; }
      release_paths
      if release_installed; then
        local have; have="$(release_version)"
        x="$(outdated "$id")"
        if [ "$have" = "$pin" ]; then say "$id" "installed ($package $have, the pinned release)"
        elif [ -n "$x" ]; then say "$id" "installed ($package $have, ${x##*$'\t'})"
        else say "$id" "installed ($package ${have:-of unknown version}; the catalog pins $pin, so it is left as it is)"; fi
        return 0
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (pinned release $pin, $url, sha256 checked)"; return 0; }
      [ "$cmd" != apply ] || echo "workstation-apps: $id: downloading $url (sha256 checked)"
      install_release || { say "$id" "failed: $url" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed ($package $pin, the pinned release)" ;;
    installer)
      local why; why="$(installer_skip)"
      [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
      if installer_installed "$package"; then
        [ "$cmd" = preview ] || installer_box || { say "$id" "failed: setting $package up to run in the box" >&2; return 1; }
        say "$id" "installed (vendor installer; it updates itself)"; return 0
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (runs ${vendor#installer:}$($in_box && [ "$target" = distrobox ] && echo ', in the box, exported to the host menu'))"; return 0; }
      echo "workstation-apps: $id: running the vendor's installer ${vendor#installer:}"
      run_installer "${vendor#installer:}" || { say "$id" "failed: ${vendor#installer:}" >&2; return 1; }
      refresh_icon_cache
      installer_installed "$package" || { say "$id" "failed: the installer left no $package" >&2; return 1; }
      installer_box || { say "$id" "failed: setting $package up to run in the box" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed (vendor installer; it updates itself)" ;;
    layered)
      local why; why="$(layered_skip)"
      [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
      install_layered "$id" || return $? ;;
    "") say "$id" "no route for $os/$arch"; return 3 ;;
    *) say "$id" "unknown method in the catalog: $method" >&2; return 1 ;;
  esac
}

run_installs() {
  local id rc pending=0 failed=0
  [ "${#picked[@]}" -gt 0 ] || { [ "$cmd" = apply ] || echo "workstation-apps: none selected"; return 0; }
  # One line per apply, whatever OpenClaw step then runs; core's openclaw row is the one that is deprecated, an
  # extension's <extension>/openclaw row is not.
  if [ "$cmd" = apply ]; then
    for id in "${picked[@]}"; do
      [ "$id" != openclaw ] || echo "openclaw: deprecated; core v2.0.0 drops the app row, the dotfiles openclaw command and lib/openclaw*.sh. Carry them in an extension instead (docs/workstation-apps.md#openclaw-is-deprecated)" >&2
    done
  fi
  for id in "${picked[@]}"; do
    rc=0; install_one "$id" || rc=$?
    case "$rc" in 0) ;; 3) pending=1 ;; *) failed=1 ;; esac
  done
  [ "$pending" -eq 0 ] || [ "$cmd" = apply ] || echo "workstation-apps: some apps are left for you (above); see docs/workstation-apps.md."
  [ "$failed" -eq 0 ] || return 1
  [ "$pending" -eq 0 ] || [ "$cmd" != install ] || return 3
  return 0
}

tarball_other() { # an unpacked $package that the current link runs at another version than the pin
  local have pin
  tarball_current
  [ -n "$have" ]
}
outdated() { # <id> : the app-outdated line when the installed app is older than the version the catalog pins.
  # Pins: an apt package installed from a pinned .deb (apt_pin), a tarball (its URL's version) and a release.
  # Homebrew rows, apt packages from a vendor's repository and installer apps pin nothing, and a layered app's
  # minimum is app-version (layered_drift). A copy newer than its pin is not outdated.
  local have pin exe
  case "$method" in
    apt)
      apt_outdated || return 0
      printf 'app-outdated\t%s %s\t%s\n' "$1" "$have" "older than the pinned $pin: $(apt_upgrade)" ;;
    tarball)
      tarball_current
      [ -n "$have" ] && [ -n "$pin" ] && ! at_least "$have" "$pin" || return 0
      printf 'app-outdated\t%s %s\t%s\n' "$1" "$have" "older than the pinned $pin: dotfiles apps install $1" ;;
    release)
      release_paths; have="$(release_version)"
      [ -n "$have" ] && [ -n "$pin" ] && ! at_least "$have" "$pin" || return 0
      exe="$HOME/.local/bin/$package"
      if [ -x "$exe" ]; then
        printf 'app-outdated\t%s %s\t%s\n' "$1" "$have" \
          "older than the pinned $pin: bring it to $pin with the vendor's own updater, or rm ~/.local/bin/$package, then dotfiles apps install $1"
      else
        printf 'app-outdated\t%s %s\t%s\n' "$1" "$have" "older than the pinned $pin: bring it to $pin with the vendor's own updater"
      fi ;;
  esac
}
same_package() { # <id> : it and every other catalog id that installs the same package by the same method here, in catalog order
  local me="$1" m="$method" p="$package" o
  for o in $(ids); do
    if [ "$o" = "$me" ]; then echo "$o"; continue; fi
    [ -n "$m" ] || continue
    fields "$o"
    if [ "$method" = "$m" ] && [ "$package" = "$p" ]; then echo "$o"; fi
  done
  return 0
}
drift() { # selected IDs : what differs from the selection, for apps routed on this machine
  # Rows that install one package (core's openclaw and an extension's <extension>/openclaw) are one app: the first
  # selected row of the group, or its first row when none is selected, reports the package's state once.
  local id x o group sel reporter
  for id in "$@"; do
    known "$id" || printf 'app-retired\t%s\t%s\n' "$id" "dotfiles apps disable $id"
  done
  for id in $(ids); do
    fields "$id"
    group=(); sel=()
    while IFS= read -r o; do group+=("$o"); done < <(same_package "$id")
    for o in "${group[@]}"; do
      for x in "$@"; do [ "$x" != "$o" ] || sel+=("$o"); done
    done
    reporter="${sel[0]:-${group[0]}}"
    [ "$id" = "$reporter" ] || continue
    [ "${#sel[@]}" -lt 2 ] || printf 'app-shared\t%s\t%s\n' "${sel[*]}" \
      "these rows install $package: dotfiles apps disable ${sel[${#sel[@]}-1]} (or ${sel[0]})"
    local on=false have=false
    [ "${#sel[@]}" -eq 0 ] || on=true
    if [ "$method" = apt ] && [ "$target" = distrobox ]; then box_app_drift "$id" "$on"; fi
    case "$method" in
      formula|cask)
        if ! brew_here || ! command -v brew >/dev/null 2>&1; then continue; fi
        ! brew_installed "$method" "$package" || have=true ;;
      apt)
        [ -z "$(apt_skip)" ] || continue
        if $on && deb_form && ! deb_paths 2>/dev/null; then
          printf 'app-version\t%s pin\t%s\n' "$id" "the row's ;deb:<version>:<sha256>:<url> pin is not valid: fix it in the extension's catalog; nothing installs from it until then"
          continue # no install can work until the pin is fixed, so no app-missing row either
        fi
        ! apt_installed "$package" || have=true ;;
      tarball)
        [ -z "$(tarball_skip)" ] || continue
        ! { tarball_installed || tarball_other; } || have=true ;;
      installer)
        [ "$os" = linux ] || continue
        ! installer_installed "$package" || have=true ;;
      release)
        [ "$os" = linux ] || continue
        ! release_installed || have=true ;;
      layered)
        [ -z "$(layered_skip)" ] || continue
        [ -z "$(layered_version)" ] || have=true ;;
      *) continue ;;
    esac
    if $on && [ "$method" = layered ]; then layered_drift "$id"
    elif $on && ! $have; then printf 'app-missing\t%s\t%s\n' "$id" "dotfiles apps install $id"; fi
    if $on && $have; then x="$(outdated "$id")"; [ -z "$x" ] || printf '%s\n' "$x"; fi
    if $on && $have && [ "$method" = release ] && [ -z "$x" ]; then
      release_paths; x="$(release_version)"
      [ "$x" = "$pin" ] || printf 'app-version\t%s %s\t%s\n' "$id" "${x:-unknown}" \
        "the catalog pins $pin: move the pin in lib/workstation-apps.tsv, or put $pin in place with the vendor's own updater"
    fi
    if ! $on && $have; then printf 'app-unselected\t%s\t%s\n' "$id" "dotfiles apps enable $id (or /codify)"; fi
    if $on && [ "$method" = installer ] && [ "$package" = herdr-app ] && [ "$target" = distrobox ]; then herdr_host_runs; fi
    copies "$id" | while IFS=$'\t' read -r _ p _; do
      if $on; then printf 'app-vendor\t%s %s\t%s\n' "$id" "$p" "dotfiles apps vendor remove $id"
      else printf 'app-unselected-vendor\t%s %s\t%s\n' "$id" "$p" "dotfiles apps enable $id, then dotfiles apps vendor remove $id"; fi
    done
  done
}

vendor_list() {
  local id any=false c p x
  for id in "$@"; do
    while IFS=$'\t' read -r c p x; do
      [ -n "$c" ] || continue
      any=true; echo "$id: $(describe "$c" "$p" "$x")"
    done <<<"$(copies "$id")"
  done
  if $any; then echo "Homebrew can own these after: dotfiles apps vendor remove <app>..."; else echo "workstation-apps: no copies outside Homebrew found"; fi
}

vendor_remove() { # confirmed, never automatic; settings, sign-ins and app data are kept
  local id c p x pkg npm_prefix plan=() kept=() reply i
  [ "$#" -gt 0 ] || { echo "workstation-apps: name the apps: dotfiles apps vendor remove <app>..." >&2; exit 2; }
  for id in "$@"; do
    while IFS=$'\t' read -r c p x; do
      [ -n "$c" ] || continue
      case "$c" in
        app) plan+=("trash|$p") ;;
        bin)
          owner "$p"
          if [ -n "$npm_prefix" ]; then plan+=("npm|$npm_prefix|$pkg")
          elif [ -n "$pkg" ]; then kept+=("$p (global package $pkg): uninstall it with the package manager that installed it")
          else
            plan+=("rm|$p")
            # shellcheck disable=SC2088 # the catalog writes ~ literally; expanded here only
            case "$x" in "~/"?*) [ ! -e "$HOME/${x#\~/}" ] || plan+=("rmdir|$HOME/${x#\~/}") ;; esac
          fi ;;
      esac
    done <<<"$(copies "$id")"
  done
  if [ "${#kept[@]}" -gt 0 ]; then
    echo "workstation-apps: not removed here:"
    for i in "${kept[@]}"; do echo "  $i"; done
  fi
  if [ "${#plan[@]}" -eq 0 ]; then
    [ "${#kept[@]}" -eq 0 ] || return 1
    echo "workstation-apps: no copies outside Homebrew found for: $*"; return 0
  fi
  echo "workstation-apps: this removes (settings, sign-ins and app data stay):"
  for i in "${plan[@]}"; do
    case "${i%%|*}" in
      trash) echo "  move ${i#*|} to ~/.Trash" ;;
      npm) x="${i#*|}"; echo "  npm uninstall -g --prefix ${x%%|*} ${x#*|}" ;;
      rm) echo "  rm ${i#*|}" ;;
      rmdir) echo "  rm -r ${i#*|} (the installer's versions)" ;;
    esac
  done
  printf 'Remove them? [y/N] '
  read -r reply || reply=""
  case "$reply" in y|Y|yes|YES) ;; *) echo "workstation-apps: nothing removed"; return 1 ;; esac
  for i in "${plan[@]}"; do
    case "${i%%|*}" in
      trash) mkdir -p "$HOME/.Trash"; mv "${i#*|}" "$HOME/.Trash/" ;;
      npm) x="${i#*|}"; npm uninstall -g --prefix "${x%%|*}" "${x#*|}" ;;
      rm) rm -f "${i#*|}" ;;
      rmdir) rm -rf "${i#*|}" ;;
    esac
  done
  [ "${#kept[@]}" -eq 0 ] || { echo "workstation-apps: removed the rest; uninstall the copies above, then: dotfiles apps install $*"; return 1; }
  echo "workstation-apps: removed. Next: dotfiles apps install $*"
}
warm() { # fill the Homebrew caches here, not in the subshells that call copies
  brew_here && command -v brew >/dev/null 2>&1 || return 0
  under_brew / || true
  brew_installed - - || true
}

case "$cmd" in
  ids) ids ;;
  routes) # id<TAB>method<TAB>package<TAB>label for this OS and arch
    for id in $(ids); do fields "$id"; printf '%s\t%s\t%s\t%s\n' "$id" "${method:-none}" "$package" "$label"; done ;;
  preview|install|apply)
    check_ids "$@"; warm
    rc=0; run_installs || rc=$?
    cli_upgrade_job || true
    exit "$rc" ;;
  drift)
    check_ids "$@"; warm
    drift "$@"
    cli_upgrade_drift ;;
  vendor)
    if [ "${1:-}" = remove ]; then
      shift; check_ids "$@"; warm; vendor_remove ${picked[@]+"${picked[@]}"}
    else
      # shellcheck disable=SC2046 # catalog IDs are [a-z0-9-], an extension's prefixed <extension>/
      [ "$#" -gt 0 ] || set -- $(ids)
      check_ids "$@"; warm; vendor_list ${picked[@]+"${picked[@]}"}
    fi ;;
  *) echo "workstation-apps: use ids, routes, preview, install, apply, drift or vendor" >&2; exit 2 ;;
esac
