# dotfiles

Terminal setup as code for macOS and Linux: Ghostty, herdr, zsh with Starship, Claude Code and Codex, and bat/delta/glow, all on the dark Catppuccin Mocha theme. Managed with [chezmoi](https://chezmoi.io) and a Homebrew `Brewfile`. A fresh install starts minimal, and everything heavier is an option you turn on ([below](#what-a-fresh-install-gets)).

## What a fresh install gets

Accept the defaults `chezmoi init` offers and you get the terminal, herdr, the agent CLIs and the tools they and this repo's checks need. Nothing else:

- **Terminal:** Ghostty on macOS (on Linux, your terminal: Ptyxis gets the theme), the JetBrains Mono fonts, zsh with Starship, fzf, fzf-tab, zoxide, eza and the autosuggestion and highlighting plugins, plus bat, git-delta, git-lfs, glow and tmux, and oh-my-zsh (cloned at a pinned commit when `~/.oh-my-zsh` is missing; `~/.zshrc` is never rewritten).
- **herdr, Claude Code and Codex:** the `herdr-cli`, `claude-code` and `codex` workstation apps, ticked by default. Claude Code and Codex get the crew plugins, the Impeccable skill, the `/lastreply` and `/codify` skills and the spoken-alert hooks (on macOS they speak through the built-in `say`; on Linux they need the `voice` tool set and a local voice, RUNBOOK section 5).
- **Agent and repo prerequisites:** `gh` and `jq`, Node through fnm (and Homebrew's `node`), `uv`, the 1Password CLI, and `bats-core`, `shellcheck`, `actionlint` and `gitleaks` for this repo's checks and the validation pipeline.

Every option below is off on a fresh install. Each says what it adds and how to turn it on or off; CUSTOMIZE.md has the details.

| Option | What it adds | On / off |
|---|---|---|
| Tool set `voice` (spoken alerts and dictation) | VoiceInk (macOS push-to-talk), ffmpeg (a short lead-in so alerts aren't clipped) and, on Linux, pulseaudio's `paplay`/`parecord` and whisper.cpp, which spoken alerts and `dictate` need, plus their models (whisper.cpp's large-v3-turbo and Kokoro, about 900 MB, pinned and checksum-checked, downloaded at apply when missing) | `dotfiles toolsets on voice` / `dotfiles toolsets off voice` |
| Tool set `cloud` (AWS from the terminal) | the AWS CLI | `dotfiles toolsets on cloud` / `dotfiles toolsets off cloud` |
| Tool set `browser-automation` (a browser for agents) | one bundle: pinned chrome-devtools-axi, chrome-devtools-mcp, Playwright CLI and Chrome for Testing with its own profile, headless, as the default; the `agent-browser` helper; a SessionStart hook that shows only that browser. Your own Chrome only per command, where the settings file allows it ([docs/browser.md](docs/browser.md)) | `dotfiles toolsets on browser-automation` / `dotfiles toolsets off browser-automation` |
| Tool set `agent-tooling` (agent development work) | pinned no-mistakes and treehouse from their vendors' checksum-checked releases, and the axi CLIs `gh-axi`, `tasks-axi`, `quota-axi` and `lavish-axi` as npm globals of fnm's Node ([docs/agent-dev.md](docs/agent-dev.md)) | `dotfiles toolsets on agent-tooling` / `dotfiles toolsets off agent-tooling` |
| Tool sets `cluster-ops` (Kubernetes and Talos clusters), `infra-as-code`, `containers` | kubectl, helm, argocd, talosctl and omnictl; terraform and ansible; the docker CLI | `dotfiles toolsets on <set>` / `dotfiles toolsets off <set>` |
| A single tool inside a set | for example only kubectl and helm from `cluster-ops`, or every agent-tooling tool but treehouse | `dotfiles toolsets on <tool>` / `dotfiles toolsets off <tool>` |
| Workstation apps `herdr-desktop`, `claude-desktop`, `chatgpt-desktop` | the Herdr, Claude and ChatGPT desktop apps | `dotfiles apps enable <app>` / `disable <app>` |
| Workstation app `openclaw` | OpenClaw's desktop app and local gateway, from its pinned, checksum-checked Ubuntu package; on Bazzite in the box, with the gateway started there at login by an autostart entry, never a service (no providers, keys or plugins set up; Linux x86_64, not managed on macOS) | `dotfiles apps enable openclaw` / `disable`. Deprecated, gone in v2.0.0: [docs/workstation-apps.md](docs/workstation-apps.md#openclaw-is-deprecated) |
| Workstation app `infinitary` | Infinitary, a first mate and crew of coding agents (diagnostics off by default; no accounts or agents set up; Linux x86_64, not managed on macOS) | `dotfiles apps enable infinitary` / `disable` |
| Workstation app `obsidian` | Obsidian, for Markdown vaults and Canvas storyboards (no vaults, plugins or settings managed) | `dotfiles apps enable obsidian` / `disable` |
| Workstation apps `blender`, `comfyui` | Blender and Comfy Desktop (Comfy downloads no models) | `dotfiles apps enable blender comfyui` / `disable` |
| Machine settings file | Linux network shares with FS-Cache, Comfy Desktop model folders, whether agents may attach to this machine's own Chrome, and agent secrets: agents use 1Password by reference only, through a pinned `op`, the `agent-secret` write wrapper, `agent-secret-run` and a guard hook with deny rules for Claude Code and Codex ([docs/agent-secrets.md](docs/agent-secrets.md)) | `~/.config/dotfiles/settings.toml` ([docs/settings.md](docs/settings.md)) |
| `operatorHome` | a new classic Operator home (the public [pixeloven/operator](https://github.com/pixeloven/operator) at a pinned commit) and the `operator` command that opens it; an existing home is never written | a `[data]` key in `~/.config/chezmoi/chezmoi.toml` (CUSTOMIZE.md). **Deprecated, gone in v2.0.0:** move it to an extension first ([what to do](docs/operator-home.md#deprecated)) |
| `agentPlugins = false` | opts out of the crew plugins and the Impeccable skill, which are on by default | a `[data]` key in `~/.config/chezmoi/chezmoi.toml` |
| Extensions | other repos, public or private, layered over this one, each as its own chezmoi instance | `dotfiles ext add <url>@<tag>` / `dotfiles ext update <name> <tag>` / `dotfiles ext remove <name>` ([docs/extensions.md](docs/extensions.md)) |

`chezmoi init` asks once, in one menu grouped by job, for the tool sets (none ticked) and the workstation apps. The app sets are `agents` (Herdr, Claude Code and Codex; `herdr-cli`, `claude-code` and `codex` ticked), `creative` (Blender, Comfy Desktop), `desktop-chat` (the Claude and ChatGPT desktop apps), `editor` (VS Code), `notes` (Obsidian), `container-engine` (Docker's engine) and, last, `streaming` (Sunshine). It saves the answers in `~/.config/chezmoi/chezmoi.toml`. Each checkbox says what the set is for and what it holds: one item, or a group with its items named. After you pick, an optional step lets you tick or untick single tools and apps inside the groups you chose; tools left out are saved as `toolsetsExclude`, and the apps stay the `workstationApps` list, as before. `dotfiles toolsets` and `dotfiles apps` change them later and install what you turn on; `dotfiles toolsets list` describes every set, tool and app. Turning something off never uninstalls it; `dotfiles toolsets off <set|tool> --uninstall` does.

**Old set names keep working.** The tool sets used to be named after tools (`kubernetes`, `talos`, `terraform`, `ansible`, `aws`, `browser`, `agent-dev`). A config that still lists one installs exactly what it always did, now from the set it moved into (`kubernetes` is kubectl, helm and argocd from `cluster-ops`); the next `dotfiles toolsets on|off` rewrites it with the new names.

**Existing machines keep their packages.** Before this, `voice` and `aws` were in every machine's base Brewfile. They stay installed: `brew bundle` never uninstalls, and drift never flags a tool set's packages as `pkg-extra`. They are off in `dotfiles toolsets status`, though, and a rebuilt machine won't reinstall them. To keep them managed, run `dotfiles toolsets on voice cloud` once. Saved workstation app answers, an empty one included, are kept as they are; the new app defaults apply only to a machine answering for the first time.

**Mute:** `voice mute` and `voice unmute` silence or restore spoken alerts and summaries for Claude Code and Codex. `voice toggle` flips mute and can sit on a key in any desktop (RUNBOOK section 4c). `voice status` shows what is on.

## What's managed

| Managed in full (safe to publish) | Patched key by key (never committed) |
|---|---|
| `~/.config/ghostty/config.ghostty` | `~/.claude/settings.json`: only the hooks in `lib/claude-hooks.fragment.json` |
| `~/.config/herdr/config.toml` | `~/.gitconfig`: only the delta/merge keys in `home/.chezmoiscripts/run_onchange_after_20-gitconfig.sh`, and the `filter.lfs.*` keys `git lfs install --skip-repo` writes on every apply where `git-lfs` is installed (`home/.chezmoiscripts/run_after_21-git-lfs.sh`) |
| `~/.config/bat/config`, glow's `glow.yml` (`~/Library/Preferences/glow/` on macOS, `~/.config/glow/` on Linux) | |
| `~/.claude/hooks/speak-alert.sh`, `~/.claude/skills/codify/`, the voice helpers `~/.local/bin/voice`, `speak-kokoro`, `voice-cloud` and (Linux) `dictate` (their packages come with the `voice` tool set), `~/.local/bin/dotfiles` with its tools in `~/.local/libexec/dotfiles/`, and the old names `toolsets`, `workstation-apps`, `dotfiles-settings` and `dotfiles-ext` in `~/.local/bin` (deprecated aliases until the next release) | `~/.zshrc`: only the source line in its `# >>> dotfiles >>>` block |
| `~/.config/zsh/`, `~/.config/starship.toml` | |
| With the `browser-automation` tool set (opt-in): `~/.local/bin/agent-browser`, `~/.config/agent-browser/settings`, and the pinned install in `~/.local/share/agent-browser` | `~/.claude/settings.json` and `~/.codex/hooks.json`: the bare `chrome-devtools-axi` SessionStart hook is removed (docs/browser.md) |
| With the `agent-tooling` tool set (opt-in; each tool unless left out with `toolsetsExclude`): `~/.no-mistakes/bin/no-mistakes` with its `~/.local/bin` link, `~/.local/bin/treehouse`, and the axi CLIs in fnm's default Node, each installed when missing or older than its pin (docs/agent-dev.md) | |
| With `agentSecrets` in the settings file (opt-in): `~/.local/bin/agent-secret`, `~/.local/bin/agent-secret-run`, `~/.local/libexec/agent-secrets/`, `~/.claude/hooks/op-guard.sh`, `~/.codex/rules/agent-secrets.rules`, `~/.config/agent-secrets/config.json`, and the 1Password CLI pinned in `lib/agent-secrets.txt` in `~/.local/share/agent-secrets/bin` (docs/agent-secrets.md). The token file is yours, placed by hand | `~/.claude/settings.json` and `~/.codex/hooks.json`: only the op guard hook and deny rules in `lib/agent-secrets-claude.fragment.json` and `lib/agent-secrets-codex.fragment.json`, taken back out once the table is gone |
| `~/.oh-my-zsh`: cloned once at the commit in `lib/oh-my-zsh.txt` when missing, then left alone | |
| Linux with the `voice` tool set (opt-in): the models in `~/.local/share/whisper` and `~/.local/share/kokoro`, downloaded once from the pinned URLs in `lib/voice-models.txt` when missing and kept only if the sha256 matches | |
| Linux with Ptyxis: `~/.local/share/org.gnome.Ptyxis/palettes/catppuccin-mocha.palette` | Ptyxis GSettings: only the default profile's palette in `home/.chezmoiscripts/run_onchange_after_50-ptyxis.sh.tmpl` |
| | Claude Code, Codex and pi plugin registries (`~/.claude/plugins/`, `~/.codex/config.toml`, `~/.pi/agent/settings.json`, and the `pixeloven` entry under `extraKnownMarketplaces` in `~/.claude/settings.json`): only the plugins in `lib/agent-plugins.txt`, kept at its pinned crew release; a disabled one is never re-installed |
| Linux with `installTarget = "distrobox"` (Bazzite): the `claude-cli://` launcher `~/.local/share/applications/ubuntu-dev-claude-cli.desktop` with its helper `~/.local/libexec/dotfiles/claude-link` ([docs/workstation-apps.md](docs/workstation-apps.md#where-things-run)), Sunshine's display switch `~/.local/libexec/dotfiles/sunshine-display` ([docs/workstation-apps.md](docs/workstation-apps.md#sunshine-on-the-bazzite-host)), and the box's no-mistakes wrapper `~/.local/libexec/no-mistakes-box/no-mistakes` ([docs/agent-dev.md](docs/agent-dev.md#no-mistakes-in-the-box)) | distrobox's `ubuntu-dev.desktop`: only its Remove action is taken out; the host's `claude-cli` link default; in the box, the `http` and `https` defaults in `/etc/xdg/mimeapps.list` and `/usr/local/share/applications/dotfiles-host-browser.desktop` |
| Linux with `nfsShares` in the settings file (opt-in): `~/.config/network-shares/shares.conf` and `~/.local/bin/network-shares` | `/etc/systemd/system`: only the share units `network-shares install` writes, and with a cached share `/etc/cachefilesd.conf` (with sudo, never from an apply) |
| Linux with the `comfyui` workstation app selected: Comfy Desktop's folders under `comfyui.root` (`~/ComfyUI` by default) | Comfy Desktop's `settings.json`: before Comfy's first run, only its five folder keys (`installDir`, `modelsDirs`, `inputDir`, `outputDir`, `cacheDir`); with `comfyui.modelsDirs` in the settings file, only those folders in `modelsDirs` |
| | The Impeccable design skill (`~/.claude/skills/impeccable/`, `~/.agents/skills/impeccable/`, `~/.pi/agent/skills/impeccable/`): kept at the version in `lib/impeccable.txt` by its own installer |

Files that can hold secrets (`lib/denylist.txt`) are blocked by a pre-commit hook and by CI.
Private words and values are kept out by the fence: a word list that stays on your machine, a pre-push hook and a post-push public-pattern CI job (CONTRIBUTING.md, The fence).

## Rebuild a Mac

```sh
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
brew install chezmoi
chezmoi init --apply --source ~/Development/dotfiles pixeloven
```

Then follow [RUNBOOK.md](RUNBOOK.md) for the few steps that macOS won't let a script do.

## Set up Linux (on the host, or in a distrobox)

Tools install either on the Linux machine itself (a server, or any host where you want its own Homebrew) or only inside a distrobox (tested with Ubuntu 24.04 on Bazzite); `chezmoi init` asks which. For a distrobox, first create the box on the host from the tracked file (it shares your `$HOME`), then enter it:

```sh
distrobox assemble create --file ~/Development/dotfiles/lib/distrobox/ubuntu-dev.ini
distrobox enter ubuntu-dev
```

On Bazzite the box is the Linux workstation and the host is the display. Tools and desktop apps install in the box, which gets the host's NVIDIA GPU (`nvidia=true`). With Ptyxis, the default profile (labelled Host) opens the host, and a separate profile labelled `ubuntu-dev` opens the box's zsh.

Then, on the Linux host or inside the box (on a host, use its own package manager for the first line):

```sh
sudo apt-get update && sudo apt-get install -y build-essential procps curl file git zsh
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
brew install chezmoi
chezmoi init --apply --source ~/Development/dotfiles pixeloven
sudo chsh -s /usr/bin/zsh "$USER"
```

`chezmoi init` asks a few questions once. On Linux: which terminal you use (Ptyxis by default) and where tools install (`host` by default, `distrobox` suggested on an image-based host and in a box on one; with `distrobox`, nothing installs outside a container). On both OSes: which optional tool sets (then, optionally, which single tools in them) and which workstation apps to install, as checkboxes ([what a fresh install gets](#what-a-fresh-install-gets)). `dotfiles toolsets` and `dotfiles apps` change them later (CUSTOMIZE.md). With Ptyxis, `chezmoi apply` sets its Catppuccin Mocha palette and leaves the font alone (from a distrobox, on the host through `distrobox-host-exec`); with Ghostty, see RUNBOOK section 10. The Brewfile's `if OS.mac?` / `if OS.linux?` blocks pick the per-OS packages. On Linux, zsh puts Homebrew ahead of the system dirs so its Node and git win over apt's; on an image-based host (`/run/ostree-booted`) Homebrew stays last. Node comes from fnm on both OSes.

Then follow [RUNBOOK.md](RUNBOOK.md) section 9: fnm's Node and the global npm tools, your git name and email (dotfiles never sets them), the clipboard check, and, with a distrobox, moving the validation pipeline into the box. Each step says whether it applies to a Linux host, a distrobox, or both.

## Workstation apps

`chezmoi init` also asks which workstation apps to install: Herdr (CLI, runtime and desktop), Claude Code, Codex, Infinitary, OpenClaw, the Claude and ChatGPT desktop apps, Blender, Comfy Desktop, Obsidian and, on Bazzite only, VS Code, Sunshine and Docker's engine. The Herdr CLI, Claude Code and Codex are ticked by default; the desktop apps, Infinitary, OpenClaw, Blender, Comfy Desktop, Obsidian, VS Code, Sunshine and Docker's engine are yours to add. Every `chezmoi apply` installs the selected ones, so a rebuild is `chezmoi init --apply` plus that saved selection. `dotfiles apps` lists, previews, enables and disables them. Homebrew installs the CLIs and the macOS apps. On Linux, the Claude and ChatGPT desktop apps install from their vendors' apt packages: on Bazzite inside the `ubuntu-dev` box, where `distrobox-export` puts them in the host's menu. Comfy Desktop and Obsidian also install from their vendors' apt packages, and Blender from its official tarball. All three are pinned and checksum-checked, in the box on Bazzite, and exported to the host menu. VS Code installs in the box from Microsoft's signed apt repository and is exported the same way, so its terminal and tools are the box's; elsewhere it is not managed. Herdr desktop uses Herdr's official installer. herdr-core (`hc`), the target Herdr runtime, installs on Linux x86_64 from Herdr's official release, pinned and checksum-checked, into `~/.local/bin`; Herdr TUI (`herdr-cli`) stays during the move. OpenClaw installs from its official Ubuntu package, pinned and checksum-checked, in the box on Bazzite and exported to the host menu; its gateway starts in the box at login from an autostart entry, not a service, and Infinitary starts at login the same way. On Bazzite, `sunshine` (remote desktop and game streaming for Moonlight) runs on the host as LizardByte's RPM layered with rpm-ostree: dotfiles prints the commands and never layers it, then keeps its KMS, NVENC and LAN-only settings, its app list and its service (RUNBOOK.md section 14). `docker-engine` is layered on the host the same way: dotfiles prints one command that layers Docker's packages, enables its service and adds you to its group, for you to run before a reboot (RUNBOOK.md section 16). See [workstation apps](docs/workstation-apps.md) and RUNBOOK.md section 12.

## Machine settings (optional)

A few features are per machine and off unless you turn them on in one settings file, `~/.config/dotfiles/settings.toml` (schema v1, [docs/settings.md](docs/settings.md)). With no file, nothing changes. `chezmoi apply` validates it first and fails with one message, changing nothing, if it is wrong; `dotfiles settings check` runs the same check.

- **Network shares** (Linux): NFS shares mounted on first use, so a down server never holds up boot, optionally cached on local disk with FS-Cache. `network-shares install` (sudo, on the host) sets them up; network-shares never runs sudo from an apply. See [network shares](docs/network-shares.md) and RUNBOOK.md section 13. Deprecated in v1.5.0 and removed from core in v2.0.0, for an extension to carry ([why and what to do](docs/network-shares.md#deprecated)).
- **Comfy Desktop folders** (Linux): where its folders go before its first run, `~/ComfyUI` by default, and extra folders added to its Shared Models. See [workstation apps](docs/workstation-apps.md#comfy-desktop-folders).

## Extensions (optional)

This repo is a generic core. Other repos, public or private, can be layered over it as extensions: their own files, scripts, shell drop-ins, apps and settings values. A machine lists them in `~/.config/dotfiles/extensions.toml`, and `dotfiles apply` applies core and then each extension, in list order, each as its own chezmoi instance, after checking that no two manage the same file. Install core first, then add extensions: `dotfiles ext add <url>@<tag>`. `dotfiles apply --only <name>` applies one extension and `--core` core alone. One extension can pin the core release the machine runs, and an extension can add its own `dotfiles <command>`. A plain `chezmoi apply` still applies core alone. See [docs/extensions.md](docs/extensions.md).

## Day to day

- Change something: see [CUSTOMIZE.md](CUSTOMIZE.md).
- Changed something by hand? Run `/codify` in Claude Code. A new session also tells you when there's something to codify.
- `dotfiles apply` makes the machine match the repo: core, then each listed extension. Run without a terminal and without passwordless sudo (an agent), it skips the steps that need root, applies the rest, lists the skipped commands at the end and exits 3 ([steps that need root](docs/workstation-apps.md#steps-that-need-root)). A plain `chezmoi apply` still applies core alone, and `chezmoi diff` shows repo vs machine for core.
- `dotfiles help` lists every command: `apply`, `check`, `pin` and `status` for core and the extensions, `ext` for the extension list, the `toolsets`, `apps`, `settings`, `openclaw`, `drift` and `fence` tools, and any command an extension adds. The old names (`toolsets`, `workstation-apps`, `dotfiles-settings`, `dotfiles-ext`) still work until the next release, and say what replaces them.
- Tests: `bats tests/`. Tests tagged `machine` check the live install; skip them with `bats --filter-tags '!machine' tests/` (as CI does).
