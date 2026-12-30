# Workstation apps

Rebuilding a development environment is `chezmoi init --apply` plus the saved selection of workstation apps. This page covers that selection: which apps it can install, how each one installs on each platform, and what stays manual. It never installs anything you didn't select.

## Choose and install

`chezmoi init` asks once which apps to install, in the same menu as the optional tool sets, grouped by job in `lib/toolsets.txt`: `agents` (herdr-cli, herdr-core, herdr-desktop, claude-code, codex, infinitary, openclaw), `creative` (blender, comfyui), `desktop-chat` (claude-desktop, chatgpt-desktop), `editor` (vscode), `notes` (obsidian), `container-engine` (docker-engine) and, last, `streaming` (sunshine). Each set's checkbox says what it is for and names its apps; an app with no row for this OS doesn't show. Ticking a set brings all its apps, except `agents`, which brings its defaults; an optional step after it ticks or unticks single apps. `herdr-cli`, `claude-code` and `codex` are ticked by default, because the agent setup needs them; `herdr-core`, the desktop apps, Infinitary, OpenClaw, Blender, Comfy Desktop, VS Code, Obsidian, Sunshine and Docker's engine stay off until you select them. On Linux, select `herdr-core` too: it is the Herdr runtime the agent setup is moving to ([below](#herdr-runtime-herdr-core-and-herdr-tui)). An answer saved earlier, an empty one included, is kept, and the menu then offers only the tool sets. `lib/toolsets.txt` only groups and describes the apps; how each installs stays in `lib/workstation-apps.tsv`, and `dotfiles toolsets on|off <app set|app>` goes through `dotfiles apps`: `on <app set>` brings what ticking the set does here (`on agents` its three defaults; `on herdr-core` adds that app alone), and an app with no row for this OS is refused. The answer is the `workstationApps` list in your untracked `~/.config/chezmoi/chezmoi.toml`. Every `chezmoi apply` then installs the selected apps that are missing and leaves installed ones alone, the way it installs the optional `toolsets`. A rebuild needs no extra step.

```sh
workstation-apps                          # list: every app, on or off, and how it installs here
dotfiles apps enable herdr-cli codex      # select apps, then run chezmoi apply --include scripts
dotfiles apps disable codex               # deselect; nothing is uninstalled
dotfiles apps preview                     # read-only: route, source and state of the selection
dotfiles apps install [app...]            # install now without changing the selection
```

An [extension](extensions.md) can add apps in this catalog's format. `dotfiles apply` gathers its rows with each ID prefixed by the extension's name, such as `video/editor`, and the commands above treat them like the catalog's own: `dotfiles apps enable video/editor`. If the extension is removed, its selected apps become retired, as below.

`on` and `off` are short forms of `enable` and `disable`. `preview app...` and `install app...` work on apps you haven't selected. Disabling an app leaves its program, settings and data in place. `install` exits 3 when some selected apps still need you (manual apps, a host/box mismatch, a copy Homebrew doesn't manage, or an apt app skipped because it [needs root](#steps-that-need-root)). That result is partial, not a success. The only vendor scripts that run are the installers the catalog names: Herdr's official Linux installer, and the vendors' own apt packages. Blender's tarball and hc's release archive run no install script.

To add Blender and Comfy Desktop, run this in the box on Bazzite (or on an Ubuntu host):

```sh
dotfiles apps enable blender comfyui      # saves the choice, then chezmoi apply --include scripts installs both
dotfiles apps preview blender comfyui     # each shows installed
```

Both then appear in the host's app menu as "Blender (on ubuntu-dev)" and "Comfy Desktop (on ubuntu-dev)".

## Pinned .deb rows

An apt row whose vendor publishes only a `.deb`, with no apt source, pins the package in its vendor field, after the desktop fields: `desktop:<command or app name>:<desktop id>:<link scheme>;deb:<upstream version>:<sha256>:<url>`. The version is the upstream one, with no epoch or Debian revision (it may contain hyphens, as `2.4.0-rc` in the package version `2.4.0-rc-1`), because `dotfiles drift` compares it with the installed package's version after those are stripped. The sha256 is 64 lowercase hex digits and the URL starts with `https://`; a row with any of the three malformed installs nothing. Install downloads the URL, keeps the file only if its sha256 matches, and installs it with `apt-get install -y <file>` (as root, through core's root steps). A mismatch installs nothing and fails the row. `dotfiles drift` and `dotfiles apps` report an installed copy older than the pin as `app-outdated`, with a command that downloads the pinned file into a private temporary folder, checks its sha256 and installs it with `sudo apt-get install -y`, quoting the URL as one literal word; no apt source holds the package, so `--only-upgrade` can't fetch it, and apply never upgrades anything. Moving the pin is a new version, sha256 and URL in the row. Core's own Obsidian, Infinitary and OpenClaw rows keep their own recipes in `lib/workstation-apps.sh`; the form is what an extension's `apps/workstation-apps.tsv` uses, because an extension can't run `sudo` from an apply and core can. The form installs the package. Core's generic desktop export is optional: a row with empty desktop fields (`desktop:::`) skips it, and whatever else the app needs (a launcher, an autostart entry, a font) is the extension's own step. A row whose pin is malformed fails on preview, install and apply even when the package is already installed, and `dotfiles drift` prints an `app-version` row for it.

Core's OpenClaw-only steps (the emoji font, the menu launcher and its environment, the link handler alias, the gateway autostart entry, and the user-service and missing-autostart drift rows) run only for core's `openclaw` row. An extension's `<extension>/openclaw` row that installs the same `open-claw` package gets none of them from core, so the extension's copies never double them; an extension that owns its launcher and alias gives its row empty desktop fields (`desktop:::`), and core then exports nothing and touches neither. A row that does name a desktop id and scheme gets core's generic export and alias, never OpenClaw's handler alias.

## Platforms

On Bazzite the `ubuntu-dev` distrobox is the Linux workstation and the host is the display: tools and desktop apps live in the box, and their windows and launchers appear on the host.

