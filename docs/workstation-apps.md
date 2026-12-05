# Workstation apps

Rebuilding a development environment is `chezmoi init --apply` plus the saved selection of workstation apps. This page covers that selection: which apps it can install, how each one installs on each platform, and what stays manual. It never installs anything you didn't select.

## Choose and install

`chezmoi init` asks once which apps to install. `herdr-cli`, `claude-code` and `codex` are ticked by default, because the agent setup needs them; `herdr-core`, the desktop apps, Blender and Comfy Desktop stay off until you select them. On Linux, select `herdr-core` too: it is the Herdr runtime the agent setup is moving to ([below](#herdr-runtime-herdr-core-and-herdr-tui)). An answer saved earlier, an empty one included, is kept. The answer is the `workstationApps` list in your untracked `~/.config/chezmoi/chezmoi.toml`. Every `chezmoi apply` then installs the selected apps that are missing and leaves installed ones alone, the way it installs the optional `toolsets`. A rebuild needs no extra step.

```sh
workstation-apps                          # list: every app, on or off, and how it installs here
dotfiles apps enable herdr-cli codex      # select apps, then run chezmoi apply --include scripts
dotfiles apps disable codex               # deselect; nothing is uninstalled
dotfiles apps preview                     # read-only: route, source and state of the selection
dotfiles apps install [app...]            # install now without changing the selection
```

An [extension](extensions.md) can add apps in this catalog's format. `dotfiles apply` gathers its rows with each ID prefixed by the extension's name, such as `video/editor`, and the commands above treat them like the catalog's own: `dotfiles apps enable video/editor`. If the extension is removed, its selected apps become retired, as below.

`on` and `off` are short forms of `enable` and `disable`. `preview app...` and `install app...` work on apps you haven't selected. Disabling an app leaves its program, settings and data in place. `install` exits 3 when some selected apps still need you (manual apps, a host/box mismatch, or a copy Homebrew doesn't manage). That result is partial, not a success. The only vendor scripts that run are the installers the catalog names: Herdr's official Linux installer, and the vendors' own apt packages. Blender's tarball and hc's release archive run no install script.

To add Blender and Comfy Desktop, run this in the box on Bazzite (or on an Ubuntu host):

```sh
dotfiles apps enable blender comfyui      # saves the choice, then chezmoi apply --include scripts installs both
dotfiles apps preview blender comfyui     # each shows installed
```

Both then appear in the host's app menu as "Blender (on ubuntu-dev)" and "Comfy Desktop (on ubuntu-dev)".

## Platforms

On Bazzite the `ubuntu-dev` distrobox is the Linux workstation and the host is the display: tools and desktop apps live in the box, and their windows and launchers appear on the host.

| App | macOS | Linux: Ubuntu host, or the Bazzite box |
|---|---|---|
| `herdr-cli` | Homebrew formula `herdr` | Homebrew formula `herdr` (in the box); on Bazzite a vendor copy in `~/.local/bin` is kept |
| `herdr-core` | Not in the catalog: it comes with Herdr desktop, whose first launch sets it up | [Herdr's official release](https://releases.herdr.dev/core/0.1.22/manifest.json) 0.1.22, x86_64, checked against its published sha256 and put in `~/.local/bin/herdr-core` with an `hc` link; on Bazzite the host and the box share it |
| `herdr-desktop` | Cask `herdr-app`, Apple silicon only | [Herdr's official installer](https://herdr.dev/download/) into `~/.local`; Herdr's own updater keeps it current |
| `claude-code` | Cask `claude-code` | Cask `claude-code` (in the box); on Bazzite a vendor copy in `~/.local/bin` is kept |
| `codex` | Cask `codex` (the CLI) | Cask `codex` (in the box); on Bazzite a vendor copy in `~/.local/bin` is kept |
| `claude-desktop` | Cask `claude` | apt `claude-desktop` from [Anthropic's repository](https://code.claude.com/docs/en/desktop-linux) (beta) |
| `chatgpt-desktop` | Cask `chatgpt`, which includes Codex's desktop app | apt `chatgpt` from [OpenAI's Ubuntu package](https://learn.chatgpt.com/docs/linux/linux-app) (preview), x86_64 |
| `blender` | Cask `blender` | [Blender's official tarball](https://www.blender.org/download/) 5.3.0, x86_64, checked against its published sha256 and unpacked into `~/.local/opt/blender` |
| `comfyui` | Cask `comfy`, Apple silicon only | apt `comfyui-desktop-2` from [Comfy's official Ubuntu package](https://docs.comfy.org/installation/desktop/linux) 1.2.2, x86_64, checked against its published sha512 |

How it splits:

- **macOS:** everything is a Homebrew formula or cask.
- **Linux, command-line tools:** Homebrew. With `installTarget = "distrobox"` they install inside the box only, as the Brewfile does. On the Bazzite host itself, `chezmoi apply` and `dotfiles apps install` skip them.
- **Linux, desktop apps:** the vendor's Ubuntu package with apt. In the box on Bazzite, or natively on an Ubuntu or Debian host; another distro's host skips them. Blender has no Ubuntu package, so it uses its official tarball instead (below). In the box, each app is then exported with `distrobox-export --app`, so it appears in the host's menu and runs in the box with the box's tools and GPU. The Codex inside ChatGPT, for example, sees the box's Homebrew. After each export, and after Herdr's installer runs, dotfiles rebuilds the host's icon cache for `~/.local/share/icons/hicolor` (`gtk-update-icon-cache`), if that cache exists, so new launchers show their icons.
- **Link handling:** after each export, dotfiles refreshes the host's link-handler index (`update-desktop-database`), which the export's own refresh can miss. Blender and Comfy Desktop register no link scheme, so they get no hidden launcher or `xdg-mime` default. Each app with a scheme rewrites its link default to its own desktop name (`chatgpt.desktop`, `com.anthropic.Claude.desktop`) every time it starts. So dotfiles adds a hidden launcher with that name that opens the box's copy, and points `codex://` and `claude://` at it with `xdg-mime`. If another install already owns that name, such as a host ChatGPT, dotfiles leaves it alone and points the link at the exported launcher instead. Until that install is removed, its own launcher wins on the app's next start. ChatGPT also registers for `http` and `https`, so after an export dotfiles puts back the host's previous default browser for both.
- **Apt packages:** `libsecret-1-0` is installed alongside, so sign-ins are stored in the host's keyring rather than in plaintext (Comfy's package depends on it already). Anthropic's signing key is checked against its published fingerprint before its repository is added. OpenAI's package adds OpenAI's own repository. Comfy's package is pinned to one release, checked against the sha512 that Comfy publishes for it, and adds Comfy's own apt source. If the sum doesn't match, nothing is installed and that app fails; the other apps still install. Apt updates all three: `sudo apt update && sudo apt upgrade` in the box.
- **Blender:** the official x86_64 tarball, pinned to one release and checked against the sha256 that blender.org publishes. If the sum doesn't match, nothing is unpacked and Blender fails; the other apps still install. The download comes from `mirror.blender.org`, the link on blender.org's download page; `download.blender.org` refuses scripted downloads. It unpacks into `~/.local/opt/blender/<version>`, with a `current` link and a launcher that calls `current/blender`. In the box that launcher is exported to the host's menu. On a host without a box, it goes in `~/.local/share/applications`, unless another install already has a `blender.desktop` there. The tarball is in the shared home, so it survives a box rebuild. Blender doesn't update itself. A new release is a new pin in `lib/workstation-apps.tsv`, and older versions stay in `~/.local/opt/blender` until you delete them. Where apt is usable (in the box, or on an Ubuntu or Debian host), dotfiles also installs any of the X11 and OpenGL libraries the official build loads that are missing: `libxi6`, `libsm6`, `libxkbcommon0`, `libxrender1`, `libxxf86vm1`, `libxfixes3` and `libgl1`. On another distro's host, those are left to you. From a terminal in the box, run `~/.local/opt/blender/current/blender`. Nothing is added to `PATH`.
- **Comfy Desktop:** the deb installs under `/opt/Comfy Desktop` in the box. Before its first run, dotfiles sets its folders under `~/ComfyUI` ([below](#comfy-desktop-folders)). dotfiles downloads no models. With `comfyui.modelsDirs` in the settings file it also adds those folders to Comfy's Shared Models ([below](#comfy-desktop-model-folders)).
- **herdr-core (hc):** Herdr's own release archive for this platform, pinned to one version and checked against the sha256 in Herdr's published manifest for it. If the sum doesn't match, or the program doesn't report that version, nothing is installed and `herdr-core` fails; the other apps still install. It goes in `~/.local/bin/herdr-core`, with `hc` linked beside it unless another `hc` is already installed. That is the shared home, so on Bazzite one copy serves the host and the box, and it installs from either. Only a missing copy is installed. A copy already there, from Herdr desktop's installer, from Herdr's own updater or put in place by hand, is left alone, older or newer, because replacing the program under running terminals is Herdr's job. `bin/drift` reports a selected copy whose version is off the pin as `app-version`.
- **Herdr desktop:** its window runs on the host. On Bazzite, dotfiles also writes `~/.config/herdr-core/config.toml` with `shell = ["distrobox", "enter", "ubuntu-dev"]`, so the terminals Herdr opens are zsh in the box. Herdr still sees the agents running there. Two limits:
  - Commands Herdr starts with an argument list run on the host: its agent menu, `hc run`, templates, and sub-agents started from inside the box.
  - Plain programs in a box terminal show as `distrobox`.
- **macOS app versions:** the casks follow each vendor's own requirements. For example, `herdr-app` and `comfy` need Apple silicon, and `claude` and `chatgpt` need macOS 13 or later.

There is no separate Codex desktop app to select. OpenAI folded it into the ChatGPT app, and Homebrew retired the `codex-app` cask in favor of `chatgpt`. If `codex-app` is still installed, run `brew uninstall --cask codex-app` before selecting `chatgpt-desktop`. `chatgpt` and `chatgpt-classic` both install `ChatGPT.app`, so keep only one.

### Herdr runtime: herdr-core and Herdr TUI

herdr-core (`hc`) is the target Herdr runtime for the agent setup. Herdr TUI, the `herdr` command from `herdr-cli`, stays installed and configured during the move, so both work side by side; nothing here removes it or its `~/.config/herdr`. Its retirement is a later change.

On Linux, select both: `dotfiles apps enable herdr-cli herdr-core`. The catalog has hc for x86_64 only. That gives every x86_64 Linux machine the same pinned `hc`, a Bazzite desktop and an Ubuntu VM alike, from the same catalog row and checksum. On macOS, `hc` comes with Herdr desktop, so the catalog has no macOS route for it.

How Bazzite's host and box split:

- **One binary.** `~/.local/bin/herdr-core` is in the shared home, so the host and the box run the same `hc`, installed once from either side.
- **The core runs where it is started.** Herdr desktop starts it on the host. With `installTarget = "distrobox"`, dotfiles writes `~/.config/herdr-core/config.toml` with `shell = ["distrobox", "enter", "ubuntu-dev"]`, so the terminals that core opens are zsh in the box, with the box's Homebrew tools and agents. That setting assumes a core on the host.
- **What still runs on the host.** Commands the core starts with an argument list run on the host, beside the core: its agent menu, `hc run`, templates, and sub-agents started from inside the box. The host has none of the box's Homebrew tools.
- **Under consideration.** Running the agents directly on the host, so they run beside the core, is one fix being weighed. Nothing here does that yet; until it is decided, the `shell` setting above stays.

### Moving an existing host app into the box

A desktop app already installed on the Bazzite host (for example the `chatgpt-linux` cask) keeps working, but it owns the app's launcher name. To move it into the box:

1. Quit the host app.
2. Uninstall it the way it was installed (for the cask, `brew uninstall --cask chatgpt-linux` on the host). That removes its launcher and icon.
3. Run `dotfiles apply` in the box. It installs the app there, exports it, and points the app's link default at the box.

Never run `distrobox-export --app <app> --delete` while a host launcher with the same name exists. distrobox deletes both `<box>-<app>.desktop` and the un-prefixed `<app>.desktop`, along with its icons, and those may be the host install's only copies. dotfiles never calls `--delete`.

### Not managed

No Flatpak is managed. The Blender community Flatpak was declined: Blender and ComfyUI use the vendors' own downloads, in the box with its GPU. VS Code, 1Password, ROG Control Center and other host apps are not managed either.

## Where things run

On a machine whose tools live in a box (`installTarget = "distrobox"`, as on Bazzite), the **workstation** is the `ubuntu-dev` box and the **display** is the host, the OS that owns the screen. On macOS, an Ubuntu VM or any other `host` machine the two are the same, so every rule below holds without anything to do, and none of what implements them is installed. In one sentence: anything with a prompt or an agent runs in the workstation; the display only draws windows, holds secrets and devices, and runs consumer apps.

- **R1. Prompts and agents live in the workstation.** Every shell, agent CLI, agent runtime, editor terminal, and command an agent starts runs there, with its tools and its `EDITOR`.
- **R2. The display owns pixels, devices, secrets and consumer apps:** the compositor and the terminal's windows, fonts, portals, the keyring, GPU drivers, mounts, browsers, 1Password, games and Flatpaks. dotfiles writes to the display only through the crossings RUNBOOK §9 lists.
- **R3. Every way in lands in the workstation:** the terminal, Herdr's terminals and commands, the editor's terminal, link handlers (`claude://`, `claude-cli://`, `codex://`) and app-menu launchers. A display-side shell is a deliberate, labelled way out, never the default path.
- **R4. One copy of each tool, owned by the workstation.** The shared home holds config, sign-ins and data. A program in the shared `~/.local/bin` is either a side-agnostic helper (`treehouse`, `no-mistakes`, `hc`) or kept off the display's path.
- **R5. The workstation sets its own environment.** A value inherited from the display that points at a display-only path is replaced or dropped. Display services the workstation can reach (the SSH agent socket, the keyring, portals) are wired in explicitly, and the workstation never runs its own copy of one.
- **R6. You can always tell where you are.** The box's prompt shows the box (Starship's container module), and a host bash prompt starts with a yellow `host`.

What dotfiles does for them on Bazzite, on every `dotfiles apply` in the box:

- **The host terminal (R3, R6).** New Ptyxis windows still open the host, in the profile labelled Host (RUNBOOK §10), and the `ubuntu-dev` profile opens the box. `~/.bashrc`, which the host and the box share, gets one marked block that loads `~/.config/bash/dotfiles-host.bash`. On the host only, that file starts the prompt with a yellow `host` and makes `claude`, `codex` and `herdr` re-enter the box: each runs `distrobox enter ubuntu-dev --` the box's copy, through the box's zsh, in the same folder. So one name always means the box's agent, and a `herdr` typed on the host attaches to, or starts, the server in the box. In the box, the file does nothing, and those names run the real programs directly. The vendors' updaters rewrite `~/.local/bin`, never this file, so the guard survives their updates.
- **The agent CLIs' copies (R4).** `claude`, `codex` and `herdr` are the vendors' own installs in the shared `~/.local/bin` (Claude Code and Codex stay on their makers' installers). The catalog accepts those copies on a box machine ([below](#one-copy-per-app-homebrew-owns-the-clis)), and the host guard keeps the host from running them. `dotfiles drift` reports `host-agent` for an agent CLI that a host login bash finds on its `PATH` but doesn't send into the box (the guard's `~/.bashrc` line or the guard itself is missing); a guarded name, or one the host can't find, is fine. Run `dotfiles apply` to put the guard back.
- **`claude-cli://` links (R3).** The host's default for them is `ubuntu-dev-claude-cli.desktop`, a hidden launcher that hands the link to the box's Claude Code. Claude Code opens the link's session in a terminal; the box has no Ptyxis, so its session opens in a new host Ptyxis window running in the box, in the session's folder. Claude Code's own `claude-code-url-handler.desktop` stays in place: while it is there, Claude Code doesn't take the link back. `claude://` and `codex://` already open the box's desktop apps ([Platforms](#platforms)).
- **Web links from box programs (R3).** The box can't see the host's browser (a Flatpak), so GIO and `xdg-mime` in the box picked an app in the box that registers for web links (ChatGPT). In the box only, `/etc/xdg/mimeapps.list` now makes `http` and `https` open `dotfiles-host-browser.desktop`, which runs distrobox's `xdg-open` shim, so links open in the host's default browser. Plain `xdg-open` in the box already did. The host's own defaults are not changed.
- **The box's environment (R5).** In the box's zsh, an `EDITOR` or `VISUAL` whose program doesn't run in the box, such as Bazzite's `EDITOR=/usr/bin/msedit`, is replaced by the same editor from the box's `PATH`, or dropped, so `git commit`, `crontab -e` and the agents fall back to their own default. When `SSH_AUTH_SOCK` is empty and the host session's agent socket (`$XDG_RUNTIME_DIR/gcr/ssh`) is there, it is exported, so `ssh` and git over SSH in the box see the host's keys. The box has no terminal editor of its own: install one in the box if git's fallback can't find one.
- **The box's launcher.** distrobox's own `ubuntu-dev.desktop` in the host's app grid had a "Remove Ubuntu-dev from system" action, which runs `distrobox rm ubuntu-dev`. That action is taken out, so one right-click can't destroy the box. distrobox writes the launcher again when it builds the box, and the next apply takes the action out again. To rebuild the box on purpose, use RUNBOOK §9c.

Still on the host, and not yet covered: Herdr desktop's argument-list commands ([below](#herdr-runtime-herdr-core-and-herdr-tui)) and VS Code, a host app with a host-bash terminal.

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

Settings, sign-ins and data (`~/.claude`, `~/.codex`, `~/.config/herdr`) stay. On Bazzite, once the vendor copies in the shared `~/.local/bin` are gone, `claude` and `codex` live only in the box's Homebrew, and the host no longer runs them.

**On a box machine (`installTarget = "distrobox"`), the vendor copies of `herdr-cli`, `claude-code` and `codex` are accepted.** Their catalog rows mark the vendor copy `accept:`, so in the box and on its host a copy from the vendor's installer in `~/.local/bin` counts as the install: `dotfiles apps preview` shows it installed, `chezmoi apply` doesn't skip it, and drift reports no `app-missing` or `app-vendor` for it. The vendor's own updater keeps it current. Where there is no copy, Homebrew in the box installs the app as before, and `vendor remove` still hands a copy to Homebrew if you want that. On macOS and on a Linux host, nothing changes. The host's bash runs each of these names in the box ([above](#where-things-run)). Update Homebrew-owned apps with `brew upgrade`. Apps whose casks update themselves (`auto_updates`) keep doing so.

## Drift

`dotfiles drift`, which `/codify` reads, compares the selection with what is installed. It reports:

- `app-missing`: selected but not installed. Run `dotfiles apps install <app>`, or `dotfiles apply`.
- `app-unselected`: a catalog app installed by its route (Homebrew, apt in the box, or its installer) but not selected. Run `dotfiles apps enable <app>`, or keep it through `/codify`.
- `app-retired`: selected, but the catalog no longer has it. `chezmoi apply` and `install` warn and skip it until you run `dotfiles apps disable <app>`.
- `app-version`: a selected pinned release (`herdr-core`) is installed at another version than the catalog pins, with the version found. Move the pin in `lib/workstation-apps.tsv`, or bring the copy to the pin with the vendor's own tool (for hc, Herdr's core installer with `HC_VERSION` set to the pin), which swaps it without stopping running terminals.
- `app-vendor`: a selected app also has a copy Homebrew doesn't manage. Run `dotfiles apps vendor remove <app>`. Never for an accepted vendor copy on a box machine ([above](#one-copy-per-app-homebrew-owns-the-clis)).
- `app-unselected-vendor`: a catalog app installed by hand (a vendor installer, `npm install -g`, or a downloaded macOS app) but not selected, with the copy's path. Run `dotfiles apps enable <app>`, then `dotfiles apps vendor remove <app>` so Homebrew takes over.

## Left to you

- Signing in to every app, desktop-control permissions and credential stores. Never copy another machine's auth files.
- Each desktop app's first-run choices: at Comfy Desktop's first launch, create a ComfyUI instance. Keep the NVIDIA build it preselects for the GPU, and skip a starter template if you don't want its models downloaded. Its folders are already under `~/ComfyUI` ([below](#comfy-desktop-folders)), and each `comfyui.modelsDirs` folder that exists is already in its Shared Models ([below](#comfy-desktop-model-folders)). Also Blender's preferences and add-ons: to render on the GPU, pick OptiX or CUDA under Preferences > System. Herdr Desktop's own settings in `~/.config/herdr-app` are separate from the herdr CLI's `~/.config/herdr`, and this repo doesn't write them.
- GPU drivers. `lib/distrobox/ubuntu-dev.ini` sets `nvidia=true`, and every apply in the box adds the NVIDIA EGL and Vulkan manifests that distrobox doesn't map (`lib/distrobox/nvidia-manifests.sh`). Without them, native Wayland and Vulkan apps silently render on the CPU. Rebuilding an existing box to get the GPU is RUNBOOK §9c.

The tests use stub `brew`, `apt-get`, `curl`, `sha256sum`, `sha512sum`, `distrobox-export`, `xdg-mime` and `npm` in a throwaway home. They show the routing and guard logic, not that a real app installs, launches or uses the GPU.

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

It creates each folder first, and that matters. At every launch Comfy puts `inputDir` and `outputDir` back to `~/ComfyUI-Shared` when their folder is missing, and lists `~/ComfyUI-Shared/models` first, as the primary, when none of its models folders exists. A first launch of Comfy Desktop 1.2.2 in a throwaway container kept all five keys when the folders existed, and reverted those three when they didn't. Setting `firstUseCompleted` changes nothing about the folders, so dotfiles leaves it alone, and Comfy's first-run setup still runs. That setup creates your first ComfyUI instance in `~/ComfyUI/installs`.

The first run is done once `settings.json` has `firstUseCompleted`, or Comfy has recorded an instance in `~/.local/share/comfyui-desktop-2/installations.json`. From then on the folders are Comfy's: change them in its Settings. A later `comfyui.root` change doesn't move them, and nothing is ever moved or deleted. A Comfy that already ran keeps its folders, such as `~/ComfyUI-Installs` and `~/ComfyUI-Shared`. To start one over under `~/ComfyUI`, quit Comfy and remove its first-run state yourself: the `settings.json` and `installations.json` above, which also resets its other preferences. Then run `dotfiles apply`. Comfy then no longer lists the old instance, but its files stay where they were until you delete them. Like the model folders, this skips while Comfy is running: quit it, then run `dotfiles apply`.

On macOS this is not managed yet. The Homebrew cask is the same Comfy Desktop, and its code keeps the same `settings.json` in `~/Library/Application Support/Comfy Desktop`, but that hasn't been checked on a Mac. Choose the folders in its first-run setup.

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

The catalog selects installation routes. Only Blender, Comfy Desktop and herdr-core
are pinned, and the pin applies to a fresh install; a pin is bumped in
`lib/workstation-apps.tsv`, with the vendor's published sum. Updating installed
binaries happens on the machine, separately from merging a dotfiles PR.
For Homebrew-owned apps and vendor apt packages, refresh the package indexes first:

```sh
brew update
brew outdated --greedy
brew upgrade --greedy
sudo apt-get update
sudo apt-get install --only-upgrade chatgpt claude-desktop
```

Run those inside `ubuntu-dev` on Bazzite. Only include installed packages in the
apt command. Homebrew upgrades all its installed packages here, including casks
that can update themselves. Herdr desktop uses its own updater, which also moves hc on; `app-version` then
shows hc ahead of the pin until the pin is bumped. Vendor-installed
Claude Code and Codex copies must be updated by their original installers, or
explicitly handed over to Homebrew as described above; Homebrew does not update
those copies. Host apps outside this catalog use their host package managers.
An empty outdated list from cached indexes does not establish that the installed
versions are current.
