#!/usr/bin/env bash
# Workstation app catalog (lib/workstation-apps.tsv): preview, install, drift and vendor copies.
# Usage: workstation-apps.sh ids | routes
#        workstation-apps.sh preview|install [--saved] [app...]
#        workstation-apps.sh apply [app...]      the chezmoi apply step for the saved selection
#        workstation-apps.sh upgrade [--saved] [app...]  an app installed from its vendor's latest release, to the latest
#                                                         (a tarball or release row's pin: to that pin)
#        workstation-apps.sh drift [app...]      kind<TAB>target<TAB>action lines for bin/drift
#        workstation-apps.sh vendor [app...] | vendor remove <app>...
# Routes: formula and cask install with Homebrew (inside the box when installTarget = distrobox).
# apt installs a vendor's Ubuntu package (inside the box on Bazzite, where distrobox-export then
# puts it in the host menu; natively on an apt-based host). installer runs a vendor's official
# Linux installer into ~/.local when the app is missing (in the box on Bazzite: Herdr desktop runs there, its
# launcher exported to the host menu and its core kept in the box). tarball unpacks a vendor's official Linux
# tarball, its latest release (or a row's pin) checked against the vendor's sha256, into ~/.local/opt/<package>
# (in the box on Bazzite, where distrobox-export puts its launcher in the host menu). release puts the one program
# in a vendor's official release archive, its latest (or a row's pin) checked the same way, into ~/.local/bin when
# it is missing (the shared home, so on Bazzite the host and the box run the same copy). layered is a package layered onto the Bazzite
# host's image (rpm-ostree) from a vendor's COPR: dotfiles never layers it, it prints the commands for you to run
# on the host, and once it is layered apply keeps its settings and user service. manual is never automated.
# On Bazzite every app but the layered one installs in the box. An app whose vendor would run its background part
# as a systemd user service runs it from an XDG autostart entry inside the box instead (OpenClaw's gateway), because
# the box's systemctl --user reaches the host's user manager and would run it on the host.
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
  method="" package="" vendor="" label="" source="" note=""
  [ -n "$record" ] || return 0
  IFS='|' read -r _ _ method package vendor label source note <<<"$record"
  return 0
}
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
apt_version() { # <package> : the installed upstream version (no epoch, no Debian revision), or nothing
  local v
  v="$(dpkg-query -W -f='${Version}' "$1" 2>/dev/null)" || return 0
  v="${v#*:}"
  printf '%s' "${v%-*}"
}
# Latest releases: an app dotfiles installs from its vendor's latest release (an apt package with a feed below, or a
# tarball:latest or release:latest row) reads it from the vendor's own feed (the version, the download URL and the
# checksum the vendor publishes for it), never from a version pinned here. The cache holds the release line read. apply installs the latest only when the app is missing; drift reports an older copy (app-outdated) and
# upgrade brings it to the latest. drift and preview read the feed at most twice a day, through a cached copy under
# ${XDG_CACHE_HOME:-~/.cache}/dotfiles/latest, and report nothing when it can't be read; install and upgrade read it
# fresh, and install nothing when they can't read it or the download doesn't match its checksum.
latest_feed() { # <package> : its vendor's feed, for a package installed from its latest release; nothing otherwise
  case "$1" in
    blender) echo https://mirror.blender.org/release/ ;; # the release index (download.blender.org refuses scripts)
    herdr-core) echo https://releases.herdr.dev/core/latest.json ;; # Herdr's manifest of its latest core
    comfyui-desktop-2) echo https://download.todesktop.com/241130tqe9q3y/latest-linux.yml ;; # its in-app updater's feed
    infinitary) echo https://downloads.getinfinitary.com/feeds/infinitary-builds.json ;; # the feed its in-app updater reads
    obsidian) echo https://api.github.com/repos/obsidianmd/obsidian-releases/releases/latest ;; # GitHub's latest release
    open-claw) echo https://github.com/openclaw/openclaw/releases/latest/download/SHA256SUMS.linux-app.txt ;; # its sums
  esac
}
latest_program() { # <package> : the program that runs while the app is open, so upgrade never swaps it underneath
  case "$1" in
    comfyui-desktop-2) echo "/opt/Comfy Desktop/comfyui-desktop-2" ;;
    infinitary) echo /opt/infinitary/infinitary ;;
    obsidian) echo /opt/Obsidian/obsidian ;;
    open-claw) echo /usr/bin/openclaw-desktop ;;
  esac
}
latest_parse() { # <package> <feed file> : "<version> <url> <sha bits> <sum>" as the vendor's feed gives them
  python3 -I - "$1" "$2" 2>/dev/null <<'PY'
import base64, json, re, sys
pkg, path = sys.argv[1], sys.argv[2]
if pkg == "infinitary":  # the stable channel's Linux x64 .deb
    c = json.load(open(path))["channels"]["stable"]
    deb = c["systems"]["linux"]["x64"]["deb"]
    print(c["version"], deb["url"], 256, deb["sha256"])
elif pkg == "comfyui-desktop-2":  # electron-builder's latest-linux.yml: the .deb's path and base64 sha512
    t = open(path).read()
    v = re.search(r"^version:\s*['\"]?([^'\"\s]+)", t, re.M).group(1)
    for m in re.finditer(r"^\s*-\s*url:\s*(\S+)\s*\n\s*sha512:\s*(\S+)\s*$", t, re.M):
        if m.group(1).endswith("-amd64.deb"):
            print(v, "https://download.todesktop.com/241130tqe9q3y/" + m.group(1), 512, base64.b64decode(m.group(2)).hex())
            break
elif pkg == "obsidian":  # GitHub's latest release (never a draft or prerelease) and the digest of its amd64 .deb
    d = json.load(open(path))
    v = d["tag_name"].removeprefix("v")
    for a in d["assets"]:
        if not d.get("prerelease") and not d.get("draft") and a["name"] == f"obsidian_{v}_amd64.deb" \
                and a.get("digest", "").startswith("sha256:"):
            print(v, a["browser_download_url"], 256, a["digest"].removeprefix("sha256:"))
            break
elif pkg == "herdr-core":  # Herdr's latest core manifest: the linux-x86_64 archive and its sha256
    d = json.load(open(path))
    t = d["targets"]["linux-x86_64"]
    print(d["version"], t["url"], 256, t["sha256"])
elif pkg == "open-claw":  # SHA256SUMS.linux-app.txt of the latest release: the amd64 .deb's line names its version
    for line in open(path):
        m = re.match(r"^([0-9a-f]{64})\s+\*?(?:\./)?OpenClaw-([0-9][0-9.]*)-amd64\.deb\s*$", line)
        if m:
            print(m.group(2), f"https://github.com/openclaw/openclaw/releases/latest/download/OpenClaw-{m.group(2)}-amd64.deb",
                  256, m.group(1))
            break
PY
}
blender_release() { # <dir holding the release index as feed> <timeout> : the newest series' newest Linux tarball
  local base=https://mirror.blender.org/release series v
  series="$(grep -oE 'href="(\./)?Blender[0-9]+\.[0-9]+/"' "$1/feed" | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -n 1)" || return 1
  [ -n "$series" ] && curl -fsSL --max-time "$2" -o "$1/series" "$base/Blender$series/" 2>/dev/null || return 1
  v="$(grep -oE "href=\"(\./)?blender-${series//./\\.}\.[0-9]+-linux-x64\.tar\.xz\"" "$1/series" |
    grep -oE "${series//./\\.}\.[0-9]+" | sort -V | tail -n 1)" || return 1
  [ -n "$v" ] && curl -fsSL --max-time "$2" -o "$1/sums" "$base/Blender$series/blender-$v.sha256" 2>/dev/null || return 1
  printf '%s %s 256 %s\n' "$v" "$base/Blender$series/blender-$v-linux-x64.tar.xz" \
    "$(awk -v f="blender-$v-linux-x64.tar.xz" '$2 == f || $2 == "*" f { print $1; exit }' "$1/sums")"
}
latest_check() { # <package> <release line> : the line when it is a plain release of the vendor's own download; fails otherwise
  local v="" u="" b="" s=""
  read -r v u b s <<<"$2"
  [[ "$v" =~ ^[0-9]+(\.[0-9]+)+$ ]] && [[ "$s" =~ ^[0-9a-f]+$ ]] && [ "${#s}" -eq $((b / 4)) ] || return 1
  case "$1" in # the download is the vendor's own, for this version, on the vendor's own host
    blender) [ "$u" = "https://mirror.blender.org/release/Blender${v%.*}/blender-$v-linux-x64.tar.xz" ] ;;
    herdr-core) [ "$u" = "https://releases.herdr.dev/core/$v/herdr-core-linux-x86_64.tar.gz" ] ;;
    infinitary) [ "$u" = "https://downloads.getinfinitary.com/releases/v$v/${u##*/}" ] && [[ "${u##*/}" =~ ^[A-Za-z0-9._-]+\.deb$ ]] ;;
    comfyui-desktop-2) [[ "${u#https://download.todesktop.com/241130tqe9q3y/}" =~ ^comfyui-desktop-2-${v//./\\.}-build-[a-z0-9]+-amd64\.deb$ ]] ;;
    obsidian) [ "$u" = "https://github.com/obsidianmd/obsidian-releases/releases/download/v$v/obsidian_${v}_amd64.deb" ] ;;
    open-claw) [ "$u" = "https://github.com/openclaw/openclaw/releases/latest/download/OpenClaw-$v-amd64.deb" ] ;;
    *) false ;;
  esac || return 1
  printf '%s %s %s %s\n' "$v" "$u" "$b" "$s"
}
latest_lookup() { # <package> <timeout> : its latest release line, read from the vendor's feed and checked
  local tmp line=""
  tmp="$(mktemp -d)"
  if curl -fsSL --max-time "$2" -o "$tmp/feed" "$(latest_feed "$1")" 2>/dev/null; then
    case "$1" in
      blender) line="$(blender_release "$tmp" "$2")" || line="" ;;
      *) line="$(latest_parse "$1" "$tmp/feed")" || line="" ;;
    esac
  fi
  rm -rf "$tmp"
  latest_check "$1" "$line"
}
latest_cache() { # <package> : the cached copy of its latest release line
  local c="${XDG_CACHE_HOME:-}"
  case "$c" in /*) ;; *) c="$HOME/.cache" ;; esac
  printf '%s/dotfiles/latest/%s' "$c" "$1"
}
latest_for="" latest_fresh="" lver="" lurl="" lbits="" lsum=""
latest_release() { # <package> [cached] : sets lver lurl lbits lsum from the vendor's feed, or fails. Fresh by default;
  # cached (drift, preview) uses a copy under 12 hours old, else reads the feed with a short timeout, else an older copy.
  local cache got=""
  [ -n "$(latest_feed "$1")" ] || return 1
  if [ "$latest_fresh" = "$1" ] && [ "$latest_for" = "$1" ]; then return 0; fi # read fresh once per run
  cache="$(latest_cache "$1")"
  if [ "${2:-}" = cached ] && [ -n "$(find "$cache" -mmin -720 2>/dev/null)" ]; then
    got="$(latest_check "$1" "$(cat "$cache" 2>/dev/null)")" || got=""
  fi
  if [ -z "$got" ]; then
    if got="$(latest_lookup "$1" "$([ "${2:-}" = cached ] && echo 5 || echo 60)")"; then
      { mkdir -p "${cache%/*}" && printf '%s\n' "$got" > "$cache"; } 2>/dev/null || true
      [ "${2:-}" = cached ] || latest_fresh="$1"
    elif [ "${2:-}" = cached ]; then
      got="$(latest_check "$1" "$(cat "$cache" 2>/dev/null)")" || got=""
    fi
  fi
  [ -n "$got" ] || return 1
  read -r lver lurl lbits lsum <<<"$got"
  latest_for="$1"
}
pinned=false
row_release() { # [cached] : sets lver lurl lbits lsum and pinned for a tarball or release row: its vendor's latest
  # (tarball:latest, release:latest), or the pin the row names (tarball:<sha256>:<url>, release:<version>:<sha256>:<url>)
  local f
  pinned=false
  [ "$vendor" != "$method:latest" ] || { latest_release "$package" "${1:-}"; return; }
  lver="" lurl="" lsum="" lbits=256 pinned=true
  case "$method:$vendor" in
    tarball:tarball:?*) IFS=: read -r _ lsum lurl <<<"$vendor"; f="${lurl##*/}"; lver="$(tarball_dir_version "${f%.tar.*}")" ;;
    release:release:?*) IFS=: read -r _ lver lsum lurl <<<"$vendor" ;;
  esac
  [ -n "$lver" ] && [ -n "$lsum" ] && [ -n "$lurl" ] || {
    echo "workstation-apps: the $package row needs $method:latest or a pin ($([ "$method" = tarball ] && echo 'tarball:<sha256>:<url>' || echo 'release:<version>:<sha256>:<url>'))" >&2
    return 1
  }
}
latest_outdated() { # sets have; true when $package is installed older than its release ($lver): its vendor's latest
  # (an apt package with a latest_feed, a tarball or release row), or the pin its row names
  have="" pinned=false
  case "$method" in
    apt) [ -n "$(latest_feed "$package")" ] || return 1; have="$(apt_version "$package")"; [ -n "$have" ] && latest_release "$package" cached ;;
    tarball) tarball_paths; have="$(tarball_dir_version "$top")"; [ -n "$have" ] && row_release cached ;;
    release) have="$(release_version)"; [ -n "$have" ] && row_release cached ;;
    *) false ;;
  esac && ! at_least "$have" "$lver"
}
latest_upgrade() { # <id> : the command that brings it to its vendor's latest release (a release, in the shared home, from either side)
  printf '%sdotfiles apps upgrade %s' "$([ "$target" = distrobox ] && [ "$method" != release ] && echo 'in the box: ')" "$1"
}
latest_open() { # true when one of $package's programs is running as you (the box shares the host's process table)
  local exes proc="${DOTFILES_APPS_PROC:-/proc}" d a0 x
  case "$method" in # a tarball runs as current/<package>, which the kernel resolves to its version folder
    tarball) tarball_paths; exes="$opt/current/$package"$'\n'"$opt/$top/$package" ;;
    *) exes="$(latest_program "$package")" ;;
  esac
  [ -n "$exes" ] || return 1
  for d in "$proc"/[0-9]*; do
    [ -O "$d" ] || continue
    a0=""
    { IFS= read -r -d '' a0; } 2>/dev/null < "$d/cmdline" || true
    x="$(readlink "$d/exe" 2>/dev/null)" || x=""
    # argv[0], or the program itself when the launcher started it by name (OpenClaw's Exec=openclaw-desktop)
    ! grep -qxF -e "$a0" -e "${x:-$a0}" <<<"$exes" || return 0
  done
  return 1
}
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; } # callers check root_ok first
in_box_prefix() { if $in_box; then printf 'in the box: '; fi; }
fetch_verified() { # <url> <256|512> <published sum> <file> : download, then keep the file only if its sum matches
  local got
  curl -fsSL -o "$4" "$1" || return 1
  got="$("sha$2sum" "$4" 2>/dev/null)" || got=""
  got="${got%% *}"
  if [ -z "$3" ] || [ "$got" != "$3" ]; then
    echo "workstation-apps: ${4##*/} failed its sha$2 check (expected ${3:-a published sum}, got ${got:-none}); not installing it" >&2
    rm -f "$4"; return 1
  fi
}
latest_deb() { # <package> [apt package...] : its vendor's latest .deb (latest_release), checked, installed with apt
  local p="$1" tmp rc
  shift
  latest_release "$p" || {
    echo "workstation-apps: could not read the latest $p release from $(latest_feed "$p"); not installing it" >&2
    return 1
  }
  tmp="$(mktemp -d)"
  fetch_verified "$lurl" "$lbits" "$lsum" "$tmp/${p}_amd64.deb" && as_root apt-get install -y "$tmp/${p}_amd64.deb" "$@"
  rc=$?; rm -rf "$tmp"; return "$rc"
}
apt_recipe() { # <package> : the vendor's documented Ubuntu install, plus libsecret for the keyring
  local key list tmp fpr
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
    comfyui-desktop-2) # Comfy's Ubuntu package; its postinst adds Comfy's apt source, so apt updates it too. No models.
      latest_deb comfyui-desktop-2 ;;
    obsidian) # Obsidian's Ubuntu package. Obsidian has no apt source; it also updates itself in the app.
      latest_deb obsidian ;;
    infinitary) # Infinitary's Ubuntu package. Infinitary has no apt source. On an Ubuntu host it also updates itself
      # in the app; in the box its updater (pkexec) can't run, so upgrade installs a newer release.
      latest_deb infinitary libsecret-1-0 ;;
    open-claw) # OpenClaw's Ubuntu package. OpenClaw has no apt source, so upgrade installs a newer release.
      latest_deb open-claw ;;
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
  IFS=: read -r _ cmdname desktop scheme <<<"$vendor"
  [ -n "$desktop" ] || return 0
  export_app "$cmdname" "$desktop" "$scheme" || return 1
  case "$package" in
    infinitary) infinitary_icon; infinitary_launcher; infinitary_autostart ;;
    open-claw) openclaw_launcher; openclaw_gateway_autostart ;;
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
    open-claw) printf '%s/openclaw-gateway-%s.desktop' "$(autostart_dir)" "$box" ;;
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
openclaw_env() { # OpenClaw 2026.12.10's WebKit leaks file descriptors under NVIDIA's driver and crashes within seconds;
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
    printf '[Desktop Entry]\nType=Application\nName=OpenClaw Gateway (on %s)\nComment=Starts the OpenClaw Gateway inside the %s box at login (no systemd service)\nExec=/usr/bin/distrobox-enter -n %s -- env TMPDIR=%s OPENCLAW_INTERNAL_WORKER_TMPDIR=%s/openclaw %s gateway run\nTerminal=false\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n' \
      "$box" "$box" "$box" "$tmpdir" "$tmpdir" "$openclaw_cli") || return 1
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
      for u in "$c/systemd/user/openclaw-gateway.service" "$c"/systemd/user/openclaw-node*.service; do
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
  [ "$package" = open-claw ] && [ -f "$HOME/.local/share/applications/$box-$openclaw_desktop.desktop" ] && [ ! -f "$entry" ] || return 0
  if [ -x "$openclaw_cli" ]; then printf 'app-autostart\t%s %s missing\t%s\n' "$id" "$entry" "dotfiles apply, in the box"
  else printf 'app-autostart\t%s %s missing\t%s\n' "$id" "$entry" "$openclaw_cli_step, then dotfiles apply in the box"; fi
}
write_alias() { # <exported .desktop> <alias .desktop> : the alias, a hidden copy marked as an alias of the exported one
  { sed '/^NoDisplay=/d; /^X-Dotfiles-Alias-Of=/d' "$1" | awk -v of="${1##*/}" '
      { print } /^\[Desktop Entry\]/ && !done { print "NoDisplay=true"; print "X-Dotfiles-Alias-Of=" of; done = 1 }'; } > "$2.tmp" &&
    mv "$2.tmp" "$2"
}
link_alias() { # <desktop id> : the launcher name an app writes for its links, when it isn't <desktop id>.desktop
  case "$1" in "$openclaw_desktop") echo "$openclaw_handler" ;; *) echo "$1" ;; esac
}
box_handler() { # <.desktop> : a link handler the app wrote itself from the box, with a program only the box has
  # (OpenClaw's openclaw-desktop-handler.desktop runs /usr/bin/openclaw-desktop), so the host can't open links with it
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

# tarball: a vendor's official Linux tarball, its latest release (latest_feed) checked against the sum the vendor
# publishes, unpacked into ~/.local/opt/<package>/<its folder> (the shared home, so it survives a box rebuild). Its
# launcher calls the stable current link, which names the installed version; upgrade unpacks a newer one beside it,
# moves the link and removes the folder it replaced.
tarball_skip() { # prints why tarball apps can't install here; nothing when they can
  [ "$os" = linux ] || { echo "tarball apps are Linux only"; return 0; }
  if [ "$target" = distrobox ] && ! $in_box; then echo "installTarget is distrobox and this is the host; tarball apps install in the box"; fi
}
tarball_paths() { # sets opt, and top: the folder the current link runs (blender-5.3.1-linux-x64), or nothing
  opt="$HOME/.local/opt/$package"
  top="$(readlink "$opt/current" 2>/dev/null)" || top=""
}
tarball_installed() { tarball_paths; [ -n "$top" ] && [ -x "$opt/$top/$package" ]; }
tarball_dir_version() { # <unpacked top dir> : its version, the first dotted number in its name (blender-5.3.0-linux-x64)
  grep -oE '[0-9]+(\.[0-9]+)+' <<<"$1" | head -n 1 || true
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
unpack_tarball() { # download and check the latest tarball ($lurl), then move it into place as $top; a failure leaves none
  local tmp stage rc=0 file="${lurl##*/}"
  opt="$HOME/.local/opt/$package" top="${file%.tar.*}"
  tmp="$(mktemp -d)"
  if ! { mkdir -p "$opt" && stage="$(mktemp -d "$opt/.unpack.XXXXXX")"; }; then rm -rf "$tmp"; return 1; fi
  if fetch_verified "$lurl" "$lbits" "$lsum" "$tmp/$file" && tar -xf "$tmp/$file" -C "$stage" &&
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

# release: a vendor's official release archive holding one program, its latest release (latest_feed) checked
# against the sum the vendor publishes, into ~/.local/bin (the shared home: on Bazzite the host and the box run the
# same copy). apply installs only a missing copy; upgrade swaps ~/.local/bin/<program> for the latest in one rename,
# as the vendor's own updater does, so a running one keeps its version until it restarts. A copy elsewhere on PATH
# is its installer's to update.
release_links() { # the extra names a release program gets in ~/.local/bin, when nothing else has them
  case "$package" in herdr-core) echo hc ;; esac
}
release_installed() { [ -x "$HOME/.local/bin/$package" ] || command -v "$package" >/dev/null 2>&1; }
release_version() { # the installed copy's version (the last word of <program> --version), or nothing
  local exe="$HOME/.local/bin/$package"
  [ -x "$exe" ] || exe="$(command -v "$package" 2>/dev/null)" || return 0
  "$exe" --version 2>/dev/null | awk 'NF { print $NF; exit }' || true
}
install_release() { # download and check the latest archive ($lurl), then put its program in place; a failure leaves none
  local tmp bin="$HOME/.local/bin" l rc=0 file="${lurl##*/}"
  tmp="$(mktemp -d)"
  if fetch_verified "$lurl" "$lbits" "$lsum" "$tmp/$file" && tar -xzf "$tmp/$file" -C "$tmp" && [ -f "$tmp/$package" ] &&
    mkdir -p "$bin" && cp "$tmp/$package" "$bin/.$package.new" && chmod 755 "$bin/.$package.new"; then
    # Checked where it will run: a temp dir can be mounted noexec.
    if [ "$("$bin/.$package.new" --version 2>/dev/null | awk 'NF { print $NF; exit }')" = "$lver" ]; then
      mv -f "$bin/.$package.new" "$bin/$package" || rc=1
    else
      echo "workstation-apps: the downloaded $package doesn't run here as version $lver; not installing it" >&2; rc=1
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

# layered: a package layered onto the Bazzite host's image (rpm-ostree) from a vendor's COPR, with installTarget =
# distrobox only. dotfiles never layers anything: while the package is missing it prints the commands for you to run
# on the host (the COPR's repo file for the host's Fedora release, rpm-ostree install, a reboot). Once it is layered,
# apply sets the settings dotfiles owns in its config file and, once its web UI login is set, enables its user service,
# from the host or the box (through distrobox-host-exec). A copy older than the row's minimum version is never
# configured or enabled.
layered_paths() { # sets copr (<owner>/<project>) and min from $vendor (copr:<owner>/<project>:<minimum version>)
  IFS=: read -r _ copr min <<<"$vendor"
}
layered_skip() { # prints why layered apps can't be managed here; nothing when they can
  [ "$os" = linux ] || { echo "layered apps are Linux only"; return 0; }
  [ "$target" = distrobox ] || { echo "$package is layered only on an image-based host with a box (installTarget = distrobox); install it yourself here"; return 0; }
  on_host sh -c 'command -v rpm-ostree' >/dev/null 2>&1 || echo "the host has no rpm-ostree"
}
layered_seen="" layered_have=""
layered_version() { # the host's installed version of $package, or nothing; asked once per package
  if [ "$layered_seen" != "$package" ]; then
    layered_seen="$package"
    layered_have="$(on_host rpm -q --qf '%{VERSION}\n' "$package" 2>/dev/null)" || layered_have=""
  fi
  printf '%s' "$layered_have"
}
at_least() { # <version> <minimum> : version sort puts the minimum first
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]
}
layered_commands() { # the commands that layer $package, for the host's Fedora release
  local rel owner="${copr%/*}" project="${copr#*/}"
  rel="$(on_host rpm -E %fedora 2>/dev/null)" || rel=""
  # shellcheck disable=SC2016 # printed for you to paste on the host, where it expands
  case "$rel" in '' | *[!0-9]*) rel='$(rpm -E %fedora)' ;; esac
  printf '    sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:%s:%s.repo https://copr.fedorainfracloud.org/coprs/%s/repo/fedora-%s/%s-%s-fedora-%s.repo\n' \
    "$owner" "$project" "$copr" "$rel" "$owner" "$project" "$rel"
  printf '    sudo rpm-ostree install %s\n    systemctl reboot\n' "$package"
}
layered_service() { # the user service a layered package ships
  case "$package" in Sunshine) echo app-dev.lizardbyte.app.Sunshine.service ;; esac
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
layered_enabled() { # the user service's state (enabled, disabled, not-found...)
  on_host systemctl --user is-enabled "$1" 2>/dev/null || true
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
    printf 'app-missing\t%s\t%s\n' "$id" "dotfiles apps install $id prints the rpm-ostree commands to run on the host (RUNBOOK §14)"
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
    [ "$cmd" = preview ] || echo "    then run dotfiles apply again (RUNBOOK §14)"
    return 3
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
row_says() { # what a tarball or release row installs, without reading the network
  if [ "$vendor" = "$method:latest" ]; then echo "the vendor's latest release, checked against its published sum"
  elif row_release; then echo "pinned $lver, $lurl, sha$lbits checked"; else echo "its row has no release"; fi
}
row_fetch() { # <id> : row_release, read fresh, saying what install or upgrade downloads; fails, saying so, otherwise
  local f
  if ! row_release; then
    f="$(latest_feed "$package")"
    if $pinned; then say "$1" "failed: its catalog row names no release" >&2
    else say "$1" "failed: could not read the latest $package release from ${f:-its vendor (no latest_feed for it)}" >&2; fi
    return 1
  fi
  [ "$cmd" != apply ] || echo "workstation-apps: $1: downloading $lurl (sha$lbits checked)"
}
install_one() { # <id> : 0 installed or present, 3 left for you, 1 failed
  local id="$1" c p x found="" have=""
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
      local why; why="$(apt_skip)"
      [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
      if apt_installed "$package"; then
        [ "$cmd" = preview ] || export_vendor || { say "$id" "failed: exporting $package to the host menu" >&2; return 1; }
        if [ "$cmd" = preview ] && latest_outdated; then say "$id" "installed (apt $have, older than the latest $lver: $(latest_upgrade "$id"))"
        else say "$id" "installed (apt)"; fi
        return 0
      fi
      if [ "$cmd" = preview ]; then
        x=""; [ -z "$(latest_feed "$package")" ] || x=", the vendor's latest release"
        say "$id" "not installed (apt$($in_box && echo ' in the box, exported to the host menu')$x)"; return 0
      fi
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
        x=""; [ "$cmd" != preview ] || x="$(outdated "$id")"
        say "$id" "installed (official tarball $(tarball_dir_version "$top")${x:+, ${x##*$'\t'}})"; return 0
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (official tarball, $(row_says)$($in_box && echo ', in the box, exported to the host menu'))"; return 0; }
      row_fetch "$id" || return 1
      unpack_tarball || { say "$id" "failed: $lurl" >&2; return 1; }
      tarball_libs || { say "$id" "failed: apt install of $package's libraries" >&2; return 1; }
      tarball_launcher || { say "$id" "failed: the $package launcher" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed (official tarball)" ;;
    release)
      [ "$os" = linux ] || { say "$id" "skipped: the release route is Linux only"; return 3; }
      if release_installed; then
        have="$(release_version)" x=""
        [ "$cmd" != preview ] || x="$(outdated "$id")"
        say "$id" "installed ($package ${have:-of unknown version}${x:+, ${x##*$'\t'}})"; return 0
      fi
      [ "$cmd" != preview ] || { say "$id" "not installed (release into ~/.local/bin, $(row_says))"; return 0; }
      row_fetch "$id" || return 1
      install_release || { say "$id" "failed: $lurl" >&2; return 1; }
      [ "$cmd" = apply ] || say "$id" "installed ($package $lver)" ;;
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

upgrade_one() { # <id> : 0 at its release (its vendor's latest, or its row's pin) or upgraded to it, 3 left for you, 1 failed
  local id="$1" have="" why="" old="" at
  fields "$id"
  case "$method" in
    apt) [ -n "$(latest_feed "$package")" ] && { why="$(apt_skip)"; true; } ;;
    tarball) why="$(tarball_skip)" ;;
    release) [ "$os" = linux ] || why="the release route is Linux only" ;;
    *) false ;;
  esac || {
    case "$method" in
      formula|cask) say "$id" "not upgraded here: Homebrew updates it (brew upgrade $([ "$method" = cask ] && echo '--cask ')$package)" ;;
      installer) say "$id" "not upgraded here: it updates itself" ;;
      layered) say "$id" "not upgraded here: it updates with the host's image (sudo rpm-ostree upgrade, then a reboot)" ;;
      "") say "$id" "no route for $os/$arch" ;;
      *) say "$id" "not upgraded here: docs/workstation-apps.md (Updating installed apps) says how it updates" ;;
    esac
    return 0
  }
  [ -z "$why" ] || { say "$id" "skipped: $why"; return 3; }
  case "$method" in
    apt) apt_installed "$package" && have="$(apt_version "$package")" ;;
    tarball) tarball_installed && have="$(tarball_dir_version "$top")" old="$top" ;;
    release)
      if [ ! -x "$HOME/.local/bin/$package" ] && release_installed; then # its installer's copy, not dotfiles'
        say "$id" "not upgraded here: $(command -v "$package") is another install's; its own updater moves it"; return 0
      fi
      release_installed && have="$(release_version)" ;;
  esac || { say "$id" "not installed: dotfiles apps install $id"; return 3; }
  if [ "$method" != apt ]; then row_fetch "$id" || return 1
  elif ! latest_release "$package"; then say "$id" "failed: could not read its latest release from $(latest_feed "$package")" >&2; return 1; fi
  at="the latest release"; ! $pinned || at="its pinned release $lver or newer"
  if [ -n "$have" ] && at_least "$have" "$lver"; then say "$id" "at $at ($package $have)"; return 0; fi
  # A release swaps its program in one rename, so a running one keeps its version until it restarts.
  if [ "$method" != release ] && latest_open; then
    say "$id" "left for you: $package is running; quit it, then $(latest_upgrade "$id")"; return 3
  fi
  if [ "$method" = apt ] && ! root_ok; then
    root_defer "$(in_box_prefix)dotfiles apps upgrade $id"
    say "$id" "skipped: upgrading $package needs root"; return 3
  fi
  echo "workstation-apps: $id: upgrading $package ${have:-of unknown version} to $lver (sha$lbits checked)"
  case "$method" in
    apt) apt_recipe "$package" && export_vendor ;;
    tarball) # the new version folder beside the old, then the link and launcher move to it, then the old goes
      unpack_tarball && tarball_launcher && case "$old" in "$top"|""|*/*|.|..) ;; *) rm -rf "${opt:?}/$old" ;; esac ;;
    release) install_release ;;
  esac || { say "$id" "failed: upgrading $package to $lver" >&2; return 1; }
  say "$id" "upgraded ($package $lver$([ "$method" != release ] || echo "; one already running keeps its version until it restarts"))"
}

run_installs() { # [function] : install_one (the default) or upgrade_one for each picked app
  local id rc pending=0 failed=0 each="${1:-install_one}"
  [ "${#picked[@]}" -gt 0 ] || { echo "workstation-apps: none selected"; return 0; }
  for id in "${picked[@]}"; do
    rc=0; "$each" "$id" || rc=$?
    case "$rc" in 0) ;; 3) pending=1 ;; *) failed=1 ;; esac
  done
  [ "$pending" -eq 0 ] || [ "$cmd" = apply ] || echo "workstation-apps: some apps are left for you (above); see docs/workstation-apps.md."
  [ "$failed" -eq 0 ] || return 1
  [ "$pending" -eq 0 ] || { [ "$cmd" != install ] && [ "$cmd" != upgrade ]; } || return 3
  return 0
}

outdated() { # <id> : the app-outdated line when the installed app is older than its release: its vendor's latest (an
  # apt package with a latest_feed, a tarball or release row) or the pin its row names. Homebrew rows, apt packages
  # from a vendor's repository and installer apps follow their own updates, and a layered app's minimum is app-version
  # (layered_drift). A copy newer than its release is not outdated.
  local x have
  latest_outdated || return 0
  x="$(latest_upgrade "$1")"
  # A release copy elsewhere on PATH is its installer's: upgrade replaces only ~/.local/bin's.
  [ "$method" != release ] || [ -x "$HOME/.local/bin/$package" ] || x="bring it to $lver with the vendor's own updater"
  printf 'app-outdated\t%s %s\t%s\n' "$1" "$have" "older than the $($pinned && echo pinned || echo latest) $lver: $x"
}
drift() { # selected IDs : what differs from the selection, for apps routed on this machine
  local id x
  for id in "$@"; do
    known "$id" || printf 'app-retired\t%s\t%s\n' "$id" "dotfiles apps disable $id"
  done
  for id in $(ids); do
    fields "$id"
    local on=false have=false
    for x in "$@"; do [ "$x" != "$id" ] || on=true; done
    if [ "$method" = apt ] && [ "$target" = distrobox ]; then box_app_drift "$id" "$on"; fi
    case "$method" in
      formula|cask)
        if ! brew_here || ! command -v brew >/dev/null 2>&1; then continue; fi
        ! brew_installed "$method" "$package" || have=true ;;
      apt)
        [ -z "$(apt_skip)" ] || continue
        ! apt_installed "$package" || have=true ;;
      tarball)
        [ -z "$(tarball_skip)" ] || continue
        ! tarball_installed || have=true ;;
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
    if $on && $have && [ "$method" = release ] && [ -z "$x" ]; then # a version it can't read, or off a row's pin
      x="$(release_version)"
      if [ "$vendor" = release:latest ]; then
        [ -n "$x" ] || printf 'app-version\t%s unknown\t%s\n' "$id" "its version can't be read: $(latest_upgrade "$id") puts the latest in place"
      elif row_release && [ "$x" != "$lver" ]; then
        printf 'app-version\t%s %s\t%s\n' "$id" "${x:-unknown}" "its catalog row pins $lver: move the pin, or put $lver in place with the vendor's own updater"
      fi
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
    run_installs || exit $? ;;
  upgrade)
    check_ids "$@"
    run_installs upgrade_one || exit $? ;;
  drift)
    check_ids "$@"; warm
    drift "$@" ;;
  vendor)
    if [ "${1:-}" = remove ]; then
      shift; check_ids "$@"; warm; vendor_remove ${picked[@]+"${picked[@]}"}
    else
      # shellcheck disable=SC2046 # catalog IDs are [a-z0-9-], an extension's prefixed <extension>/
      [ "$#" -gt 0 ] || set -- $(ids)
      check_ids "$@"; warm; vendor_list ${picked[@]+"${picked[@]}"}
    fi ;;
  *) echo "workstation-apps: use ids, routes, preview, install, apply, upgrade, drift or vendor" >&2; exit 2 ;;
esac