| App | macOS | Linux: Ubuntu host, or the Bazzite box |
|---|---|---|
| `herdr-cli` | Homebrew formula `herdr` | Homebrew formula `herdr` (in the box) |
| `herdr-core` | Not in the catalog: it comes with Herdr desktop, whose first launch sets it up | [Herdr's official release](https://releases.herdr.dev/core/0.1.22/manifest.json) 0.1.22, x86_64, checked against its published sha256 and put in `~/.local/bin/herdr-core` with an `hc` link; on Bazzite the host and the box share it |
| `herdr-desktop` | Cask `herdr-app`, Apple silicon only | [Herdr's official installer](https://herdr.dev/download/) into `~/.local`; Herdr's own updater keeps it current |
| `claude-code` | Cask `claude-code@latest`; an installed `claude-code` cask also counts | Cask `claude-code@latest` (in the box); an installed `claude-code` cask also counts |
| `codex` | Cask `codex` (the CLI) | Cask `codex` (in the box) |
| `infinitary` | Not managed: no Homebrew cask; install the [official DMG](https://getinfinitary.com/downloads/) yourself | apt `infinitary` from [Infinitary's official Ubuntu package](https://getinfinitary.com/downloads/) 0.8.23, x86_64, checked against its published sha256. No link handler; its menu launcher turns diagnostics off (`INFINITARY_TELEMETRY=0`) and, in the box, runs its first mate in the window; on an Ubuntu host Infinitary updates itself in the app, in the box the pin brings new versions ([below](#infinitary)) |
| `openclaw` | Not managed: no macOS row | apt `open-claw` from [OpenClaw's official Ubuntu package](https://docs.openclaw.ai/platforms/linux) 2026.12.21 (its GitHub release), x86_64, checked against the sha256 in its release's `SHA256SUMS.linux-app.txt`. Exported with its `openclaw://` link handler; in the box its gateway starts at login from an autostart entry, never as a service; the pin brings new versions ([below](#openclaw)) |
| `claude-desktop` | Cask `claude` | apt `claude-desktop` from [Anthropic's repository](https://code.claude.com/docs/en/desktop-linux) (beta) |
| `chatgpt-desktop` | Cask `chatgpt`, which includes Codex's desktop app | apt `chatgpt` from [OpenAI's Ubuntu package](https://learn.chatgpt.com/docs/linux/linux-app) (preview), x86_64 |
| `blender` | Cask `blender` | [Blender's official tarball](https://www.blender.org/download/) 5.3.1, x86_64, checked against its published sha256 and unpacked into `~/.local/opt/blender` |
| `comfyui` | Cask `comfy`, Apple silicon only | apt `comfyui-desktop-2` from [Comfy's official Ubuntu package](https://docs.comfy.org/installation/desktop/linux) 1.4.0, x86_64, checked against its published sha512. On an Ubuntu host, also a corrected launcher in `~/.local/share/applications`, so the dock shows its icon ([below](#comfy-desktop-dock-icon)) |
| `vscode` | Not managed: install it yourself | Bazzite box only: apt `code` from [Microsoft's repository](https://code.visualstudio.com/docs/setup/linux). Not managed on an Ubuntu host |
| `obsidian` | Cask `obsidian` | apt `obsidian` from [Obsidian's official Ubuntu package](https://obsidian.md/download) 1.15.1 (its GitHub release), x86_64, checked against the sha256 GitHub publishes for it. Exported with its `obsidian://` link handler; Obsidian updates itself in the app ([below](#obsidian)) |
| `sunshine` | Not in the catalog | Bazzite **host** only: the `Sunshine` RPM from [LizardByte's COPR](https://copr.fedorainfracloud.org/coprs/lizardbyte/stable/) (`lizardbyte/stable`), layered with rpm-ostree, 2026.914.233613 or newer. dotfiles prints the commands and never layers it ([below](#sunshine-on-the-bazzite-host)). Not managed on an Ubuntu host |
| `docker-engine` | Not in the catalog | Bazzite **host** only: `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin` and `docker-compose-plugin` from [Docker's Fedora repository](https://docs.docker.com/engine/install/fedora/), layered with rpm-ostree. dotfiles prints one command and never runs it ([below](#dockers-engine-on-the-bazzite-host)). Not managed on an Ubuntu host |

How it splits:

- **macOS:** everything is a Homebrew formula or cask.
- **Linux, command-line tools:** Homebrew. With `installTarget = "distrobox"` they install inside the box only, as the Brewfile does. On the Bazzite host itself, `chezmoi apply` and `dotfiles apps install` skip them.
- **Linux, desktop apps:** the vendor's Ubuntu package with apt. In the box on Bazzite, or natively on an Ubuntu or Debian host; another distro's host skips them. Blender has no Ubuntu package, so it uses its official tarball instead (below). In the box, each app is then exported with `distrobox-export --app`, so it appears in the host's menu and runs in the box with the box's tools and GPU. The Codex inside ChatGPT, for example, sees the box's Homebrew. After each export, and after Herdr's installer runs, dotfiles rebuilds the host's icon cache for `~/.local/share/icons/hicolor` (`gtk-update-icon-cache`), if that cache exists, so new launchers show their icons.
- **Link handling:** after each export, dotfiles refreshes the host's link-handler index (`update-desktop-database`), which the export's own refresh can miss. Blender and Comfy Desktop register no link scheme, so they get no hidden launcher or `xdg-mime` default. VS Code registers `vscode://` in a separate hidden launcher, its URL handler, which is exported with it. VS Code never rewrites its link default, so it gets no hidden alias or `xdg-mime` default either. Each app with a scheme rewrites its link default to its own desktop name (`chatgpt.desktop`, `com.anthropic.Claude.desktop`) every time it starts. So dotfiles adds a hidden launcher with that name that opens the box's copy, and points `codex://` and `claude://` at it with `xdg-mime`. If another install already owns that name, such as a host ChatGPT, dotfiles leaves it alone and points the link at the exported launcher instead. Until that install is removed, its own launcher wins on the app's next start. OpenClaw differs: it rewrites a handler file of its own, so its link default stays on the exported launcher ([below](#openclaw)). ChatGPT also registers for `http` and `https`, so after an export dotfiles puts back the host's previous default browser for both.
- **Apt packages:** `libsecret-1-0` is installed alongside, so sign-ins are stored in the host's keyring rather than in plaintext (Comfy's package depends on it already). Anthropic's signing key is checked against its published fingerprint before its repository is added, and so is Microsoft's (`BC52 8686 B50D 79E3 39D3 721C EB3E 94AD BE12 29CF`) before VS Code's (`/etc/apt/sources.list.d/vscode.sources`, in the format Microsoft documents; VS Code's own package then adds no second source). OpenAI's package adds OpenAI's own repository. Comfy's package is pinned to one release, checked against the sha512 that Comfy publishes for it, and adds Comfy's own apt source. If the sum doesn't match, nothing is installed and that app fails; the other apps still install. Apt updates all four: `sudo apt update && sudo apt upgrade` in the box.
- **Blender:** the official x86_64 tarball, pinned to one release and checked against the sha256 that blender.org publishes. If the sum doesn't match, nothing is unpacked and Blender fails; the other apps still install. The download comes from `mirror.blender.org`, the link on blender.org's download page; `download.blender.org` refuses scripted downloads. It unpacks into `~/.local/opt/blender/<version>`, with a `current` link and a launcher that calls `current/blender`. In the box that launcher is exported to the host's menu. On a host without a box, it goes in `~/.local/share/applications`, unless another install already has a `blender.desktop` there. The tarball is in the shared home, so it survives a box rebuild. Blender doesn't update itself. A new release is a new pin in `lib/workstation-apps.tsv`, and older versions stay in `~/.local/opt/blender` until you delete them. Where apt is usable (in the box, or on an Ubuntu or Debian host), dotfiles also installs any of the X11 and OpenGL libraries the official build loads that are missing: `libxi6`, `libsm6`, `libxkbcommon0`, `libxrender1`, `libxxf86vm1`, `libxfixes3` and `libgl1`. On another distro's host, those are left to you. From a terminal in the box, run `~/.local/opt/blender/current/blender`. Nothing is added to `PATH`.
- **Comfy Desktop:** the deb installs under `/opt/Comfy Desktop` in the box. Before its first run, dotfiles sets its folders under `~/ComfyUI` ([below](#comfy-desktop-folders)). dotfiles downloads no models. With `comfyui.modelsDirs` in the settings file it also adds those folders to Comfy's Shared Models ([below](#comfy-desktop-model-folders)). On an Ubuntu host it also puts a corrected copy of Comfy's launcher in `~/.local/share/applications` ([below](#comfy-desktop-dock-icon)).
- **herdr-core (hc):** Herdr's own release archive for this platform, pinned to one version and checked against the sha256 in Herdr's published manifest for it. If the sum doesn't match, or the program doesn't report that version, nothing is installed and `herdr-core` fails; the other apps still install. It goes in `~/.local/bin/herdr-core`, with `hc` linked beside it unless another `hc` is already installed. That is the shared home, so on Bazzite one copy serves the host and the box, and it installs from either. Only a missing copy is installed. A copy already there, from Herdr desktop's installer, from Herdr's own updater or put in place by hand, is left alone, older or newer, because replacing the program under running terminals is Herdr's job. `bin/drift` reports a selected copy older than the pin as `app-outdated`, and one newer than the pin as `app-version`.
- **Herdr desktop:** Herdr's official installer puts it in `~/.local/share/herdr-app`, and Herdr's own updater keeps the app and hc current. On Bazzite (`installTarget = "distrobox"`) it installs and runs in the box, like the Claude and ChatGPT apps: the host menu's "Herdr (on ubuntu-dev)" starts it there and its window is drawn on the host. Its core runs in the box too, so every terminal, agent-menu command, template and `hc run` runs in the box ([below](#herdr-runtime-herdr-core-and-herdr-tui)). On the Bazzite host, `dotfiles apps install herdr-desktop` waits for the box. In the box, every apply:
  - exports the launcher `~/.local/libexec/herdr-box/herdr-app`, which starts Herdr with the box's login shell (distrobox passes the host's `bash`). Herdr opens its terminals and runs its agent menu's commands with that shell.
  - turns the installer's host launcher, `herdr-app.desktop`, into a hidden launcher for the box's copy, so a dock favourite still opens Herdr in the box. If another install owns that name, it is left alone, with a warning.
  - sets Herdr's `core` setting in `~/.config/herdr-app/settings.json` to `~/.local/libexec/herdr-box/herdr-core`. Only that key changes; Herdr writes the rest itself.
- **VS Code:** only with `installTarget = "distrobox"`. It installs in the box and is exported to the host's menu, like the Claude and ChatGPT apps, so its window is on the host while its integrated terminal, git and language tooling run in the box with the box's zsh, Homebrew and Node. Settings and extensions are not managed. On an Ubuntu host or a Mac, `vscode` is never installed or reported as drift; install VS Code yourself there. A host copy on Bazzite (the `visual-studio-code-linux` cask) is never removed by dotfiles: see RUNBOOK §12 step 5.
- **Sunshine and Docker's engine:** the two on the Bazzite host rather than in the box. Sunshine's KMS capture reads the host's display ([below](#sunshine-on-the-bazzite-host)), and Docker's engine is a system service that needs real root, which the rootless box doesn't have ([below](#dockers-engine-on-the-bazzite-host)).
- **Background parts:** an app whose vendor would run its background part as a systemd user service runs it from an XDG autostart entry inside the box instead, so it stays in the box ([R7](#where-things-run)). OpenClaw's gateway is the one such part ([below](#openclaw)), and Infinitary's first mate runs in its window, started at login the same way ([below](#infinitary)).
- **macOS app versions:** the casks follow each vendor's own requirements. For example, `herdr-app` and `comfy` need Apple silicon, and `claude` and `chatgpt` need macOS 13 or later.

There is no separate Codex desktop app to select. OpenAI folded it into the ChatGPT app, and Homebrew retired the `codex-app` cask in favor of `chatgpt`. If `codex-app` is still installed, run `brew uninstall --cask codex-app` before selecting `chatgpt-desktop`. `chatgpt` and `chatgpt-classic` both install `ChatGPT.app`, so keep only one.

### Sunshine on the Bazzite host

Sunshine streams the Bazzite desktop and games to Moonlight clients: the remote-access plan is SSH, then Sunshine, with RDP as the fallback. It runs on the host, as LizardByte's own RPM layered onto the image, because only that package can use KMS capture: KMS needs no on-screen approval, so the host can be reached unattended after a reboot, and it works with NVENC. The Flatpak that `ujust setup-sunshine` installs can't use KMS ([Sunshine's docs](https://docs.lizardbyte.dev/projects/sunshine/latest/md_docs_2getting__started.html): "Flatpak does not support KMS capture"), and Sunshine left the Bazzite image in April 2026.

dotfiles never layers a package. With `sunshine` selected (`dotfiles apps enable sunshine`, from the host or the box) and Sunshine not layered yet, every apply prints the commands for you to run on the host, for the host's Fedora release, and `dotfiles drift` reports `app-missing`:

```sh
sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:lizardbyte:stable.repo https://copr.fedorainfracloud.org/coprs/lizardbyte/stable/repo/fedora-45/lizardbyte-stable-fedora-45.repo
sudo rpm-ostree install Sunshine
systemctl reboot
```

The repo file is the one COPR serves for `dnf copr enable lizardbyte/stable`, under the name that command gives it; rpm-ostree has no `copr` command. The package name is case-sensitive. RUNBOOK §14 has the whole first setup.

Once Sunshine is layered, every apply, from the host or the box (through `distrobox-host-exec`):

- sets these keys in `~/.config/sunshine/sunshine.conf` and leaves every other line, so the web UI's own settings stay: `capture = kms`; when an NVIDIA driver is loaded (`/proc/driver/nvidia/version`), `encoder = nvenc`, `nvenc_preset = 4` (NVENC's P4, a better picture at the same bitrate than Sunshine's default, the fastest P1, for a little more encode time) and `nvenc_spatial_aq = enabled` (more bits to flat areas such as dark scenes and gradients, so they band and block less), otherwise the encoder and its settings are Sunshine's choice; `nvenc_twopass`, `nvenc_vbv_increase` and `max_bitrate` stay at Sunshine's defaults; `upnp = disabled`, so Sunshine never asks the router to open ports; and `origin_web_ui_allowed = lan`, so the web UI only answers private and link-local addresses, which include the tailnet's `100.64.0.0/10`. Streaming stays on the LAN and the tailnet: never forward its ports to the internet. Sunshine reads the file at start, so when apply changes it while Sunshine runs, it prints `systemctl --user restart app-dev.lizardbyte.app.Sunshine.service` for you to run when no one is streaming; it never restarts Sunshine itself.
- keeps Sunshine's app list, `~/.config/sunshine/apps.json`, to two apps, the tiles Moonlight shows: **Desktop** and **Steam Big Picture**, both at the resolution the Moonlight client asks for, so a 16:9 TV or phone gets a full screen instead of a letterboxed ultrawide. Steam Big Picture is Sunshine's own entry, kept as it is in the file apart from its prep commands: the display switch is put first, ahead of Steam's own close-on-undo entry, so the display changes before Steam's detached launch (Sunshine runs every prep command before it starts the app) and Big Picture sizes itself to the new mode. It replaces Sunshine's sample **Low Res Desktop**, whose `xrandr` command does nothing on the GNOME Wayland session, and the earlier **Desktop (1080p)** and **Desktop (match client)** tiles. Each tile's display prep command runs `~/.local/libexec/dotfiles/sunshine-display match` before the stream: it reads the client's `SUNSHINE_CLIENT_WIDTH`, `SUNSHINE_CLIENT_HEIGHT` and `SUNSHINE_CLIENT_FPS`, which Sunshine sets for prep commands, asks GNOME's `gdctl` for the enabled monitor, remembers its current mode (refresh rate included), scale and rotation in `$XDG_RUNTIME_DIR`, and switches it to its mode of exactly that size, for this session only: the one whose refresh rate rounds to the client's frame rate, or else the fastest at that size. When the stream ends, `sunshine-display restore` puts back what it remembered. GNOME doesn't count a stream's gamepad input as activity, so on every stream, whatever happens to the display, `match` also starts `gnome-session-inhibit --inhibit idle:suspend --inhibit-only` in its own session (Sunshine waits for the prep command to finish, so the inhibitor is detached from it) and keeps its PID in `$XDG_RUNTIME_DIR`: the host doesn't blank, lock or suspend during gamepad-only play. `restore` stops it, so GNOME goes idle as usual after the stream. If a stream ended without its undo, the next `match` stops the inhibitor it left first, and only a PID whose command line is still that inhibitor is ever killed. Without `gnome-session-inhibit`, `match` says so and the stream still starts. No monitor name or resolution is written in: if the monitor has no mode of exactly the client's size (a 4K request on a monitor without 4K) or is already in that mode, or more than one monitor is on (`gdctl set` would turn the others off), or `gdctl` or the client's size is missing, the display stays as it is and the stream starts at the native resolution. Nothing is scaled or picked by nearest size. The file's `env` block (Sunshine's default adds `~/.local/bin` to `PATH`) and any other top-level keys are kept. Apps added in the web UI are replaced on the next apply; drift reports `app-config` with `apps.json changed`. Sunshine reads the list at start, so after a change it shows the new tiles on its next start, or when you restart it (the same restart line as above).
- enables and starts the package's user service, `app-dev.lizardbyte.app.Sunshine.service`, if it isn't enabled, but only once the web UI's admin login is set: `~/.config/sunshine/sunshine_state.json` has a `username` and a `password`. Until then the first visit to the web UI would let any device on the LAN choose the login, so apply leaves the service as it is and prints `sunshine --creds <username> <password>` for you to run on the host, then `dotfiles apply` again; drift reports `app-config` with `Sunshine credentials unset`.

A Sunshine older than 2026.914.233613 is never configured or started: that release is the first with every 2026 security fix, the last of them for Linux GUI modules running with the binary's `cap_sys_admin`. Apply prints `sudo rpm-ostree upgrade`, then a reboot, and drift reports `app-version`. A Flatpak Sunshine (`dev.lizardbyte.app.Sunshine`) or Homebrew's `homebrew.sunshine` service on the host would compete for the same ports: apply names it, and drift reports `app-vendor`, with `ujust setup-sunshine uninstall` to remove it. The web UI's login and the paired Moonlight clients are yours to set (RUNBOOK §14). dotfiles never runs `rpm-ostree`, `sudo` or a reboot, never stops Sunshine, and never removes another copy.

On a `host` machine (macOS, an Ubuntu VM) and on a host without rpm-ostree, `sunshine` is skipped.

### Docker's engine on the Bazzite host

`docker-engine` declares three things for the host: Docker's packages, `docker.service` enabled, and you in the `docker` group. All three need root, so dotfiles only prints them, as one command. With `docker-engine` selected (`dotfiles apps enable docker-engine`, from the host or the box) and any of the packages missing, every apply prints this, and `dotfiles drift` reports `app-missing`:

```sh
sudo sh -c 'curl -fsSL -o /etc/yum.repos.d/docker-ce.repo https://download.docker.com/linux/fedora/docker-ce.repo && rpm-ostree install --idempotent docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin && { grep -q ^docker: /etc/group || getent group docker >> /etc/group || groupadd --system docker; } && usermod -aG docker "$SUDO_USER" && ln -sf /usr/lib/systemd/system/docker.service /etc/systemd/system/multi-user.target.wants/docker.service'
systemctl reboot
```

It is safe to run again, and Docker is running and yours to use after that one reboot. Two parts differ from Docker's own steps, because the group and the service are set while the new packages aren't in the running image yet:

- **The group** is created in `/etc/group` first. A layered package's group lands in `/usr/lib/group`, and there `usermod -aG docker` succeeds without adding anyone.
- **The service** is enabled by the link `systemctl enable` would make, since `systemctl` refuses a unit that isn't installed yet.

Once the packages are layered, every apply only checks the host. If the service is off or you aren't in the group, as after layering Docker by hand, it prints the command for that part, and drift reports `app-service` or `app-config`.

What it changes on the host:

- **The `docker` group is root on the host:** any member, and any program a member runs, agents in the box included, can start a container that owns the machine.
- **Published ports skip the firewall:** Docker opens them itself, so `-p 8080:80` answers the whole LAN. `-p 127.0.0.1:8080:80` keeps a port on this machine.
- **Image updates wait for Docker's repository:** it is per Fedora release, so when Bazzite moves to a new one, updates fail until Docker publishes for it, or until you remove the layer.
- Podman, and the box that runs on it, stay as they are.

Docker updates with the host image: `sudo rpm-ostree upgrade` and a reboot. GPU access for its containers is not set up. RUNBOOK §16 has the first setup, how to use the engine from the box, and how to remove it. On a `host` machine and on a host without rpm-ostree, `docker-engine` is skipped.

### Herdr runtime: herdr-core and Herdr TUI

herdr-core (`hc`) is the target Herdr runtime for the agent setup. Herdr TUI, the `herdr` command from `herdr-cli`, stays installed and configured during the move, so both work side by side; nothing here removes it or its `~/.config/herdr`. Its retirement is a later change.

On Linux, select both: `dotfiles apps enable herdr-cli herdr-core`. The catalog has hc for x86_64 only. That gives every x86_64 Linux machine the same pinned `hc`, a Bazzite desktop and an Ubuntu VM alike, from the same catalog row and checksum. On macOS, `hc` comes with Herdr desktop, so the catalog has no macOS route for it.

How Bazzite's host and box split:

- **One binary.** `~/.local/bin/herdr-core` is in the shared home, so the host and the box run the same `hc`, installed once from either side.
- **The core runs in the box.** Herdr desktop runs in the box and starts its core there through `~/.local/libexec/herdr-box/herdr-core`, its `core` setting. Starting hc in the box isn't enough on its own. hc starts its core and terminal holders as systemd user units whenever `$XDG_RUNTIME_DIR/systemd/private` exists. The box shares the host's `/run/user/$UID`, so those units, and every terminal, would run on the host. The wrapper gives hc a private runtime dir, `/run/user/$UID/herdr-box`, which has no such socket. hc then uses its own no-systemd mode and runs the core and its terminals as plain processes in the box. The core's socket is `/run/user/$UID/herdr-box/herdr-core/default.sock`.
- **The box's zsh.** It puts `~/.local/libexec/herdr-box` (the wrapper as `herdr-core` and `hc`) first on `PATH`, so a box `hc` that finds no core starts it in the box, never on the host. In a Herdr terminal, it gives back the real runtime dir and the Wayland display that hc leaves out without it. Herdr runs its agent menu's commands in an interactive zsh, so they get the same fix.
- **`~/.config/herdr-core/config.toml`** sets `shell = ["/usr/bin/zsh"]`, the box's zsh. The host has no `/usr/bin/zsh`, so a core that ends up on the host fails to open terminals instead of quietly opening host shells.
- **What it costs.**
  - It relies on how hc decides whether systemd is there.
  - The core has no systemd supervision: it lives as long as the box, and stops with it at logout or shutdown. Kept terminals come back as shells at the next start, as after any stop.
  - On the host, `~/.local/bin/hc` is still the plain binary, and with no core running it starts one **on the host**. From the host, use `~/.local/libexec/herdr-box/hc`, which re-enters the box, or run `hc` in the box.
  - `dotfiles drift` reports a Herdr desktop or core running on the host (below).

### Moving an existing host app into the box

A desktop app already installed on the Bazzite host (for example the `chatgpt-linux` cask) keeps working, but it owns the app's launcher name. To move it into the box:

1. Quit the host app.
2. Uninstall it the way it was installed (for the cask, `brew uninstall --cask chatgpt-linux` on the host). That removes its launcher and icon.
3. Run `dotfiles apply` in the box. It installs the app there, exports it, and points the app's link default at the box.

Never run `distrobox-export --app <app> --delete` while a host launcher with the same name exists. distrobox deletes both `<box>-<app>.desktop` and the un-prefixed `<app>.desktop`, along with its icons, and those may be the host install's only copies. dotfiles never calls `--delete`.

### Obsidian

Obsidian is for notes in Markdown vaults and for storyboards on its built-in Canvas (`.canvas` files); Canvas is a core feature, so nothing beyond the app is installed. To add it, run this in the box on Bazzite (or on an Ubuntu host, or on macOS):

```sh
dotfiles apps enable obsidian
```

On Linux it is Obsidian's own `.deb` from its GitHub release, pinned to one version and checked against the sha256 GitHub publishes; if the sum doesn't match, nothing is installed. It appears in the host's menu as "Obsidian (on ubuntu-dev)". Obsidian sets itself as the `obsidian://` handler (`md.obsidian.Obsidian.desktop`) every time it starts, so it gets the same hidden alias and `xdg-mime` default as ChatGPT and Claude (above). Obsidian has no apt source and updates itself from inside the app, so the pin only sets the first install, and drift never reports it outdated. Open your existing vaults with "Open folder as vault"; in the box, the home folder is the host's, so vaults there open as they are. dotfiles creates no vault and writes no Obsidian settings, plugins or themes: vaults and each vault's `.obsidian` folder are yours.

### Infinitary

Infinitary is a desktop app with a first mate that plans work and a crew of AI coding agents ([source](https://github.com/infinitary-labs/infinitary-apps), MIT). It is in the `agents` set but off by default. To add it, run this in the box on Bazzite (or on an Ubuntu host):

```sh
dotfiles apps enable infinitary
```

On Linux it is Infinitary's own `.deb` from getinfinitary.com, pinned to one version and checked against the sha256 its downloads page publishes; if the sum doesn't match, nothing is installed. It installs under `/opt/infinitary`, with `infinitary` and `infinitary-axi` on the box's path, and appears in the host's menu as "Infinitary (on ubuntu-dev)", so its agents run with the box's tools. It registers no link scheme, so it gets no hidden alias or `xdg-mime` default. Nothing is installed on the Bazzite host itself, apart from its menu icon: the package ships that only as a 1024x1024 PNG, a size the hicolor icon theme does not index, so the menu would show a broken icon. Each `dotfiles apply` puts the app's own SVG (`/opt/infinitary/resources/self-source/.claude/skills/infinitary-design/assets/app-icon.svg`) at `~/.local/share/icons/hicolor/scalable/apps/infinitary.svg`, or, for a version without that file, the PNG in the indexed `512x512` folder, and refreshes the icon cache if there is one.

In the box on Bazzite the first mate runs in Infinitary's window, not as a service. A window started with no first mate running normally starts one in the background through `systemctl --user`, but from the box that reaches the host's user manager: the window writes a host unit, `~/.config/systemd/user/com.getinfinitary.infinitary.run.service`, whose `ExecStart` is the box-only `/opt/infinitary/resources/launcher/infinitary`. The host fails it (`203/EXEC`) and retries every 10 seconds forever, the first mate never starts, every setting reads "Could not load this setting", and the window says the first mate "stopped without saying why". So the exported launcher also passes Chromium's `--user-data-dir` with Infinitary's usual data folder, as an absolute path (`$XDG_CONFIG_HOME/infinitary`, else `~/.config/infinitary`). Infinitary starts no service for a folder named that way, and the window runs its first mate itself, on the same folder. Each `dotfiles apply` keeps the flag in the launcher and, if it finds that host unit pointing at a program the host can't run, stops it and removes it (only that unit; on an Ubuntu host, where the program exists, the unit is left alone). What this means in the box:

- **The first mate stops when the window quits**, unless Infinitary's tray icon keeps the window's process running. There is no background run that outlives the window and no restart after a crash.
- **Infinitary starts at login from dotfiles' own autostart entry.** Each apply in the box writes `~/.config/autostart/ubuntu-dev-infinitary.desktop` (under `$XDG_CONFIG_HOME` if that is set) with the exported launcher's command, so the window, and with it the first mate, starts in the box at login; closing the window keeps it in the tray. Leave Infinitary's own Settings > Start at login **off**: it writes `~/.config/autostart/infinitary.desktop` with the box-only `/opt/infinitary` launcher and no data folder, which the host's session can't start (and which, run in the box, would bring back the host unit above). Because dotfiles' entry has another name, Settings shows Start at login as off. `dotfiles drift` reports the app's own entry as `app-autostart`.
- **Secrets confirmation is unavailable.** The box has no system bus, and the host's polkit doesn't know Infinitary's approval action, so Infinitary treats this computer as one that can't confirm you: crew uses of a secret need a saved Allow or an approving Mac or phone. Sign-ins themselves work, stored in the host's Secret Service.

Infinitary has no apt source. On an Ubuntu host it updates itself from inside the app (electron-updater downloads the newer `.deb` and installs it with `pkexec`), so the pin only sets the first install; like Obsidian, a self-updated copy is newer than the pin and drift never reports it outdated. In the box the in-app update most likely can't install: the box has no `pkexec` and no system bus. There a new version comes from bumping the pin. dotfiles installs the pinned package only when Infinitary is missing, so to move a copy already in the box to a new pin, run `sudo apt-get remove infinitary` in the box and then `dotfiles apps install infinitary`. Removing the package leaves `~/.config/infinitary` as it is.

Diagnostics default off. The launcher dotfiles manages starts Infinitary with `INFINITARY_TELEMETRY=0`, which Infinitary reads at start to empty its diagnostics destination, so no diagnostics are built or sent from the first launch on. In the box on Bazzite, the exported launcher's `Exec` runs the app through `env INFINITARY_TELEMETRY=0` inside the box. On an Ubuntu host, dotfiles writes `~/.local/share/applications/infinitary.desktop` (marked `X-Dotfiles-Env-Of`), a copy of the package's launcher with the same `env` prefix; it shadows the package's own launcher in the menu and survives the app's self-updates. Each `dotfiles apply` rewrites both. A launcher with that name that dotfiles didn't write is left alone, with a warning. The managed zsh config (`~/.config/zsh/dotfiles.zsh`) also exports `INFINITARY_TELEMETRY=0` on both OSes, unless you already set it, so starting `infinitary` from a terminal has diagnostics off too. On macOS the app you install yourself starts from Finder or the Dock without that shell, so turn diagnostics off in Settings > General > Sharing there.

Two things the variable doesn't do:

- **The update check's daily and monthly active mark still goes out.** Infinitary has no switch for it: the first update check each day and each month says it is the first, so Infinitary Labs can count computers. It carries no ID.
- **The Settings > General > Sharing switch can't turn diagnostics back on while the variable is set.** Infinitary's own docs say the variable empties the destination whatever the switch says. To share diagnostics, start Infinitary without the variable, for example `env -u INFINITARY_TELEMETRY infinitary` from a terminal, and turn the switch on there. Turning the switch off works with or without the variable.

On macOS there is no Homebrew cask, so it is not managed: install the universal DMG from the downloads page yourself, and turn diagnostics off in Settings as above. dotfiles sets up no Infinitary account, sign-in, subscription or agent.

### OpenClaw

> **Deprecated, gone in core v2.0.0.** This whole section, the `openclaw` app row, `dotfiles openclaw` and `lib/openclaw.sh` and `lib/openclaw-backup.sh` leave core in v2.0.0. Until then nothing changes in behaviour; see [OpenClaw is deprecated](#openclaw-is-deprecated).

OpenClaw is an AI agent gateway with a desktop app ([docs](https://docs.openclaw.ai/platforms/linux), MIT). The app is a Tauri tray app, the "Linux companion": it opens a local Gateway's Control UI. It is in the `agents` set but off by default, Linux x86_64 only, and has no macOS row. To add it, run this in the box on Bazzite (or on an Ubuntu host):

```sh
dotfiles apps enable openclaw
```

dotfiles downloads OpenClaw's own Ubuntu package from its GitHub release (`v2026.12.21`), checks it against the sha256 in that release's `SHA256SUMS.linux-app.txt`, and installs it with apt as `open-claw`. If the sum doesn't match, nothing is installed. The download is about 470 MB. It installs `/usr/bin/openclaw-desktop` and the app's bundled runtime and CLI installer under `/usr/lib/OpenClaw`. In the box it is exported to the host's menu as "OpenClaw (on ubuntu-dev)", like every other box app, so its agents run in the box with the box's tools.

**Emoji.** Apply also puts Noto Color Emoji (`NotoColorEmoji.ttf` from noto-emoji `v2.051`, checked against a pinned sha256) in `~/.local/share/fonts`, for new and existing installations, from the host or the box. It needs no root and installs no font package in the box; restart OpenClaw to see it. A copy already there is left as it is.

**Link handler.** The app registers `openclaw://`. When it starts, it writes its own handler launcher, `~/.local/share/applications/openclaw-desktop-handler.desktop`, which runs the box-only `/usr/bin/openclaw-desktop` and so can't open links on the host. Each apply turns that file into a hidden launcher for the box's copy, as for ChatGPT and Claude ([Platforms](#platforms)), but points `openclaw://` with `xdg-mime` at the exported launcher, `ubuntu-dev-OpenClaw.desktop`, which the app doesn't rewrite: the app may write its handler file again when it starts, and links would then fail on the host until the next apply. A handler with that name from another install is left alone, with a warning.

**NVIDIA.** OpenClaw 2026.12.10's WebKit leaks file descriptors under NVIDIA's driver and crashes within seconds of starting ([openclaw/openclaw#216837](https://github.com/openclaw/openclaw/pull/216837)). When an NVIDIA driver is loaded (`/proc/driver/nvidia/version`), the exported launcher starts the app with `env WEBKIT_DISABLE_DMABUF_RENDERER=1` inside the box, and so does its hidden handler. On an Ubuntu host, dotfiles writes `~/.local/share/applications/OpenClaw.desktop` (marked `X-Dotfiles-Env-Of`), a copy of the package's launcher with the same `env` prefix. Each apply keeps this in step and takes the variable out again when no NVIDIA driver is loaded. Releases after the fix set the variable themselves, and they keep a value that is already set.

**The gateway runs in the box, from an autostart entry, never as a service.** The desktop app can't run the Gateway itself: on Linux it hands install, start, stop and restart to a CLI-managed systemd user service, `openclaw-gateway.service`. In the `ubuntu-dev` box, `systemctl --user` reaches the **host's** user manager through the shared `/run/user/$UID`, so that service would run the Gateway on the host, with the host's programs, not the box's. The app does attach to a Gateway that is already healthy before it tries any service change. So on Bazzite (`installTarget = "distrobox"`) dotfiles writes an XDG autostart entry, `~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` (under `$XDG_CONFIG_HOME` if that is set), that starts the Gateway inside the box at login:

```ini
[Desktop Entry]
Type=Application
Name=OpenClaw Gateway (on ubuntu-dev)
Comment=Starts the OpenClaw Gateway inside the ubuntu-dev box at login (no systemd service)
Exec=/usr/bin/distrobox-enter -n ubuntu-dev -- env TMPDIR=/home/<you>/.openclaw/tmp OPENCLAW_INTERNAL_WORKER_TMPDIR=/home/<you>/.openclaw/tmp/openclaw /home/<you>/.openclaw/bin/openclaw gateway run
Path=/home/<you>
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
```

The app then attaches to that Gateway and pairs itself, and the agents' commands run where the Gateway runs: in the box. The entry is written only once the CLI is in `~/.openclaw/bin/openclaw` (step 1 below), and rewritten whenever it differs. `TMPDIR` is needed: in the box `/tmp` is owned by the host's root, which the box sees as `nobody`, and OpenClaw refuses it for plugin work (`temp workspace directory "/tmp" has an untrusted owner uid 65534`). Some OpenClaw paths, such as `doctor` maintenance and worker temp folders, ignore `TMPDIR` and use `OPENCLAW_INTERNAL_WORKER_TMPDIR`, else `/tmp/openclaw`, and hit the same refusal, so the entry sets that variable too. `~/.openclaw/tmp` is an owner-only folder; dotfiles creates it if it is missing. OpenClaw creates its own `~/.openclaw/tmp/openclaw` inside it, also owner-only. When you run `openclaw` commands such as `doctor` or `plugins update` from a box shell, set both the same way: `env TMPDIR=$HOME/.openclaw/tmp OPENCLAW_INTERNAL_WORKER_TMPDIR=$HOME/.openclaw/tmp/openclaw ~/.openclaw/bin/openclaw doctor`. On an Ubuntu host none of this applies: the app's own local setup and its service run on the same machine as the app, as OpenClaw intends.

What this means on Bazzite:

- **The Gateway starts once at login.** Nothing restarts it after a crash. To start it now, without logging in again, run on the host: `gio launch ~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop`. To stop it, end the `openclaw … gateway run` process; there is no service to stop.
- **The Gateway starts in your home folder.** The entry's `Path` sets it for login and for `gio launch` from any folder. A Gateway keeps the folder it started in, and its helpers fail once that folder is renamed or removed. A Gateway that is already running keeps its folder: after `dotfiles apply` has rewritten the entry, stop it and start it again.
- **Start the Gateway before you open the app.** If the app opens with no Gateway running (a login race, or a crash), it goes to service management. With a saved config it doesn't set anything up on its own, but a click on **On this computer** or **Install service** registers a host service. Start the entry, then reopen the app.
- **Never use the app's or the CLI's service actions:** **On this computer**, **Install service**, **Use bundled runtime…**, `openclaw gateway install`, `openclaw node install` or `openclaw connect --service`. From the box, each writes a host unit. `dotfiles drift` reports any such unit as `app-service`.

**Updates.** OpenClaw has no apt source, so a new version comes from moving the pin (the version, URL and sum in `apt_recipe`, `lib/workstation-apps.sh`, from that release's `SHA256SUMS.linux-app.txt`; stable tags only). dotfiles installs the pinned package only when OpenClaw is missing, so to move a copy already in the box to a new pin, run `sudo apt-get remove open-claw` in the box and then `dotfiles apps install openclaw`. Removing the package leaves `~/.openclaw` as it is.

**Drift.** On Bazzite, whether or not `openclaw` is selected, `dotfiles drift` reports `app-service` for `openclaw-gateway.service` or any `openclaw-node*.service` in `~/.config/systemd/user`: on the host, `systemctl --user disable --now <unit>`, then delete the file. For a selected `openclaw`, it reports `app-autostart` when OpenClaw is exported but the Gateway's autostart entry is missing. Disabling `openclaw` leaves that entry, so it still starts the Gateway at login; drift then reports it as `app-autostart` with the `rm` that removes it.

#### OpenClaw is deprecated

Core v2.0.0 removes OpenClaw: the `openclaw` catalog row and its box steps (launcher, gateway autostart), `dotfiles openclaw` (`check`, `apply`, `backup`, `restore-drill`), `lib/openclaw.sh`, `lib/openclaw-backup.sh`, the `openclaw.policyDir` settings key and [the backup guide](openclaw-backup.md). OpenClaw is one person's setup, not part of a generic terminal and agent CLI environment, so it moves to an [extension](extensions.md). Until v2.0.0 everything keeps working. Three things are new:

- Every `dotfiles apply` (or `chezmoi apply`) with `openclaw` selected prints one line on stderr: `openclaw: deprecated; core v2.0.0 drops the app row, the dotfiles openclaw command and lib/openclaw*.sh. Carry them in an extension instead (docs/workstation-apps.md#openclaw-is-deprecated)`.
- Every `dotfiles openclaw` run of core's copy prints a similar line on stderr, then runs as before.
- **An extension can take the command over now.** Core's other commands always win, but `openclaw` is the exception: when a listed, fetched extension declares `openclaw` in its manifest, `dotfiles openclaw` runs that extension's `bin/dotfiles-openclaw` and core's copy stays unused. With none declaring it, core's copy runs. `dotfiles check` and `dotfiles help` say which one runs.

**Moving the app id.** An extension's rows show as `<extension>/<id>`, so an extension that carries OpenClaw lists its row as `<extension>/openclaw`, next to core's `openclaw`, and an extension row does not replace core's. The release that carries OpenClaw therefore ships a one-line selection change instead: `dotfiles apps disable openclaw`, then `dotfiles apps enable <extension>/openclaw`. Run `dotfiles apply` after. The disable also drops core's `openclaw` row from what apply installs, so the deprecation line stops. Do the two steps before upgrading to core v2.0.0, which removes the `openclaw` row; a selection that still names it is reported as retired and skipped, never failing the apply.

What to do before moving to core v2.0.0:

- **You keep using OpenClaw:** move the policy folder, the backup commands and the app row to an extension that declares `openclaw`, switch the selection as above, then upgrade core. The app, its gateway autostart entry and your `~/.openclaw` folder are left as they are.
- **You no longer want it:** `dotfiles apps disable openclaw`, then `dotfiles apply`. Remove the app yourself with its own uninstaller.
- **You never selected it:** nothing to do.

#### Configuration as code

> **Deprecated, gone in core v2.0.0.** See [OpenClaw is deprecated](#openclaw-is-deprecated).

dotfiles can hold a declared, non-secret part of OpenClaw's configuration and report or push the difference. It is off until a policy folder exists, and it never runs from `dotfiles apply` or `chezmoi apply`: you run it.

| Lane | What | Where it lives |
|---|---|---|
| **Managed in code** | The config paths and values and the agent entries the policy folder declares, and each agent's role brief (its workspace `AGENTS.md`) | The policy folder, kept in a repository of your own (an extension). This repo holds only the mechanism |
| **OpenClaw-owned** | `openclaw.json` as a whole, every key the policy does not declare, OpenClaw's own `meta` stamps and its `.bak` ring, sessions and threads, agent stores, workspace contents | On the machine, never in Git. They change under OpenClaw's own writes (the app, `openclaw config set`, upgrades), so they are backed up, not declared |
| **Secrets** | The gateway token, provider keys and sign-ins, device pairing | Never in the policy folder or Git. A policy with a secret-looking leaf is refused |

**The policy folder** is the settings key `openclaw.policyDir` ([settings](settings.md#keys)), default `~/.config/dotfiles/openclaw/`. No folder: both commands print nothing. It holds:

- `policy.json`: `{"schemaVersion": 1, "config": {...}, "agents": {"<id>": {...}}}`. `config` is a nested object of the paths and values you declare; `agents` is keyed by agent id and lands at `agents.entries.<id>`. Only declared leaves are compared, an array counts as one leaf, and every other key is ignored. A declared single value where OpenClaw holds an object is a conflict: the row names the path only, and `apply` leaves the object alone (declare its members instead). A policy is refused (one `openclaw-policy-refused` row, and `apply` writes nothing) when a leaf is `null` (a merge patch would delete the key), a path segment looks like a credential (`token`, `password`, `secret`, `apiKey`, `credential`; `maxTokens` and other plural `tokens` are fine), a value is an inline credential (a URL with a password, an `sk-`, `ghp_` or `Bearer ` value), or `env.vars.OPENCLAW_CONFIG_READONLY` is declared, which OpenClaw ignores there.
- `roles/<id>.md`: the brief for agent `<id>`, compared with that agent's workspace `AGENTS.md` (in the roster as it is now: the agent's `workspace`; for the only agent, `agents.defaults.workspace` else `~/.openclaw/workspace`; else `agents.defaults.workspace/<id>`, else `~/.openclaw/workspace-<id>`; two agents with briefs and one destination are reported, not written). From outside the box only workspaces under your home folder, which the box shares, are read or written; any other workspace is reported, and its brief is managed inside the box.

**`dotfiles openclaw check`** reads each declared top-level section with `openclaw config get <section> --json` inside the box (a redacted snapshot; it never reads `openclaw.json` or its backups and never calls the gateway) and writes nothing. It never starts a stopped box: from outside, it runs the CLI with the container manager's `exec` (never `distrobox-enter`, which starts a box), so a box that is not running is an `openclaw-probe-failed` row. Where the app is installed comes from `chezmoi data`; if that cannot be read, or the settings name no policy folder, that is a probe-failed row too, never a guess at the host CLI. It accepts exactly one JSON document per read (`false` and `null` are values; an empty or doubled answer is a failure) and stops at the first CLI or box failure with one row. It prints the same rows `dotfiles drift` shows, exit 1 when there are any:

- `openclaw-policy <path>`: a declared leaf differs, with the value found and the value declared.
- `openclaw-agent <id> missing`, `openclaw-agent <id> extra`: a declared agent is absent, or an agent the policy does not declare exists (a policy with no `agents` table reports neither).
- `openclaw-role <id>`: the brief differs from, or is absent in, the agent's workspace.
- `openclaw-policy-refused`: the policy is unusable (above).
- `openclaw-probe-failed`: the CLI or the box could not be reached, or answered something that is not JSON. That is never a pass: nothing was compared.

**`dotfiles openclaw apply [--add-missing] [--roles]`** builds a patch of only the differing declared leaves, runs `openclaw config patch --file <patch> --dry-run --json`, and goes on only when the dry run says `ok`. It first reads the gateway's endpoint from `openclaw status --json` and goes on only for the CLI's own local route (local mode, a loopback URL that is not configured, overridden or a tunnel to a remote gateway), and both gateway calls are bound to it with `--expect-url`, so a remote or changed destination is refused. It then takes the gateway's own redacted snapshot and revision hash (`openclaw gateway call config.get --admin --json`, the full redacted view rather than the public one), compares every declared section in that snapshot with the CLI's own reading of it (and stops, writing nothing, if any differs or is missing, which catches a limited snapshot and a gateway or profile other than the one the CLI reads, as far as the declared sections show it, and also if the config file the gateway names is not the one the dry run used), and sends the patch with `openclaw gateway call config.patch --admin --json` and that hash as `baseHash`. That call goes only to a running gateway, which rejects a stale hash, so a write never falls back to the CLI editing `openclaw.json` itself and never lands on settings other than the ones compared; if no gateway answers, or none gives a hash and snapshot, nothing is written. A refused write is reported as saved but not applied only when the gateway's receipt says so; otherwise it is reported as unconfirmed, so run `dotfiles openclaw check`. An array is replaced whole (`replacePaths`), and the preview names paths, never values. It never restarts the gateway, so it writes only paths OpenClaw documents as applying without a restart (agents, models, tools, skills, sessions, messages, hooks, cron, and similar; see [Config hot reload](https://docs.openclaw.ai/gateway/configuration/hot-reload)), and a new agent only when every leaf of its entry is such a path. A declared change anywhere else (for example `gateway.port`, `gateway.bind`, `gateway.reload`, `tools.gatewayPolicy`, `plugins`, `env.vars`, or `channels`) is left unapplied and reported, still shown as drift, for you to change and restart yourself. A change to an auth mode (`gateway.auth.mode`) is left unapplied too, because the pinned CLI can drop a saved password or token when the mode changes, and saved credentials are not managed here. An apply that leaves a held change or a conflict exits 1. A missing agent that needs `--add-missing`, or a brief that needs `--roles`, is only reported (exit 0): those are choices you make with the flag. It counts a write as confirmed only when the gateway's receipt says `ok: true`, and reports it as saved, with a pending restart or a restart the receipt says is required meaning the change is not yet active, or only as acknowledged (`dotfiles openclaw check` reads saved settings, not whether they are active); it also prints any billing-route warnings. It never deletes an agent: an extra agent is only reported. A missing declared agent is added only with `--add-missing`. A role brief is written only when the workspace has none, and replaced only with `--roles`; it is written to a temporary file in the workspace, never through a link or onto a folder, keeps an existing brief's permissions, and is published without overwriting unless `--roles` was given; if the destination turns into a folder or a link meanwhile, nothing is published into or through it (the final step is a single link or rename of the exact file, so `perl` is needed). An agent the gateway did not confirm in the roster after the write gets no brief, and a failed write is a nonzero exit. Read the dry run's reasons on a refusal; nothing has been written.

**Backup.** `dotfiles openclaw backup` makes a verified archive and `dotfiles openclaw restore-drill` proves it restores; neither is scheduled by dotfiles. [docs/openclaw-backup.md](openclaw-backup.md) has the scope, what OpenClaw leaves out and how to activate a restore, and `dotfiles drift` reports `openclaw-backup` and `openclaw-restore-drill`.

#### First run (by hand)

dotfiles sets up no model provider, key, plugin, channel, phone access or password manager. On Bazzite, do the first run this way, so nothing registers a host service:

1. **CLI.** In the box, if `~/.openclaw/bin/openclaw` isn't there yet: `/usr/lib/OpenClaw/install-cli.sh --runtime-only`. That installs the CLI and its private Node runtime in `~/.openclaw` with no Gateway probe, service change or onboarding. Don't open the app first on a machine with no OpenClaw config: its automatic local setup registers the Gateway as a host service.
2. **Autostart entry.** In the box: `dotfiles apply`. It writes the Gateway's autostart entry.
3. **Config.** If there is no OpenClaw config yet (`~/.openclaw/openclaw.json`), onboard in the box without a service: `~/.openclaw/bin/openclaw onboard --mode local --skip-daemon` (`--no-install-daemon` is the same flag). Keep the Gateway on loopback with token auth: don't bind it to the LAN and don't open it with Tailscale Funnel.
4. **Start the Gateway.** On the host: `gio launch ~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` (or log out and in). Check it in the box:
   ```sh
   ~/.openclaw/bin/openclaw gateway status   # Connectivity check: ok; "Service unit not found" is expected
   dotfiles drift                            # no app-service or app-autostart line for openclaw
   ```
   It listens on loopback port 18789.
5. **Open the app.** Open "OpenClaw (on ubuntu-dev)" from the menu, or open `http://127.0.0.1:18789/` in a browser. The app attaches to the running Gateway and pairs itself: it starts with the shared token, then stores a device token the Gateway issues. Closing its window keeps it in the tray.
6. **Model route.** Choose how agents reach a model, in `openclaw onboard` or the Control UI: for example the Claude CLI on your Claude subscription (Claude Code is in the shared `~/.local/bin`), an API key, OpenAI sign-in or a key, or a LiteLLM virtual key. For an API key, set a spend cap in that provider's console first, and pick a provider whose terms say it does not train on what you send. The key is yours to paste; the Gateway keeps it in an owner-only file and the system keyring. Never commit it or put it in this repo.
7. **Devices.** Pair other browsers and devices one at a time. A browser opening the Control UI needs its own approval: in the box, run `~/.openclaw/bin/openclaw devices list`, then `openclaw devices approve <request id>` for the ID the page shows. If a browser has an old device token, clear that site's data first. Approve only your own devices.
8. **Workspace.** Give the agents only the project folder they should use, for example `~/Creative`, in the app's workspace or permissions settings. Don't give them all of your home folder.

Optional, one at a time, after the first run:

- **Comfy.** OpenClaw's `comfy` plugin talks to Comfy Desktop on `127.0.0.1:8000`, which the box shares with the host, so it works once Comfy runs. After Comfy's first run (`~/ComfyUI` and a model), export an **API-format** workflow into the agent's folder, then set `plugins.entries.comfy.config.image` (`workflowPath`, `promptNodeId`, `outputNodeId`) with `openclaw config set`. If a plugin update fails on `/tmp`, the Gateway was started without the entry's `TMPDIR` and `OPENCLAW_INTERNAL_WORKER_TMPDIR`: restart it from the entry and run `openclaw plugins update comfy` with both set, as above.
- **Blender over MCP.** Save an MCP server named `blender` (`openclaw mcp add`) that runs the box's `uvx`: `/home/linuxbrew/.linuxbrew/bin/uvx --from mcp-for-blender==2.5.2 mcp-for-blender`, with `DISABLE_TELEMETRY=1`, `BLENDER_MCP_DISABLE_TELEMETRY=1`, `BLENDER_HOST=127.0.0.1` and `BLENDER_PORT=9876` in its environment. Install its add-on in Blender's user add-ons (`~/.config/blender/<version>/scripts/addons`) and enable it; the server reaches Blender while Blender is open.
- **A dedicated agent.** For example `openclaw agents add creative-lead --workspace ~/Creative/pilots/<project>`. Writing only inside that folder is an instruction to the agent, not an enforced limit, unless you also restrict its permissions.

Leave off messaging channels and phone access, the Chrome extension, remote Gateways and nodes, Tailscale serve or funnel, and password-manager integration. Turn plugins on with `openclaw config set plugins.entries.<plugin>.enabled true` or in the app, not by rewriting `openclaw.json`: OpenClaw stamps that file when it writes it, and earlier releases undid a full-file overwrite as tampering.

### OpenRGB on the Bazzite PC

OpenRGB runs on the host as the system flatpak `org.openrgb.OpenRGB`; dotfiles doesn't install or configure it. dotfiles manages one thing: `dotfiles drift` reports an unpackaged `/etc/udev/rules.d/60-openrgb.rules` as `openrgb-stray-rules` ([Drift](#drift)), which prints the root command to remove it and deletes nothing.

**Cold boot is not fixed.** After a full power-off, a scan and a rescan find only the motherboard and the GPU, never the Corsair RAM sticks. After a sleep and wake, OpenRGB finds them. The host's OpenRGB logs show the same split, and its kernel log shows no driver reload on wake. What the wake changes is not known, and nothing here replays it at boot. A login delay or a restart after wake was considered and left out: no evidence shows either helps with a cold boot.

### Not managed

No Flatpak is managed. The Blender and Obsidian community Flatpaks were declined: Blender, ComfyUI and Obsidian use the vendors' own downloads, in the box. 1Password, ROG Control Center and other host apps are not managed either; Sunshine and Docker's engine are the host's two, layered (above). VS Code is managed only in the Bazzite box (`vscode`, above), never on the host.

## Where things run

On a machine whose tools live in a box (`installTarget = "distrobox"`, as on Bazzite), the **workstation** is the `ubuntu-dev` box and the **display** is the host, the OS that owns the screen. On macOS, an Ubuntu VM or any other `host` machine the two are the same, so every rule below holds without anything to do, and none of what implements them is installed. In one sentence: anything with a prompt or an agent runs in the workstation; the display only draws windows, holds secrets and devices, and runs consumer apps.

- **R1. Prompts and agents live in the workstation.** Every shell, agent CLI, agent runtime, editor terminal, and command an agent starts runs there, with its tools and its `EDITOR`. That includes agent apps' background parts, such as OpenClaw's gateway and Infinitary's first mate (R7). The exceptions are the two layered on the host: Sunshine, for its KMS capture (R2), and Docker's engine when you select it, whose containers run on the host whichever side starts them.
- **R2. The display owns pixels, devices, secrets and consumer apps:** the compositor and the terminal's windows, fonts, portals, the keyring, GPU drivers, mounts, browsers, 1Password, games and Flatpaks. dotfiles writes to the display only through the crossings RUNBOOK §9 lists.
- **R3. Every way in lands in the workstation:** the terminal, Herdr's terminals and commands, the editor's terminal, link handlers (`claude://`, `claude-cli://`, `codex://`) and app-menu launchers. A display-side shell is a deliberate, labelled way out, never the default path.
- **R4. One copy of each tool, owned by the workstation.** The shared home holds config, sign-ins and data. A program in the shared `~/.local/bin` is either a side-agnostic helper (`treehouse`, `no-mistakes`, `hc`) or kept off the display's path.
- **R5. The workstation sets its own environment.** A value inherited from the display that points at a display-only path is replaced or dropped. Display services the workstation can reach (the SSH agent socket, the keyring, portals) are wired in explicitly, and the workstation never runs its own copy of one.
- **R6. You can always tell where you are.** The box's prompt shows the box (Starship's container module); a host shell keeps the host's own prompt.
- **R7. On Bazzite, apps install in the box, background parts included.** Inside the box, `systemctl --user` reaches the host's user manager through the shared `/run/user/$UID`, so a unit registered from the box is a host unit: it runs on the host, with the host's programs, or fails on a box-only path such as `/opt` or `/usr` in the box. An app whose vendor would register a systemd user service therefore runs its background part from an XDG autostart entry inside the box instead (OpenClaw's gateway), or in its own window (Infinitary's first mate, started at login the same way). Neither gets a host service or host copies of tools. Sunshine and Docker's engine are layered on the host for separate reasons: KMS capture, and a system service that needs real root.

What dotfiles does for them on Bazzite, on every `dotfiles apply` in the box:

- **The host terminal (R3, R6).** New Ptyxis windows still open the host, in the profile labelled Host (RUNBOOK §10), and the `ubuntu-dev` profile opens the box.
- **The agent CLIs' copies (R4).** `claude`, `codex` and `herdr` are the box's Homebrew copies (casks `claude-code@latest` and `codex`, formula `herdr`), which the host's `PATH` never reaches, so the host doesn't run them. A vendor installer's copy in the shared `~/.local/bin` is one the host would run too: `dotfiles drift` reports it as `app-vendor`, and `host-agent` for each agent CLI a host login bash finds on its `PATH`. RUNBOOK §12 step 3 swaps them for the Homebrew copies.
- **`claude-cli://` links (R3).** The host's default for them is `ubuntu-dev-claude-cli.desktop`, a hidden launcher that hands the link to the box's Claude Code. Claude Code opens the link's session in a terminal; the box has no Ptyxis, so its session opens in a new host Ptyxis window running in the box, in the session's folder. Claude Code's own `claude-code-url-handler.desktop` stays in place: while it is there, Claude Code doesn't take the link back. `claude://` and `codex://` already open the box's desktop apps ([Platforms](#platforms)).
- **Web links from box programs (R3).** The box can't see the host's browser (a Flatpak), so GIO and `xdg-mime` in the box picked an app in the box that registers for web links (ChatGPT). In the box only, `/etc/xdg/mimeapps.list` now makes `http` and `https` open `dotfiles-host-browser.desktop`, which runs distrobox's `xdg-open` shim, so links open in the host's default browser. Plain `xdg-open` in the box already did. The host's own defaults are not changed.
- **The box's environment (R5).** In the box's zsh, an `EDITOR` or `VISUAL` whose program doesn't run in the box, such as Bazzite's `EDITOR=/usr/bin/msedit`, is dropped, so `git commit`, `crontab -e` and the agents fall back to their own default. When `SSH_AUTH_SOCK` is empty and the host session's agent socket (`$XDG_RUNTIME_DIR/gcr/ssh`) is there, it is exported, so `ssh` and git over SSH in the box see the host's keys. The box has no terminal editor of its own: install one in the box if git's fallback can't find one.
- **The document portal (R5).** On the host, Flatpak apps get files through the document portal's FUSE mount at `/run/user/$UID/doc`. A private D-Bus session started on the host (`dbus-run-session` or `dbus-launch`, for example a headless GUI test an agent in the box starts through `host-spawn`) has no portal of its own, so the first app on it that asks for one starts a second `xdg-document-portal`. That portal unmounts the real one's mount and takes its own away when the session ends, leaving an empty directory: Flatpak apps such as Chrome then fail with `bwrap: Can't find source path /run/user/$UID/doc/by-app/<app>`, while `xdg-document-portal.service` still shows active. `~/.local/share/dbus-1/services/org.freedesktop.portal.Documents.service` stops that. D-Bus reads it before the stock file; the session bus still starts the portal through `SystemdService=xdg-document-portal.service`, while a private bus, which has no systemd activation, runs its `Exec=/bin/false` and fails. On a private bus on the host, apps therefore get no document portal (file transfer, drag and drop); a GUI test that needs one should also get its own `XDG_RUNTIME_DIR="$(mktemp -d)"`. `dotfiles drift` reports a missing or changed guard as `doc-portal-guard`, and a running portal without its mount as `doc-portal` ([Drift](#drift)).
- **The box's launcher.** distrobox's own `ubuntu-dev.desktop` in the host's app grid had a "Remove Ubuntu-dev from system" action, which runs `distrobox rm ubuntu-dev`. That action is taken out, so one right-click can't destroy the box. distrobox writes the launcher again when it builds the box, and the next apply takes the action out again. To rebuild the box on purpose, use RUNBOOK §9c.

Still on the host, and not yet covered: VS Code, a host app with a host-bash terminal.

## One copy per app: Homebrew owns the CLIs

Homebrew owns herdr, Claude Code and Codex. A copy from a vendor installer (`~/.local/bin`), from `npm install -g`, or a macOS app bundle that Homebrew doesn't manage would shadow the Homebrew copy or block the cask. So installs skip any app that already has such a copy and tell you how to hand it over:

```sh
dotfiles apps vendor                           # read-only: copies Homebrew doesn't manage
dotfiles apps vendor remove claude-code        # shows what it removes, then asks y/N
dotfiles apps install claude-code
```

`vendor remove` never runs without your confirmation, and it never runs during `chezmoi apply`. It removes:

- a vendor-installed command, and Claude Code's `~/.local/share/claude` versions directory;
- an npm global, with `npm uninstall -g --prefix <prefix>`, from the prefix it was installed into;
- a macOS app bundle, moved to `~/.Trash`.

A global package from another package manager, such as bun or yarn, is listed but not removed: uninstall it with that tool.

Settings, sign-ins and data (`~/.claude`, `~/.codex`, `~/.config/herdr`) stay. On a Bazzite box that still has vendor copies, swap with no vendor Claude Code process running, so its updater cannot recreate `~/.local/bin/claude`, and install first so `claude` is never missing from `PATH`: in the box, `brew install --cask claude-code@latest codex` (plus `brew install herdr` when `herdr-cli` is selected), then `dotfiles apps vendor remove claude-code codex` (plus `herdr-cli`), then `hash -r` (RUNBOOK §12 step 3). On Bazzite, once the vendor copies in the shared `~/.local/bin` are gone, `claude`, `codex` and `herdr` live only in the box's Homebrew, and the host no longer runs them. Update Homebrew-owned apps with `brew upgrade`. Apps whose casks update themselves (`auto_updates`) keep doing so.

### Agent CLI upgrades

Homebrew's `claude-code@latest` and `codex` casks don't update themselves, and an old Claude Code is refused by newer Infinitary releases. So on Linux with `installTarget = "distrobox"`, when `claude-code`, `codex` or `herdr-cli` is selected, `dotfiles apply` (in the box) installs a daily job that runs `brew upgrade` for exactly the selected ones, in the box. Nothing else is upgraded, and a package that isn't installed yet is skipped (apply installs it).

- **Scheduler:** a systemd user timer on the host, `~/.config/systemd/user/dotfiles-cli-upgrade.timer` (`OnCalendar=daily`, up to an hour of random delay, `Persistent=true` so a day missed while the PC was off runs at the next start). Only the host's user manager keeps a timer running while the box is stopped; the box's own `systemctl --user` reaches that same manager. Its service, `dotfiles-cli-upgrade.service`, runs `distrobox-enter -n ubuntu-dev -- ~/.local/libexec/dotfiles/cli-upgrade formula:herdr cask:codex cask:claude-code@latest` (the packages follow the selection), which starts the box if it is stopped.
- **Apply order:** apply first copies the runner (`lib/cli-upgrade.sh` in the dotfiles repo) to `~/.local/libexec/dotfiles/cli-upgrade`, because `dotfiles apps enable` runs scripts only and chezmoi would not install it. It then writes both units, reloads the host's manager on every apply (so a failed reload is retried), enables the timer through `distrobox-host-exec`, and checks that the host reports the timer enabled and active. If the host can't be reached, or the timer isn't running, apply prints the command to run on the host and still succeeds.
- **Busy Homebrew:** the program skips the run, with exit 0 and a log line, while another Homebrew process of the user is running (an apply's `brew bundle`, an install in a terminal). The next day's run tries again.
- **Casks and side effects:** casks are upgraded with `--greedy`, because Homebrew otherwise leaves out a cask that updates itself or tracks `@latest`. An installed unversioned `claude-code` cask is upgraded as it is; the job never switches channels. The run sets `HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK` and `HOMEBREW_NO_INSTALL_CLEANUP`, so Homebrew doesn't also upgrade dependents of the CLIs or clean up the prefix.
- **Log:** `${XDG_STATE_HOME:-~/.local/state}/dotfiles/cli-upgrade.log` holds each run's start, Homebrew's output, and its end; the previous generation sits beside it as `cli-upgrade.log.1` once the log passes 256 KiB. Each kind's installed packages are listed once; a failed `brew list` is logged as such, not as "not installed", and fails the run. A failed upgrade or listing exits non-zero, so `systemctl --user status dotfiles-cli-upgrade.service` on the host shows it failed.
- **Run it now:** on the host, `systemctl --user start dotfiles-cli-upgrade.service`; next run: `systemctl --user list-timers dotfiles-cli-upgrade.timer`.
- **Your masks and files:** a masked timer or service, and any unit at those names that dotfiles didn't write, are never written over or deleted, by apply or by cleanup; apply says what it found and writes nothing until you unmask or move it. Cleanup is limited the same way: it stops and deletes only the units that carry dotfiles' marker. If your own timer sits beside dotfiles' service, deselection removes the service and leaves your timer, and its enablement, as they are.
- **Selection changes:** only `dotfiles apply` reconciles the job; `dotfiles apps preview` and a one-off `dotfiles apps install` leave it alone. The units are rewritten to match the selection on the next apply. When none of the three is selected (an empty selection too), or `installTarget` is no longer `distrobox`, apply disables the timer on the host, only when it is dotfiles' own, and then deletes the units that carry dotfiles' marker, so nothing of dotfiles' keeps upgrading outside the selection. If the host can't stop the timer, the units stay, apply says so and the next apply retries; drift reports dotfiles' leftover units as `unselected` in the meantime. On Linux the apply step therefore runs even with nothing selected.
- **Not covered:** a vendor copy in the shared `~/.local/bin` is not Homebrew's, so `brew upgrade` never moves it: hand it over first ([above](#one-copy-per-app-homebrew-owns-the-clis)). The job never restarts running agent sessions or the Herdr server; they pick up a new version when they restart.

`dotfiles drift` reports a missing, out-of-step or not-running job as one `app-upgrade-job` line ([Drift](#drift)).

## Drift

`dotfiles drift`, which `/codify` reads, compares the selection with what is installed. It reports:

- `app-missing`: selected but not installed. Run `dotfiles apps install <app>`, or `dotfiles apply`. For `sunshine` and `docker-engine`, that prints the rpm-ostree commands to run on the host.
- `app-unselected`: a catalog app installed by its route (Homebrew, apt in the box, or its installer) but not selected. Run `dotfiles apps enable <app>`, or keep it through `/codify`.
- `app-retired`: selected, but the catalog no longer has it. `chezmoi apply` and `install` warn and skip it until you run `dotfiles apps disable <app>`.
- `app-outdated`: a selected app is installed older than the version the catalog pins, with the version found and the command that brings it to the pin. The pins it checks are Comfy Desktop's package (the installed `dpkg-query` version, without its epoch or Debian revision), and apt updates it from Comfy's own apt source: `sudo apt-get update && sudo apt-get install --only-upgrade comfyui-desktop-2`, in the box on Bazzite. Also Blender's tarball (the version of the folder the `current` link runs; `dotfiles apps install blender` unpacks the pinned one and moves the link), and a pinned release (`herdr-core`'s `--version`: bring it to the pin with the vendor's own updater, or remove `~/.local/bin/herdr-core` and run `dotfiles apps install herdr-core`). A pinned `.deb` row from an extension (the version is the upstream one, with no epoch or Debian revision) gets a command instead that downloads the file into a private temporary folder, checks it with `sha256sum -c` and installs it from there with `sudo apt-get install -y`, removing the folder after and failing if any step does, since no apt source holds its package. A copy newer than its pin is never outdated, since a vendor's apt source or updater can move ahead of the pin; `dotfiles apps install` leaves a newer Blender in place. Apps with no pin are never checked: Homebrew apps (`claude-code@latest` and the other casks and formulae track the latest), apt packages from a vendor's repository (Claude, ChatGPT, VS Code) and installer apps (Herdr desktop updates itself). Neither are the pinned packages with no apt source, whose pin sets only the first install: Obsidian, which updates itself, and Infinitary and OpenClaw, which move to a new pin in the box by removing the package there and installing it again ([Infinitary](#infinitary), [OpenClaw](#openclaw)). `dotfiles apps preview` shows the same: `installed (apt 1.1.9, older than the pinned 1.4.0: ...)`. Neither apply nor install upgrades an installed apt package or release.
- `app-version`: a selected pinned release (`herdr-core`) is installed newer than the catalog pins, or at a version it can't read, with the version found; an extension's pinned `.deb` row whose `;deb:` pin is malformed (`<id> pin`); or a layered app (`sunshine`) older than the catalog's minimum, which the host updates with `sudo rpm-ostree upgrade` and a reboot. For a pinned release, move the pin in `lib/workstation-apps.tsv`, or bring the copy to the pin with the vendor's own tool (for hc, Herdr's core installer with `HC_VERSION` set to the pin), which swaps it without stopping running terminals.
- `app-host-run`: with `installTarget = "distrobox"` and `herdr-desktop` selected, Herdr desktop (`herdr-desktop pid N`) or its core (`herdr-core pid N`) running on the host instead of in the box. Quit Herdr, stop a host core with `~/.local/bin/herdr-core server stop` on the host, then open "Herdr (on ubuntu-dev)" from the app menu (RUNBOOK §12 step 6).
- `app-host-launch`: on the same machines, something still starts Herdr on the host: the installer's `herdr-app.desktop` isn't the hidden launcher for the box's copy, the exported launcher is missing, or Herdr's `core` setting isn't the box wrapper. Run `dotfiles apply` in the box, with Herdr closed.
- `app-vendor`: a selected app also has a copy Homebrew doesn't manage. Run `dotfiles apps vendor remove <app>`. For `sunshine`, a Flatpak or Homebrew Sunshine on the host: run `ujust setup-sunshine uninstall` on the host.
- `app-service`: a selected, layered `sunshine` with its web UI login set whose user service isn't enabled, with its state. Run `dotfiles apply`. For a selected, layered `docker-engine`, `docker.service` isn't enabled: run the printed command on the host. On a box machine, whether or not `openclaw` is selected: `openclaw-gateway.service` or an `openclaw-node*.service` in `~/.config/systemd/user`, a host service OpenClaw doesn't run under on Bazzite. On the host, run `systemctl --user disable --now <unit>`, then delete the file; while `openclaw` is selected, the gateway starts from its autostart entry ([OpenClaw](#openclaw)).
- `app-autostart`: on a box machine, whether or not `infinitary` is selected, Infinitary's own Start at login entry, `~/.config/autostart/infinitary.desktop`, which runs a box-only path the host can't start: turn Start at login off in Infinitary's Settings, or delete the file ([Infinitary](#infinitary)). Or, for a selected `openclaw` that is exported, its gateway's autostart entry is missing: run `dotfiles apply` in the box, after `/usr/lib/OpenClaw/install-cli.sh --runtime-only` if `~/.openclaw/bin/openclaw` isn't there yet ([OpenClaw](#openclaw)). Or dotfiles' own entry for an app that is no longer selected, `~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` or `~/.config/autostart/ubuntu-dev-infinitary.desktop`, which still starts it at login: delete it with the `rm` drift prints, or `dotfiles apps enable <app>`.
- `openclaw-policy`, `openclaw-agent`, `openclaw-role`, `openclaw-policy-refused`, `openclaw-probe-failed`: with an OpenClaw policy folder, the declared configuration against OpenClaw's live settings ([Configuration as code](#configuration-as-code)). No folder, no rows.
- `app-upgrade-job`: with `installTarget = "distrobox"` and `claude-code`, `codex` or `herdr-cli` selected, the daily upgrade job ([Agent CLI upgrades](#agent-cli-upgrades)) is `missing` (its units aren't written), `runner missing`, `stale` (written for another selection, or an older runner) or not running: `disabled`, or `enabled but inactive` (the host's manager reports the timer as such). For the first three, run `dotfiles apply` in the box. For the last two, run on the host `systemctl --user daemon-reload && systemctl --user enable --now dotfiles-cli-upgrade.timer`. A job you masked (a unit linked to `/dev/null`, or an empty unit file, for the timer or the service) is reported as `masked`, naming the masked unit and its `systemctl --user unmask` command: dotfiles never writes over, deletes or overrides a mask. A unit at those names that dotfiles didn't write (it lacks dotfiles' first-line marker, or is a link) is reported as `not dotfiles' own` and left alone. With none of the three selected it, or a machine no longer on `distrobox`, reports `unselected` while units that carry dotfiles' marker are still there: `dotfiles apply` removes them, and leaves any unit or timer of yours alone. Where the host's systemctl can't be asked, an installed job is not reported.
- `app-config`: a selected, layered `sunshine` with a key dotfiles owns in `~/.config/sunshine/sunshine.conf` set otherwise (`capture=portal`, `upnp=unset`). Run `dotfiles apply`. `Sunshine credentials unset` means the web UI's login isn't set: run `sunshine --creds <username> <password>` on the host, then `dotfiles apply`. For a selected, layered `docker-engine`, `docker group unset` means you aren't in the `docker` group: run the printed command on the host, then log out and back in.
- `openclaw-backup`, `openclaw-restore-drill`: see [OpenClaw backup and restore drill](openclaw-backup.md#drift).
- `app-shared`: two selected rows install one package by one method, such as core's `openclaw` and an extension's `<extension>/openclaw`, which both install `open-claw`. Drift names the pair and the `dotfiles apps disable <app>` that drops one. Rows that share a package count as one app: no row prints `app-unselected`, `app-unselected-vendor` or a stale `app-autostart` entry while another row with that package is selected, and core's OpenClaw rows (`app-service`, a missing or stale autostart entry) print only for core's own `openclaw` id, so an extension's row for the package reports its own. With none selected, the first row reports the package once.
- `app-unselected-vendor`: a catalog app installed by hand (a vendor installer, `npm install -g`, or a downloaded macOS app) but not selected, with the copy's path. Run `dotfiles apps enable <app>`, then `dotfiles apps vendor remove <app>` so Homebrew takes over.
- `host-agent`: on a box machine, `claude`, `codex` or `herdr` that a host login bash finds on its `PATH`, with its path. In the box, install the Homebrew copy first (`brew install --cask claude-code@latest codex`, or `brew install herdr`), then run `dotfiles apps vendor remove <app>` ([Where things run](#where-things-run)).
- `doc-portal-guard`: on a box machine, the document portal's D-Bus guard in `~/.local/share/dbus-1/services` is missing or differs from the repo's. Run `dotfiles apply` ([Where things run](#where-things-run), the document portal).
- `doc-portal`: on a box machine, the host's `xdg-document-portal.service` is active but nothing is mounted at `/run/user/$UID/doc`, so Flatpak apps can't start. On the host, run `systemctl --user restart xdg-document-portal.service`, then restart the Flatpak apps that were running; `journalctl -b _PID=1 -g 'doc.mount: Deactivated'` shows when it was unmounted (a line with no `Unmounted` in the same second was an outside unmount).
- `openrgb-stray-rules`: on a box machine, the host has `/etc/udev/rules.d/60-openrgb.rules` that `rpm -qf` says no package owns, while the packaged copy in `/usr/lib/udev/rules.d` is owned by a package. udev reads the /etc copy in place of the packaged one, and OpenRGB warns about the pair. Drift only reports it, and says nothing when the host can't be asked or `rpm` fails some other way. Run the printed command on the host, in a terminal, never from an agent: `sudo rm /etc/udev/rules.d/60-openrgb.rules && sudo udevadm control --reload`. Devices already plugged in keep their old permissions until replugged or the next boot.

## Steps that need root

Installing an apt app, Blender's apt libraries, and the box's `/etc` files (`lib/distrobox/entry-points.sh`, `lib/distrobox/nvidia-manifests.sh`) need root. When you run `dotfiles apply` or `chezmoi apply` in a terminal, sudo asks for your password as before. When sudo can't run without a password and there is no terminal to ask on (an agent running `dotfiles apply` as you, with no passwordless sudo), or sudo can't run at all (such as when it isn't owned by root), apply skips each such step instead of failing, and applies everything else. Each skipped step prints `skipped a step that needs root ... run it yourself: <command>`, and `dotfiles apply` lists them all at the end, then exits 3:

```text
dotfiles: skipped steps that need root (sudo can't run here without a password); run these yourself, then dotfiles apply:
  dotfiles apps install claude-desktop
  in the box: sudo apt-get install -y libxi6 libsm6
```

Run them in a terminal (`in the box:` ones inside the box), then `dotfiles apply` again. Exit 3 means everything else applied; 1 still means something failed, and the list still prints. The check is `lib/root-steps.sh`: root, `sudo -n true`, or a terminal on standard input with a sudo that runs (`sudo -V`).

## Left to you

- Signing in to every app, desktop-control permissions and credential stores. Never copy another machine's auth files.
- Each desktop app's first-run choices: at Comfy Desktop's first launch, create a ComfyUI instance. Keep the NVIDIA build it preselects for the GPU, and skip a starter template if you don't want its models downloaded. Its folders are already under `~/ComfyUI` ([below](#comfy-desktop-folders)), and each `comfyui.modelsDirs` folder that exists is already in its Shared Models ([below](#comfy-desktop-model-folders)). Also Blender's preferences and add-ons: to render on the GPU, pick OptiX or CUDA under Preferences > System. Herdr Desktop's own settings in `~/.config/herdr-app` are separate from the herdr CLI's `~/.config/herdr`, and this repo doesn't write them.
- GPU drivers. `lib/distrobox/ubuntu-dev.ini` sets `nvidia=true`, and every apply in the box adds the NVIDIA EGL and Vulkan manifests that distrobox doesn't map (`lib/distrobox/nvidia-manifests.sh`). Without them, native Wayland and Vulkan apps silently render on the CPU. Rebuilding an existing box to get the GPU is RUNBOOK §9c.

The tests use stub `brew`, `apt-get`, `curl`, `sha256sum`, `sha512sum`, `distrobox-export`, `xdg-mime` and `npm` in a throwaway home, and for Sunshine and Docker's engine stub `rpm`, `rpm-ostree`, `systemctl`, `flatpak` and `getent` that stand in for the host. They show the routing and guard logic, and that nothing is ever layered, not that a real app installs, launches, streams or uses the GPU.

## Comfy Desktop folders

On Linux, with `comfyui` among the workstation apps, every apply until Comfy Desktop's first run is done sets its folders under one folder, `~/ComfyUI` unless `comfyui.root` in the [settings file](settings.md) says otherwise:

| Folder | Comfy's setting | Holds | Comfy's own default |
|---|---|---|---|
| `~/ComfyUI/installs` | `installDir` | ComfyUI instances, one folder each | `~/ComfyUI-Installs` |
| `~/ComfyUI/models` | `modelsDirs`, first entry | Shared Models, the primary, where downloads go | `~/ComfyUI-Shared/models` |
| `~/ComfyUI/input` | `inputDir` | Input images | `~/ComfyUI-Shared/input` |
| `~/ComfyUI/output` | `outputDir` | Generated output | `~/ComfyUI-Shared/output` |
| `~/ComfyUI/cache` | `cacheDir` | Download cache | `~/.cache/comfyui-desktop-2/download-cache` |

```toml
schemaVersion = 1

[comfyui]
root = "/data/ComfyUI"   # per machine; ~/ComfyUI when left out
```

Comfy keeps these in `~/.config/comfyui-desktop-2/settings.json`, which also holds its telemetry choice, device and workspace ids and its other preferences. dotfiles merges only the five keys above (`lib/comfyui-settings.sh`); it never replaces the file or writes any other key. It runs in the box, where Comfy is installed; where Comfy Desktop isn't installed, it does nothing. So a fresh `chezmoi apply` installs Comfy, then sets its folders, before you first open it.

It creates each folder first, and that matters. At every launch Comfy puts `inputDir` and `outputDir` back to `~/ComfyUI-Shared` when their folder is missing, and lists `~/ComfyUI-Shared/models` first, as the primary, when none of its models folders exists. A first launch of Comfy Desktop 1.2.2 in a throwaway container kept all five keys when the folders existed, and reverted those three when they didn't. Comfy Desktop 1.4.0's app bundle still uses the same five keys. Setting `firstUseCompleted` changes nothing about the folders, so dotfiles leaves it alone, and Comfy's first-run setup still runs. That setup creates your first ComfyUI instance in `~/ComfyUI/installs`.

The first run is done once `settings.json` has `firstUseCompleted`, or Comfy has recorded an instance in `~/.local/share/comfyui-desktop-2/installations.json`. From then on the folders are Comfy's: change them in its Settings. A later `comfyui.root` change doesn't move them, and nothing is ever moved or deleted. A Comfy that already ran keeps its folders, such as `~/ComfyUI-Installs` and `~/ComfyUI-Shared`. To start one over under `~/ComfyUI`, quit Comfy and remove its first-run state yourself: the `settings.json` and `installations.json` above, which also resets its other preferences. Then run `dotfiles apply`. Comfy then no longer lists the old instance, but its files stay where they were until you delete them. Like the model folders, this skips while Comfy is running: quit it, then run `dotfiles apply`.

On macOS this is not managed yet. The Homebrew cask is the same Comfy Desktop, and its code keeps the same `settings.json` in `~/Library/Application Support/Comfy Desktop`, but that hasn't been checked on a Mac. Choose the folders in its first-run setup.

## Comfy Desktop dock icon

On an Ubuntu host, the GNOME dock showed a generic icon for a running Comfy Desktop: it couldn't match the window to Comfy's launcher. Comfy's package (1.4.0) installs `/usr/share/applications/comfyui-desktop-2.desktop` with `StartupWMClass=Comfy Desktop`. The window reports `comfy-desktop` instead. Comfy's `package.json` has `productName` "Comfy Desktop" and no `desktopName`, so Electron makes `CHROME_DESKTOP=comfy-desktop.desktop` and uses `comfy-desktop` as both the Wayland app_id and the X11 `WM_CLASS`.

So with `comfyui` among the workstation apps, every apply on an Ubuntu host (`lib/comfyui-launcher.sh`) writes `~/.local/share/applications/comfyui-desktop-2.desktop`. It is a copy of the system launcher with `StartupWMClass=comfy-desktop`, and it takes the system launcher's place in the menu and dock. Its first line says dotfiles wrote it. Each apply copies it again from the system launcher, so a Comfy update carries over, and writes only when something changed. The copy is removed once the system launcher is gone. A launcher of that name that dotfiles didn't write is left alone. In the box on Bazzite it does nothing, because the box's `~/.local/share/applications` is the host's. `tests/comfyui-launcher.bats` covers it.

## Comfy Desktop model folders

Opt-in, Linux only for now. A model library on a [network share](network-shares.md) is the usual case: list its `mountPoint` under `comfyui.modelsDirs` in the [settings file](settings.md), followed by any other folders. The repo ships no share; each machine names its own. For example, a read-only, cached models share next to the local folder:

```toml
schemaVersion = 1

[[nfsShares]]
server        = "nas.example.lan"
export        = "/export/models"
mountPoint    = "/var/mnt/nas/models"
mode          = "ro"
cache         = true

[comfyui]
modelsDirs = ["/var/mnt/nas/models", "~/models-extra"]
```

The order is deliberate:

1. `~/ComfyUI/models` ([above](#comfy-desktop-folders)), the primary. Downloads go there, so they stay on local disk, and so do models you keep on this machine only. A read-only share can't take downloads, so it is never put first.
2. Each `comfyui.modelsDirs` folder, in order: here the share's mount point first, where Comfy reads the shared library, through FS-Cache when the share has `cache = true`, then any others. A folder already listed is listed once.

With the example, that is `~/ComfyUI/models`, `/var/mnt/nas/models`, then `~/models-extra`.

The Linux Comfy Desktop (`comfyui-desktop-2`) keeps its shared model folders in `~/.config/comfyui-desktop-2/settings.json`, as the `modelsDirs` list. Its Settings window calls them Shared Models, and the first one is the primary, where downloads go. At each launch it writes a `--extra-model-paths-config` file from that list and passes it to ComfyUI, so that file isn't the one to edit. Every `chezmoi apply` adds each of those folders once, after the folders already there (`lib/comfyui-settings.sh`). For a Comfy that already ran with Comfy's own folders, that is after its default `~/ComfyUI-Shared/models`, or first after that default when its list is empty. The first folder stays the primary; to change that, use Settings > Shared Models > Make primary.

It never reorders a folder already listed, so a reorder you make in Comfy sticks. A removal doesn't: while a folder is in `comfyui.modelsDirs`, the next apply adds it back. To stop that, take it out of the settings file. It waits until each folder exists (checking can mount an automounted share, so it gives up after 5 s and a down server can't stall an apply), until `settings.json` exists (dotfiles writes it before the first run, or Comfy does at its first launch), and skips while Comfy is running, since Comfy rewrites the file: quit Comfy, then run `dotfiles apply`. In a distrobox it runs in the box, where Comfy is installed. On macOS apply prints one line and skips it, until the macOS settings path is verified.

`tests/comfyui-settings.bats` covers both edits on a scratch `settings.json`.

## Repairing ChatGPT MCP paths after a Linux migration

Moving ChatGPT from the experimental Linuxbrew cask to the vendor deb can leave
`node_repl` configured with a removed, version-specific Homebrew path. Its browser
service can also refer to a plugin cache file that no longer exists. The symptom
is a Codex startup warning: `node_repl: No such file or directory`.

After installing the vendor package, quit Codex and run from this repository:

```sh
bin/repair-codex-linux-paths
```

The command verifies the installed executables and browser service, backs up
`~/.codex/config.toml`, and replaces the recognized legacy paths inside the
`node_repl` tables. It leaves custom commands and other MCP servers alone. It is
an explicit migration command rather than an automatic overwrite on each apply.
Restart Codex afterwards. To restore the previous settings, copy the printed
backup over the config.

## Updating installed apps

The catalog selects installation routes. The apps the [Platforms](#platforms) table
names one version for are pinned, and the pin applies to a fresh install; a pin is
bumped with the vendor's published sum, in `lib/workstation-apps.tsv` for Blender and
herdr-core, and in `lib/workstation-apps.sh` for a pinned apt package (`apt_recipe`,
plus `apt_pin` for Comfy Desktop; an extension's pinned `.deb` row is bumped in its own catalog, and its upgrade command downloads, checks and installs the file rather than running `apt-get --only-upgrade`). Updating installed binaries happens on the machine, separately from
merging a dotfiles PR. `dotfiles drift` reports a selected Blender, Comfy Desktop, an extension's pinned `.deb` row or
herdr-core installed older than its pin as `app-outdated`, with the command that brings
it to the pin ([Drift](#drift)). It doesn't check the other pins: Obsidian updates
itself, and to move OpenClaw, or Infinitary in the box, to a new pin, run
`sudo apt-get remove open-claw` (or `infinitary`) in the box and then
`dotfiles apps install openclaw` (or `infinitary`) ([OpenClaw](#openclaw),
[Infinitary](#infinitary)).
For Homebrew-owned apps and vendor apt packages, refresh the package indexes first:

```sh
brew update
brew outdated --greedy
brew upgrade --greedy
sudo apt-get update
sudo apt-get install --only-upgrade chatgpt claude-desktop code
```

Run those inside `ubuntu-dev` on Bazzite. Only include installed packages in the
apt command. Homebrew upgrades all its installed packages here, including casks
that can update themselves. Herdr desktop uses its own updater, which also moves hc on; `app-version` then
shows hc ahead of the pin until the pin is bumped. Vendor-installed
Claude Code and Codex copies must be updated by their original installers, or
explicitly handed over to Homebrew as described above; Homebrew does not update
those copies. Host apps outside this catalog use their host package managers. A layered Sunshine or Docker's engine updates with the host
image: `sudo rpm-ostree upgrade` and a reboot.
An empty outdated list from cached indexes does not establish that the installed
versions are current.
