# Runbook: manual steps

Steps that scripts can't do, or that the OS asks you to approve yourself. Each one ends with a **Done when** check. A new Linux machine starts at section 9 instead of section 1.

## 1. New Mac bootstrap

1. Install Homebrew and chezmoi, then run `chezmoi init --apply` (see README). It asks once, in one menu by job, which optional tool sets (`cluster-ops`, `infra-as-code`, `cloud`, `containers`, `voice`, `browser-automation`, `agent-tooling`; none ticked) and app sets (section 12: `agents`, with `herdr-cli`, `claude-code` and `codex` ticked, then `creative`, `desktop-chat`, `editor`, `notes` and `streaming`) to install, each checkbox saying what the set is for and what it holds; then, optionally, which single tools and apps inside the chosen groups to tick or untick. It then installs the minimal Brewfile base and what you picked natively. Tick `voice` for VoiceInk and the alerts' ffmpeg (sections 4 and 5), or add it later with `dotfiles toolsets on voice`. Tick `agent-tooling` for no-mistakes, treehouse and the axi CLIs ([docs/agent-dev.md](docs/agent-dev.md)).
2. Keep `herdr-cli`, `claude-code` and `codex` ticked among the workstation apps (or later run `dotfiles apps enable herdr-cli claude-code codex`). `chezmoi apply` installs them with Homebrew, which owns and updates them (`brew upgrade`). If one of them is already installed another way, `dotfiles apps vendor` shows that copy and `dotfiles apps vendor remove <app>` hands it to Homebrew (section 12).
3. Run `herdr integration install claude` (and `herdr integration install pi` if you use Pi).
4. In the repo, enable the secret guard and the fence's pre-push hook: `git -C ~/Development/dotfiles config core.hooksPath .githooks`. If you maintain this repo, also make your fence word list: a file of words and values that must never reach this public repo, one per line, at `~/.config/dotfiles/fence.txt`, mode 600, made by hand and never committed (CONTRIBUTING.md, The fence). Without it the fence warns and passes.
5. Shell: oh-my-zsh needs nothing from you. When `~/.oh-my-zsh` is missing, `chezmoi apply` installs it at the commit pinned in `lib/oh-my-zsh.txt`, as its installer would with `--unattended --keep-zshrc`: it never writes `~/.zshrc` and leaves an existing `~/.oh-my-zsh` alone. Then Node through fnm: `fnm install 22 && fnm default 22`. With the `agent-tooling` tool set on, run `dotfiles apply` in a new tab: it installs `gh-axi`, `tasks-axi`, `quota-axi` and `lavish-axi` at their pins (no-mistakes and treehouse came with the first apply). `npm install -g` any other global tools you use, such as pi. For a browser agents can drive, turn on the `browser-automation` tool set (`dotfiles toolsets on browser-automation`, [docs/browser.md](docs/browser.md)) instead of installing `chrome-devtools-axi` by hand, and don't run `chrome-devtools-axi setup hooks`. Without oh-my-zsh, `dotfiles.zsh` still loads with plain completion. Claude Code and Codex get crew and its packs and the Impeccable skill in the apply that installs them; after installing pi, run `dotfiles apply` again so it gets them too.
6. Git identity, by hand, because dotfiles never sets it: `git config --global user.name "Your Name"` and `git config --global user.email you@example.com`. Optionally, add a separate PixelOven identity as in section 9a step 7.
7. Do steps 2–4 of this runbook.

**Done when:** `bats ~/Development/dotfiles/tests/` passes and `~/Development/dotfiles/lib/agent-plugins.sh check` and `~/Development/dotfiles/lib/impeccable.sh check` print nothing (with `agent-tooling` on, `~/Development/dotfiles/lib/agent-dev.sh check` too).

## 2. macOS permissions for Ghostty

macOS only.

1. System Settings → Notifications → Ghostty: turn on **Allow notifications**.
2. System Settings → Privacy & Security → Accessibility: turn on **Ghostty**. The global `cmd+`` drop-down terminal needs this.
3. Quit and reopen Ghostty.

**Done when:** `sleep 35` in a Ghostty tab you then switch away from posts a notification, and `cmd+`` opens the drop-down terminal from any app.

## 3. Claude Code theme

1. Restart Claude Code once after the first `chezmoi apply`, so it sees `~/.claude/themes/`.
2. Run `/theme` and pick **Catppuccin Mocha**. That choice is stored in `~/.claude.json`, which this repo never tracks.

**Done when:** inline code and commands show in peach and your own messages sit on a slightly lighter band.

## 4. Dictation

There are two layers, on both OSes: Claude Code's own `/voice` for Claude Code prompts, and one global push-to-talk key for everything else (Codex, a shell, any herdr pane). Neither needs root, uinput or an input daemon, and neither is tied to one desktop.

### 4a. Claude Code `/voice` (hold Space)

`/voice` streams your speech to Anthropic for transcription. That uses no messages or tokens, but it needs a Claude.ai login, not an API key. Dotfiles never turns it on for you.

1. *Both OSes.* In Claude Code, run `/voice hold`. Then hold **Space** while you speak and let go to stop. `/voice tap` toggles instead, and `/voice off` turns it off. The setting is stored in your untracked `~/.claude/settings.json`.
2. *Optional.* To skip the short warmup of a held Space, bind a modifier combo in `~/.claude/keybindings.json`: `voice:pushToTalk` in the `Chat` context, for example `meta+k`.
3. *macOS.* There's nothing to install. Allow microphone access for your terminal when macOS asks.
4. *Linux distrobox (and a Linux host without ALSA tools).* Claude Code records through ALSA (`arecord`, or SoX `rec`). The box sees `/dev/snd`, but nothing routes ALSA to the desktop's PipeWire. Inside the box, run `sudo apt-get install -y alsa-utils pipewire-alsa`. This installs into the box only. Don't add `~/.asoundrc`, because the box shares your home with the host.
   **Done when:** `arecord -l` lists a capture device, and `arecord -d 3 -f S16_LE -r 16000 /tmp/voice-check.wav` records three seconds into a file larger than 44 bytes.
   If Claude Code ends up using SoX, also run `sudo apt-get install -y sox libsox-fmt-pulse`.

**Done when:** holding Space in a Claude Code prompt and speaking types the text.

### 4b. Global push-to-talk

*macOS.* VoiceInk (from the `voice` tool set: `dotfiles toolsets on voice`) does on-device transcription with local Whisper or Parakeet models and custom words.
1. Open VoiceInk, download a local model (Parakeet or Whisper large-v3-turbo), and allow Microphone and Accessibility access.
2. Set its shortcut, for example a held Right Option, and turn on pasting into the active app.
3. Superwhisper and Wispr Flow are paid alternatives. Apple Dictation (System Settings → Keyboard → Dictation, **Press 🌐 twice**) needs nothing installed.

*Linux.* `dictate` (`~/.local/bin/dictate`) is a toggle. The first press starts recording. The second press stops it, transcribes locally with whisper.cpp (from the `voice` tool set, with pulseaudio's `parecord`: `dotfiles toolsets on voice`), and types the text into herdr's focused pane: Claude Code, Codex or a shell. If herdr isn't running, or no pane has focus, the text goes to the clipboard with a notification.
1. The speech model (about 550 MB) needs nothing from you: with the `voice` tool set on, `chezmoi apply` downloads it where you run tools (in a distrobox setup, inside the box) to `~/.local/share/whisper/ggml-large-v3-turbo-q5_0.bin`, from the pinned URL in `lib/voice-models.txt`, and keeps it only if its sha256 matches. A file already there is left alone. Turning the set on (`dotfiles toolsets on voice`) runs that apply.
   **Done when:** `whisper-cli --help` prints its usage, and running `dictate` twice in a herdr pane types what you said into that pane.
2. Bind `dictate` to one key in your desktop: see section 4c. It works the same on any desktop.
   **Done when:** with a herdr pane focused, pressing the key shows "Listening…", and after you speak, pressing it again types your words into that pane.
3. *Optional.*
   - `DICTATE_PROMPT` lists words to expect, such as repo and tool names.
   - `DICTATE_MODEL` points at another ggml model.
   - `dictate --cancel` throws a recording away.
   - For the cloud engine, see CUSTOMIZE.md.

### 4c. Bind the keys (any desktop)

`dictate` (Linux) and `voice toggle` (mute on or off, both OSes) are plain commands. Bind each one to a key wherever your desktop lets you run a command on a key. Nothing here needs GNOME, and dotfiles never changes desktop settings for you. Pick keys that are free; Ctrl+Alt+D (dictate) and Ctrl+Alt+M (mute) are the suggestion.

The command to bind:

| Trigger | Linux distrobox | Linux host | macOS |
|---|---|---|---|
| Dictate | `sh -c 'distrobox enter ubuntu-dev -- "$HOME/.local/bin/dictate"'` | `sh -c '"$HOME/.local/bin/dictate"'` | VoiceInk's own key (4b) |
| Mute toggle | `sh -c '"$HOME/.local/bin/voice" toggle'` | `sh -c '"$HOME/.local/bin/voice" toggle'` | `~/.local/bin/voice toggle` |

The mute toggle needs only a shell, so it runs on a distrobox's host directly: the box shares your home and its mute file. Settings for `dictate`, such as `DICTATE_PROMPT`, go in its command, for example `sh -c 'distrobox enter ubuntu-dev -- env DICTATE_PROMPT="pixeloven, Bazzite" "$HOME/.local/bin/dictate"'`.

Where to bind it:
- **GNOME:** Settings → Keyboard → View and Customize Shortcuts → Custom Shortcuts → **+**, with a name, the command and the key. Optional, from a terminal on the host when `echo "$XDG_CURRENT_DESKTOP"` says GNOME, the same thing for dictate. Its first command replaces your list of custom shortcuts, so if `gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings` already lists paths, keep them in the new list:
  ```sh
  p=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dictate/
  gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "['$p']"
  s="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$p"
  gsettings set "$s" name 'Dictate into herdr'
  gsettings set "$s" binding '<Control><Alt>d'
  gsettings set "$s" command "sh -c 'distrobox enter ubuntu-dev -- \"\$HOME/.local/bin/dictate\"'"
  ```
- **KDE Plasma:** System Settings → Keyboard → Shortcuts → **Add New** → **Command or Script**, paste the command, then set the key.
- **Sway or i3:** in the config, `bindsym Ctrl+Mod1+d exec sh -c '"$HOME/.local/bin/dictate"'`, then reload.
- **Hyprland:** `bind = CTRL ALT, D, exec, sh -c '"$HOME/.local/bin/dictate"'`.
- **Other desktops** (Xfce, Cinnamon, MATE and others): the keyboard settings' application or custom shortcuts take the same command.
- **macOS:** in the Shortcuts app, make a shortcut with a **Run Shell Script** action containing `~/.local/bin/voice toggle`. In its details, choose **Add Keyboard Shortcut**.

Desktop shortcuts fire on key press only, so both are toggles, not hold-to-talk.

**Done when:** each key works from any app: the mute key shows "Voice muted" and then "Voice unmuted", and `voice status` agrees.

## 5. Voice for spoken alerts

### 5a. macOS: Premium voice

macOS's free Premium voices run on-device and sound far more natural than the default. They can't be downloaded from a script. Once one is installed, the alert uses it automatically.

1. Open **System Settings → Accessibility → Read & Speak**. In macOS 26 this panel replaced "Spoken Content"; on macOS 15 and earlier it's still called Spoken Content. Shortcut: type `System voice` in the Settings search box.
2. Next to **System voice**, click the ⓘ (or the menu) → **Manage Voices…**
3. Expand **English**, then click the download icon next to **Zoe (Premium)**, which is the recommended voice. Ava (Premium) and Evan (Premium) are good alternatives. Each is about 300–500 MB.
4. Wait for the download to finish. You don't need to change the system voice itself.
5. Check: `say -v '?' | grep Premium` lists the voice.
6. Listen: `say -v "Zoe (Premium)" -r 120 "All done. Ready for you."`.

Until a Premium voice is installed, alerts use your macOS **System voice** (e.g. a Siri voice), which is already decent. If several Premium voices are installed, the alert uses the first one alphabetically. To pin one, set `SPEAK_ALERT_VOICE="Zoe (Premium)"`, or change the default in `speak-alert.sh` (see CUSTOMIZE.md). Kokoro (5b) is optional on macOS: set `SPEAK_ALERT_ENGINE=kokoro` and download its two model files by hand to `~/.local/share/kokoro` (the URLs and sha256 sums are in `lib/voice-models.txt`; `chezmoi apply` downloads them on Linux only).

### 5b. Linux: Kokoro, a local voice

On Linux, alerts use Kokoro-82M, an open voice model that runs on the CPU. It renders a WAV file, which `paplay` plays on the desktop's PipeWire, also from a distrobox; `paplay` comes with the `voice` tool set (`dotfiles toolsets on voice`). Until the model is downloaded (the apply that turns the set on does it), alerts stay silent and the log says `silent: no speech backend`.

1. The model files (about 340 MB) need nothing from you: with the `voice` tool set on, `chezmoi apply` downloads `kokoro-v1.0.onnx` and `voices-v1.0.bin` where you run tools (in a distrobox setup, inside the box) to `~/.local/share/kokoro`, from the pinned URLs in `lib/voice-models.txt`, and keeps each only if its sha256 matches. Files already there are left alone.
   **Done when:** `ls ~/.local/share/kokoro` lists both files.
   `kokoro-v1.0.int8.onnx` (about 90 MB) is a smaller alternative: point `SPEAK_KOKORO_MODEL` at it.
2. Warm it up once. uv fetches the Python packages on the first run, which takes a minute: `speak-kokoro --out /tmp/kokoro-check.wav "All done. Ready for you."`.
   **Done when:** `/tmp/kokoro-check.wav` exists, and `paplay /tmp/kokoro-check.wav` speaks the line.

### 5c. Both OSes: on and off, summaries

- Mute: `voice mute`, and `voice unmute` to hear alerts again. `voice toggle` flips it and shows a notification, so it suits a key (section 4c). Mute covers alerts and summaries for Claude Code and Codex. It is the file `~/.config/speak-alert/muted`, so `touch` and `rm` on that file work too.
- `voice status` shows the engine and whether it's ready, whether summaries are on, whether voice is muted, and where a cloud key would come from (never the key).
- Spoken summaries, opt-in: `touch ~/.config/speak-alert/summaries`. At the end of a turn, you hear the project name and the first sentence or two of the reply instead of "All done. Ready for you.". Mute still silences everything. Fleet workers and headless runs stay silent. Undo with `rm ~/.config/speak-alert/summaries`. Codex runs the new hooks only after you approve them in `/hooks`.
- `tail ~/.local/state/speak-alert/events.log` shows what each alert decided.

**Done when:** a Claude Code reply ends and you hear "All done. Ready for you." (or the summary) in your chosen voice, or nothing while muted.

## 6. Optional tactical shader

1. Download a scanline/CRT shader (e.g. from https://github.com/hackr-sh/ghostty-shaders) to `~/.config/ghostty/shaders/crt.glsl`.
2. In `~/.config/ghostty/config.ghostty`, uncomment `custom-shader = shaders/crt.glsl`.
3. Reload Ghostty with `cmd+shift+,` (`ctrl+shift+,` on Linux).
4. Like it? Run `/codify` to keep both files. If you don't like it or the fans spin up, re-comment the line.

**Done when:** the effect shows and `/codify` has recorded it, or you've reverted it.

## 7. Inline images check (herdr Kitty graphics)

1. `brew install chafa`, then inside a herdr pane run `chafa --format=kitty <some.png>`.
2. If no image appears or panes glitch, set `kitty_graphics = false` under `[experimental]` in the herdr config, run `herdr server reload-config`, and then `/codify`.

**Done when:** you see the image, or graphics are turned off and that change is codified.

## 8. One-time `~/.zshrc` cleanup and the nvm → fnm switch

For a Mac set up before the zsh config existed. Linux machines never had nvm; section 9 sets up fnm directly. `~/.zshrc` is never tracked: it holds an API key and the pnpm and antigravity PATH lines. Afterwards it keeps only those private lines plus the `# >>> dotfiles >>>` block that sources `~/.config/zsh/dotfiles.zsh`, which now loads oh-my-zsh (trimmed), the plugins, fnm and Starship.

1. Back up: `cp ~/.zshrc ~/.zshrc.bak-$(date +%Y%m%d)`.
2. `chezmoi apply`. This first apply is `chezmoi apply` because `dotfiles` isn't installed yet; later applies use `dotfiles apply`. It writes `~/.config/zsh/`, `~/.config/starship.toml` and the Ghostty font, and appends the marker block to `~/.zshrc`.
3. Edit `~/.zshrc` by hand and delete the oh-my-zsh lines (`export ZSH=…`, `ZSH_THEME=…`, `plugins=(git)`, `source $ZSH/oh-my-zsh.sh` and the commented template around them) and the three nvm lines (`export NVM_DIR=…` and the two `[ -s "$NVM_DIR/…" ]` lines). Keep the API key, the pnpm and antigravity lines and the marker block. Don't edit inside the block.
4. Record the global npm tools while nvm's Node is still active: `npm ls -g --depth=0`. At the time of the plan (`docs/plans/2026-10-24-zsh-setup.md`) these were, under Node 22.23.2: `@openai/codex@0.164.0`, `@earendil-works/pi-coding-agent@0.87.1`, `gh-axi@0.1.43`, `tasks-axi@0.2.6`, `quota-axi@0.1.66`, `lavish-axi@0.1.90`, `chrome-devtools-axi@0.1.44`, `gnhf@0.1.44`. Use the versions the command prints; they move.
5. Open a new tab, then `fnm install 22.23.2 && fnm default 22.23.2`, open another new tab, and `npm install -g` each tool at the version you recorded.
6. Verify in a fresh tab: `which node` points under fnm (not `~/.nvm`), and each tool resolves and runs, e.g. `codex --version`, `gh-axi --version`, `pi --version`. Check that Codex hooks and the fleet still find `gh-axi` and the other `-axi` tools.
7. Restart running Claude Code and Codex sessions; they keep their old PATH until restarted.

**Keep `~/.nvm` only until the operator's remote jobs know fnm.** Its one remaining use: the operator repo's `bin/fm-remote-job-lib.sh` builds remote-job PATHs from nvm's default Node and doesn't look for fnm yet. A fix that teaches it fnm has been sent upstream. Until that lands, leave `~/.nvm` untouched (it is also the rollback below) and upgrade both Node installs when it matters, since they drift apart. Once it lands and a remote job finds `node` without nvm, `rm -rf ~/.nvm`.

**Roll back:** `cp ~/.zshrc.bak-<date> ~/.zshrc` and open a new tab; nvm and the old prompt are back.

**Done when:** a new Ghostty tab shows the Starship prompt with icons, grey suggestions appear as you type, Ctrl+R, the Tab menu, `z` and `ls` work, `which node` is under fnm, every tool above prints its version, and `drift` reports no `~/.zshrc` finding.

## 9. New Linux bootstrap (on the host, or in a distrobox)

On Linux, `chezmoi init` asks once where tools install (`installTarget`). Each step below says which of the two setups it applies to; macOS uses section 1 instead.

- **Linux host** (`host`, the default): everything installs on the main OS, as on a Linux server or any machine where you want the host's own Homebrew, an image-based one included. Do 9a steps 2–9 on the machine itself. 9b–9d don't apply, and no-mistakes keeps its managed service.
- **Linux distrobox** (`distrobox`, suggested on an image-based host such as Bazzite, and in a box on one): tools install only inside an Ubuntu distrobox named `ubuntu-dev`. Do all of section 9: for a new machine 9a then 9b; for an existing box 9b, and 9d for what already reached the host; for a rebuild 9c, then 9d if you haven't yet.

On both OSes `chezmoi init` also asks, in one menu grouped by job in `lib/toolsets.txt`, which optional tool sets (`toolsets`, none by default) and workstation apps (`workstationApps`, section 12) to install. The tool sets are `cluster-ops` (kubectl, helm, argocd, talosctl, omnictl), `infra-as-code` (terraform from HashiCorp's tap, ansible), `cloud` (the AWS CLI), `containers` (the docker CLI), `voice` (pulseaudio and whisper.cpp on Linux, ffmpeg, VoiceInk on macOS), `browser-automation` (the agent browser, docs/browser.md) and `agent-tooling` (no-mistakes, treehouse and the axi CLIs, docs/agent-dev.md). The app sets are `agents` (herdr-cli, herdr-core, herdr-desktop, claude-code, codex, infinitary and openclaw; herdr-cli, claude-code and codex by default), `creative` (blender, comfyui), `desktop-chat` (claude-desktop, chatgpt-desktop), `editor` (vscode), `notes` (obsidian), `container-engine` (docker-engine) and `streaming` (sunshine), last. Each checkbox shows the set's description and whether it is one item or a group, with the items named. If you chose a group, it then offers an optional step to tick or untick single tools and apps in it; tools left out go in `toolsetsExclude`, and the apps are the `workstationApps` list. A machine that already answered one half (tool sets or apps) is offered only the other. `dotfiles toolsets on|off <set|tool>` changes both later, and `dotfiles toolsets list` describes every set and tool. A config with the older set names (`kubernetes`, `talos`, `terraform`, `ansible`, `aws`, `browser`, `agent-dev`) keeps installing what it did; the next `dotfiles toolsets on|off` rewrites it with the new names. A machine that answered the older yes/no ops tools question (`opsTools`) keeps that answer until `chezmoi init` turns it into sets without asking: yes is every set, no is none. A machine set up before the Brewfile base went minimal keeps its `voice` and `aws` packages installed, but those sets are off; run `dotfiles toolsets on voice cloud` to keep them managed and reinstalled on a rebuild. Each answer is asked once and kept in `~/.config/chezmoi/chezmoi.toml`; to change one, delete its line there and run `chezmoi init` again (the keys you may set by hand and keep through a re-init are `agentPlugins` and `operatorHome`). `chezmoi apply` never asks, so a machine set up before these questions keeps the defaults until you run `chezmoi init --source ~/Development/dotfiles pixeloven` once (in a box, from inside it); 9b step 1 does this for an existing box.

With `distrobox`: the box shares the host's `$HOME` (distrobox mounts it even with `--home`), so `~/.zshrc`, `~/.gitconfig`, `~/.oh-my-zsh`, `~/.local/bin`, fnm's Node, `~/Development`, `~/.no-mistakes`, chezmoi's config and the agents' sign-ins are the same files on both sides and survive a rebuild. Each side has its own Homebrew at `/home/linuxbrew/.linuxbrew`; the box's lives in the container and goes with it. Tools go in the box only: don't install anything with the host's `brew`, and use `distrobox-host-exec` only for the Ptyxis settings, the host's link handlers for exported box apps (section 12) and for `claude-cli://` links, the network share units (section 13), and read-only checks. Through the shared home, dotfiles also takes the Remove action out of distrobox's `ubuntu-dev.desktop` launcher, and writes a D-Bus guard for the host's document portal (`~/.local/share/dbus-1/services/org.freedesktop.portal.Documents.service`), so a private D-Bus session on the host (`dbus-run-session`) can't start a second portal that unmounts `/run/user/$UID/doc` and breaks Flatpak apps (docs/workstation-apps.md, R5). Don't start one there through `distrobox-host-exec` or `host-spawn` either: run a headless GUI test in the box. What runs on which side, and why, is in [docs/workstation-apps.md](docs/workstation-apps.md#where-things-run): prompts and agents run in the box; the host draws windows, holds secrets and devices, and runs consumer apps. On the host, chezmoi's Brewfile step skips itself (outside a container). The validation pipeline (no-mistakes) runs inside the box too (9b). Run every distrobox step inside the box unless it says host.

### 9a. Build the machine or the box

1. *Linux distrobox.* On the host, create the box from the tracked file: `distrobox assemble create --file ~/Development/dotfiles/lib/distrobox/ubuntu-dev.ini` (Ubuntu 24.04 with zsh and Homebrew's build tools, the shared home, and the host's NVIDIA GPU through `nvidia=true`). Every `chezmoi apply` in the box then adds the NVIDIA EGL and Vulkan manifests distrobox doesn't map (`lib/distrobox/nvidia-manifests.sh`). Then `distrobox enter ubuntu-dev`.
   **Done when:** inside the box, `echo $CONTAINER_ID` prints `ubuntu-dev`, `echo $HOME` prints your host home, and `/run/.containerenv` exists.
2. *Both Linux setups.* zsh as the login shell: `sudo chsh -s /usr/bin/zsh "$USER"`. In a box this edits only the box's `/etc/passwd` and the host keeps its shell; on a Linux host, install zsh with the system package manager first.
   **Done when:** in a new login (in a box: after `exit` and `distrobox enter ubuntu-dev` again), `ps -p $$ -o comm=` prints `zsh`, `echo $SHELL` prints `/usr/bin/zsh` (herdr's config pins Linux panes to `/usr/bin/zsh` whatever `$SHELL` its server started with; with a box, run herdr there, since the host has no zsh), and `which node` is not `/usr/bin/node` (Homebrew sits ahead of the system dirs, except on an image-based host, where it stays last).
3. *Both Linux setups.* Homebrew and chezmoi: the Homebrew installer from the README, then `eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"` for this shell only (don't add it to `~/.bashrc`, which the host reads too; `dotfiles.zsh` finds brew itself), `brew install chezmoi` and `chezmoi init --apply --source ~/Development/dotfiles pixeloven`. Answer `host` or `distrobox` to match your setup (in a box, `distrobox`), and tick the tool sets and workstation apps you want (section 12; `herdr-cli`, `claude-code` and `codex`, the agent setup, are ticked already; tick `voice` for spoken alerts and `dictate`).
   **Done when:** `brew bundle check --file ~/Development/dotfiles/Brewfile` says the dependencies are satisfied; with the `cluster-ops` and `infra-as-code` sets, `kubectl version --client` and `terraform version` print versions; and, in a box, `distrobox-host-exec /home/linuxbrew/.linuxbrew/bin/brew leaves` (the host's Homebrew) gained nothing.
4. *Both Linux setups.* oh-my-zsh: nothing to do. Step 3's apply installed it at the commit pinned in `lib/oh-my-zsh.txt` when `~/.oh-my-zsh` was missing, keeping the `~/.zshrc` chezmoi wrote (with `distrobox`, from the box; it lives in the shared home, so a box rebuild finds it there and leaves it alone).
   **Done when:** `~/.oh-my-zsh/oh-my-zsh.sh` exists and a new zsh shows the Starship prompt with grey suggestions as you type.
5. *Both Linux setups.* Node through fnm: `fnm install 22 && fnm default 22` (the Mac's major), open a new shell, and run `dotfiles apply` again: with the `agent-tooling` tool set on it installs `gh-axi`, `tasks-axi`, `quota-axi` and `lavish-axi` at their pins, after no-mistakes and treehouse in step 3's apply (docs/agent-dev.md). `npm install -g` any other global tools you use. The `browser-automation` tool set brings `chrome-devtools-axi`, pinned (docs/browser.md). Claude Code, Codex and herdr come from the workstation apps step 3 ticks by default, installed by Homebrew (in a box, the box's) with crew and its packs; `dotfiles apps enable herdr-cli claude-code codex` adds them later. Add `hc`, Herdr's runtime, with `dotfiles apps enable herdr-core` (section 12 step 2). Then run `herdr integration install claude`. On a box rebuild, Node, the npm tools and the sign-ins are already in the shared home, and step 3's apply reinstalls the apps into the new box.
   **Done when:** in a new shell `which node` is under fnm, `gh-axi --version`, `herdr --version` and `hc --version` print versions, and `~/Development/dotfiles/lib/agent-plugins.sh check` and `~/Development/dotfiles/lib/impeccable.sh check` print nothing (with `agent-tooling` on, `~/Development/dotfiles/lib/agent-dev.sh check` too).
6. *Both Linux setups.* Git identity, by hand, because dotfiles never sets it: `git config --global user.name "Your Name"` and `git config --global user.email you@example.com`.
   **Done when:** `git config user.name` and `git config user.email` print your values.
7. *Both Linux setups, optional.* If you want a separate identity for PixelOven repos, set it by hand. Write `~/.gitconfig-pixeloven` containing `[user]` and `email = <your GitHub noreply address>`, then add to `~/.gitconfig`:
   ```ini
   [includeIf "hasconfig:remote.*.url:https://github.com/pixeloven/**"]
       path = ~/.gitconfig-pixeloven
   [includeIf "hasconfig:remote.*.url:git@github.com:pixeloven/**"]
       path = ~/.gitconfig-pixeloven
   ```
   It needs git 2.36 or later, and it also covers the no-mistakes gate repos under `~/.no-mistakes/repos`, whose remotes are github.com/pixeloven URLs. Merges made on the GitHub website use the account's commit email instead; if you want those private too, Settings → Emails → "Keep my email addresses private" makes them use the noreply address.
   **Done when** (if you did this step): `git -C ~/Development/dotfiles config user.email` prints the noreply address and a non-PixelOven repo still prints the global one.
8. *Both Linux setups.* The repo's secret guard and fence hook (`git -C ~/Development/dotfiles config core.hooksPath .githooks`), the fence word list if you maintain this repo (section 1 step 4) and section 3, if this `$HOME` hasn't had them yet.
   **Done when:** `git -C ~/Development/dotfiles config core.hooksPath` prints `.githooks`, `fc-list | grep -q 'JetBrainsMono Nerd Font'` succeeds, and text you select in a herdr pane pastes into a host app with `ctrl+v` (herdr copies through the Brewfile's `wl-copy`/`xclip` when the terminal ignores OSC 52, as Ptyxis does).
9. *Both Linux setups, optional, with the `containers` tool set.* The Brewfile installs only the docker CLI, not an engine; point it at one. On a Linux host, use an engine running there. In a box there is none: point it at one on the host by adding a line to your own part of `~/.zshrc` (outside the dotfiles block). For Docker's engine (section 16): `export DOCKER_HOST=unix:///run/host/run/docker.sock`. For the host's podman: `export DOCKER_HOST=unix:///run/user/$UID/podman/podman.sock`. Those containers then run on the host, a deliberate crossing, which is why dotfiles doesn't set it.
   **Done when** (if you did this step): `docker ps` prints a header and no error.

**Done when:** every check above that applies passes and `bats ~/Development/dotfiles/tests/` passes (in a box, inside it).

### 9b. Move the validation daemon into the box

*Linux distrobox only.* One time per machine, with or without a rebuild. The box's `systemctl --user` is the host's (distrobox shares `/run/user/$UID`), so `no-mistakes daemon start` from the box installed its daemon as a host systemd unit. Its pipelines then ran on the host with the host's tools, and their test steps ran the Brewfile into the host's Homebrew. With `installTarget = "distrobox"`, `dotfiles.zsh` inside the box sets `NM_TEST_START_DAEMON=1`, which makes no-mistakes start a detached daemon instead of a service, and `NM_HOME=$HOME/.no-mistakes`, so the gate remotes and run history stay where they are. It also puts `~/.local/libexec/no-mistakes-box` first on `PATH`. That folder's `no-mistakes` sets both variables for every call (an `NM_HOME` already set wins), then runs the next `no-mistakes` on `PATH`. A process started from the box keeps that `PATH` even when its launcher drops other variables, as Firstmate does for its workers. The daemon serves every lane: only firstmate or you do this, with nothing running.

1. On a box set up before `chezmoi init` asked where tools install, record the answer, since `chezmoi apply` never asks: in the box, `chezmoi init --source ~/Development/dotfiles pixeloven`, answer `distrobox` (and the tool sets question, if it asks), then `dotfiles apply`. A box built with 9a has it already.
   **Done when:** in the box, `chezmoi execute-template '{{ .installTarget }}'` prints `distrobox`.
2. In a new zsh in the box (after `chezmoi apply`), check the variables.
   **Done when:** `echo $NM_TEST_START_DAEMON $NM_HOME` prints `1` and your `~/.no-mistakes` path, and `command -v no-mistakes` prints `~/.local/libexec/no-mistakes-box/no-mistakes` (as a full path).
3. Check that nothing is running: `no-mistakes daemon status`, `no-mistakes axi status`, and `no-mistakes runs` in each gated repo.
   **Done when:** no run is pending or running.
4. Retire the host unit. `no-mistakes daemon stop` alone isn't enough: the unit restarts itself and is enabled for the next login. From the box:
   ```sh
   distrobox-host-exec systemctl --user list-unit-files 'no-mistakes-daemon-*'
   distrobox-host-exec sh -c 'for f in "$HOME"/.config/systemd/user/no-mistakes-daemon-*.service; do [ -e "$f" ] || continue; systemctl --user disable --now "${f##*/}" && rm "$f"; done; systemctl --user daemon-reload'
   ```
   **Done when:** the first command lists no unit files and `ls ~/.config/systemd/user | grep no-mistakes` prints nothing.
5. Start the daemon in the box: `no-mistakes daemon start`.
   **Done when:** `no-mistakes daemon status` says it is running and `cat /proc/"$(jq -r .pid "$NM_HOME/daemon.pid")"/cgroup` does **not** show `user@1000.service/app.slice` (the host's user services; your uid may differ from 1000).

The detached daemon lives as long as the box. After a reboot or `distrobox stop`, the next `no-mistakes` command starts it again, in the box, whichever process in the box runs it. Before the wrapper, the zsh variables were the only guard. After the 2026-12-07 reboot the first command came from a Firstmate worker, whose launcher then passed on `PATH` and `NM_HOME` but not `NM_TEST_START_DAEMON`, and it installed the host unit again. Firstmate's worker launch allowlist now also passes on `NM_TEST_START_DAEMON` and `NM_HOME`, which covers its workers' calls by path too. If `distrobox-host-exec systemctl --user list-unit-files 'no-mistakes-daemon-*'` lists a unit, redo steps 3–5.

The wrapper doesn't cover a call that skips `PATH`. That means `~/.local/bin/no-mistakes` or `~/.no-mistakes/bin/no-mistakes` run by path, or a process whose `PATH` isn't the box zsh's, such as `distrobox enter ubuntu-dev -- no-mistakes` from the host. Run `no-mistakes` by name, from the box. The gate repos' git hooks call it by path, but they only reach a running daemon and never start one.

**Roll back:** `no-mistakes daemon stop`, then `env -u NM_TEST_START_DAEMON ~/.local/bin/no-mistakes daemon start` reinstalls the host unit; it runs no-mistakes by path, since the wrapper would set the variable again.

### 9c. Destroy and rebuild the box

*Linux distrobox only.* Destroying the box removes only the container: its apt packages (including the desktop workstation apps; Blender's tarball is in the shared home and stays), its Homebrew (with any tool sets and workstation apps), the GPU manifests in its `/etc`, and whatever runs in it, such as herdr and the daemon. Everything in the shared home stays, including `~/Development` (the repos, and the operator home with its state), `~/.no-mistakes`, `~/.treehouse` and every sign-in. Destroying it also doesn't undo anything it wrote to the host; that is 9d.

1. Ask every agent session that supervises work in the box (Claude Code, Codex, or Infinitary's crew) to stop dispatching, and let every lane finish or be torn down. If Infinitary is running in the box (deselecting it leaves it installed, and its autostart can still start it), then choose Quit Infinitary from its tray icon menu (closing the window leaves it running): its first mate stops when Infinitary quits. Its data stays in the shared home, in `infinitary` under `$XDG_CONFIG_HOME` (`~/.config` when unset).
   **Done when:** `treehouse status` in each project repo shows nothing leased, `no-mistakes axi status` shows no active run, and no Infinitary window or tray icon is left.
2. Stop the daemon. Once 9b is done it runs in the box: `no-mistakes daemon stop`. If 9b isn't done yet, do its steps 3–4 now, so no host unit is left behind.
   **Done when:** `no-mistakes daemon status` says it is not running.
3. End every agent session in the box (`/exit` in Claude Code), quit herdr (its server goes with the box), and close every shell in the box.
   **Done when:** in a host terminal, the box's own processes list no `claude`, `codex`, `herdr` or `infinitary`. On Podman, list the processes in the box's cgroup; every step must succeed, or the box is not shown quiet: `cg=$(podman inspect -f '{{.State.CgroupPath}}' ubuntu-dev) && case $cg in /?*) ;; *) false ;; esac && pids=$(find "/sys/fs/cgroup$cg" -name cgroup.procs -exec cat {} +) && [ -n "$pids" ] && ps -o comm= -p "$(printf '%s' "$pids" | tr '\n' ',')"` (an empty path or an unreadable cgroup stops it, instead of searching the cgroup root). On Docker: `docker top ubuntu-dev -eo pid,comm`. (The box shares the host's process table, so `pgrep` and Podman's `top -eo comm` also list host processes.)
4. On the host, in a host terminal (not a tab inside the box): `distrobox assemble create --replace --file ~/Development/dotfiles/lib/distrobox/ubuntu-dev.ini`. `--replace` removes the old `ubuntu-dev` and creates it again. Never add `--rm-home` to a `distrobox rm`: this box's home is your host home.
   **Done when:** `distrobox list` shows `ubuntu-dev` freshly created and `ls ~/Development` still lists your repos.
5. In the new box, do 9a steps 2–3 (zsh, then Homebrew and `chezmoi init --apply`). That apply reinstalls and re-exports the selected workstation apps, adds the GPU manifests again, and points the Ptyxis `ubuntu-dev` profile at the new box: its ID changes with every rebuild, so the Ptyxis script runs again. Everything else in 9a is in the shared home already: check each remaining step's **Done when** and skip it when it passes.
   **Done when:** 9a's final check passes, and in the box `nvidia-smi` lists the GPU and `vulkaninfo --summary` (from `sudo apt install vulkan-tools`) names the NVIDIA device, not llvmpipe.
6. Start the daemon (9b step 5, including its cgroup check) and herdr. If Infinitary is among the selected apps, also open "Infinitary (on ubuntu-dev)" from the host's menu (section 12, step 7): its first mate starts in the window from the state in `infinitary` under `$XDG_CONFIG_HOME` (`~/.config` when unset).
   **Done when:** the daemon and herdr run, and, with Infinitary selected, its window shows its first mate running and `dotfiles drift` reports no `app-autostart` for `infinitary`.

### 9d. Clean the host

*Linux distrobox only.* With `host` the host's Homebrew is meant to have these tools, so skip this. The daemon's pipeline runs on the host ran the Brewfile into the host's Homebrew (2026-10-25), and agent sessions then added `gh`, `git-delta` and `node` there, plus a few files in `~/.local/bin`, so the host daemon could push and lint. Remove them by hand, in a host terminal, each only at the point its step names. Skip a step for anything you use on the host. Credentials and user data are never deleted here.

1. Homebrew formulae the pipeline installed. Safe once 9b is done, so the pipeline no longer runs on the host:
   `brew uninstall awscli bat bats-core chezmoi eza fd ffmpeg fnm fzf-tab fzf gitleaks glow shellcheck starship tmux uv wl-clipboard xclip zoxide zsh-autosuggestions zsh-syntax-highlighting`, and `brew uninstall --cask 1password-cli` unless you use `op` on the host.
   **Done when:** `brew list --formula` shows none of them.
2. `node` and its links, added for the host daemon. Safe once 9b is done: `brew uninstall node && rm ~/.local/bin/node ~/.local/bin/npm`. Those links point at `/home/linuxbrew/.linuxbrew/bin`, which inside the box is the box's own Homebrew; the box's shells use fnm's Node either way.
   **Done when:** on the host, `command -v node npm` prints nothing.
3. `git-delta`, added by this section's old "delta on the host" step. Safe once 9b is done: `brew uninstall git-delta`. Leave the delta keys in `~/.gitconfig`: the box reads the same file. Run git in the box, or on the host use `git -c core.pager=less …`.
   **Done when:** on the host, `git -c core.pager=less log -1` works.
4. `gh`, added for host pushes. Safe once 9b is done, if you don't push from host apps: `brew uninstall gh`. Don't run `gh auth logout`: `~/.config/gh` is shared, so it would sign the box out too. Leave the credential helper in `~/.gitconfig` as well: its `/home/linuxbrew/.linuxbrew/bin/gh` path is the box's gh inside the box.
   **Done when:** on the host, `command -v gh` prints nothing, and in the box `gh auth status` is still logged in.
5. Then tidy Homebrew: `brew autoremove && brew cleanup --prune=all` (the second only clears the download cache).
   **Done when:** `brew leaves` prints only what you had before the box (plus anything you kept) and `brew list --cask` still lists your casks and the two JetBrains font casks.
6. Lint tools downloaded into `~/.local/bin` for the host's pipeline. Safe once 9b is done and the box has its own copy: in the box, `command -v -a shellcheck actionlint` lists another path for each one you remove. shellcheck and actionlint both come from the box's Homebrew (the Brewfile has had actionlint since the box's last `dotfiles apply`; run one if `command -v -a actionlint` in the box lists only `~/.local/bin`). Then `rm ~/.local/bin/shellcheck` and `rm ~/.local/bin/actionlint`.
   **Done when:** in the box, `shellcheck --version` and `actionlint --version` still print versions.
7. Empty directories a test run left: `rmdir ~/.config/.agents ~/.config/.aws ~/.config/.codex ~/.config/.git`. Safe any time; `rmdir` refuses a directory that isn't empty.
   **Done when:** `ls -d ~/.config/.agents` fails.
8. `claude-cli://` links. Nothing to remove: `dotfiles apply` in the box points the host's default for them at `ubuntu-dev-claude-cli.desktop`, which opens the box's Claude Code in a new Ptyxis window ([docs/workstation-apps.md](docs/workstation-apps.md#where-things-run)). Leave Claude Code's own `~/.local/share/applications/claude-code-url-handler.desktop` in place: if it is gone, Claude Code writes it again at its next start and takes the links back until the next apply.
   **Done when:** on the host, `xdg-mime query default x-scheme-handler/claude-cli` prints `ubuntu-dev-claude-cli.desktop`.

Keep:
- The font casks `font-jetbrains-mono` and `font-jetbrains-mono-nerd-font`. Ptyxis renders on the host and its Nerd Font glyphs come from them; uninstalling them deletes the fonts.
- `jq`, your own casks, and Homebrew itself (Bazzite ships it).
- The Ptyxis palette, `~/.local/share/org.gnome.Ptyxis/palettes/catppuccin-mocha.palette`, and the profile's palette setting.
- `~/.no-mistakes/`: the daemon's state, gate repos and run history, now used from the box.
- Everything else dotfiles and the box keep in the shared home, such as `~/.zshrc`, `~/.oh-my-zsh`, `~/.config/{zsh,herdr,chezmoi}`, `~/.local/bin/{no-mistakes,treehouse,lastreply}`, `~/.local/share/fnm` and `~/.treehouse`. The host's bash never reads the zsh files; the rest is the box's.
- Credentials and user data, always: `~/Development`, `~/.claude`, `~/.claude.json`, `~/.codex`, `~/.config/gh`, `~/.ssh`, `~/.local/share/keyrings`.

**Done when:** every check above passes, on the host `systemctl --user list-unit-files | grep no-mistakes` prints nothing, and Ptyxis keeps its font and Catppuccin Mocha palette.

## 10. Ghostty on Linux (only if you chose `ghostty`)

Ptyxis is the Linux default and needs nothing here. `chezmoi apply` installs the Catppuccin Mocha palette and sets it as the default profile's palette; the font stays the system's. On Bazzite (`installTarget = "distrobox"`), the default profile stays on the host, labelled **Host**, so a new window always opens the host. The same script adds a separate profile labelled `ubuntu-dev` for the box, found by that label on later runs. It sets the box's podman ID (looked up at apply time) and the custom command `/usr/bin/zsh -l`; without that command Ptyxis runs the host's bash in the box. A home from the earlier layout, where the default profile opened the box, gets its Host profile (or a new one) made the default, and the old default stays the `ubuntu-dev` profile. Until the box exists, only the palette is set. This section is for a machine whose `chezmoi init` answer was `ghostty`. Ghostty isn't on Flathub, so pick one of these:

- **AppImage via Gear Lever (recommended).** Download the community Ghostty AppImage (linked from https://ghostty.org/docs/install/binary), open it with Gear Lever on the host and let it integrate the app into the menu. Updates go through Gear Lever.
- **COPR via `rpm-ostree install ghostty`.** Works, but layers a package onto the host image, which Bazzite discourages. Only if you accept layering.
- **The community `.deb` inside the Ubuntu container**, then `distrobox-export --app ghostty` from inside the box to put it in the host's app menu.

When Ghostty runs on the host (AppImage or COPR) and your tools live in the container, uncomment `command = distrobox enter ubuntu-dev` in `~/.config/ghostty/linux.ghostty` (use your box's name from `distrobox list`), then `/codify`. A Ghostty exported from the container already starts inside it.

If programs in the container complain about an unknown terminal (`TERM=xterm-ghostty`; Ghostty's terminfo lives at a host path), copy the entry into the shared `~/.terminfo` by running `infocmp -x xterm-ghostty | tic -x -` on the host. herdr panes reset `TERM` to `xterm-256color`, so only the herdr client itself sees it. Not verified yet.

**Done when:** Ghostty opens from the app menu with the Catppuccin Mocha theme, a new tab lands in the container (`echo $CONTAINER_ID` prints the box), and `bats ~/Development/dotfiles/tests/ghostty.bats` passes.

## 11. 1Password in the shell (optional)

This repo installs only the 1Password CLI (`op`, the Brewfile's `1password-cli`) and sets no 1Password variables. Shell config that exports a service-account token or reads secrets with `op read` names vaults and token paths, so it belongs in a private [extension](docs/extensions.md) as a drop-in in `~/.config/zsh/conf.d/`, which `dotfiles.zsh` sources in every shell.

**Done when:** `op --version` prints a version where the CLI is installed.

## 12. Workstation apps

Herdr (CLI, runtime and desktop), Claude Code, Codex, Infinitary, OpenClaw, the Claude and ChatGPT desktop apps, Blender, Comfy Desktop, Obsidian and, on Bazzite only, VS Code, Sunshine (section 14) and Docker's engine (section 16), each selected on its own. The Herdr CLI, Claude Code and Codex are ticked by default; the rest are off until you select them. [docs/workstation-apps.md](docs/workstation-apps.md) has the per-platform table.

1. Pick the apps when `chezmoi init` asks (section 1 step 1, or 9a step 3), or later with `dotfiles apps enable <app>...`, which saves the choice and runs `chezmoi apply --include scripts`. Every `chezmoi apply` installs selected apps that are missing: Homebrew formulae and casks on macOS and, on Linux, in the box with `distrobox`. Linux desktop apps install with apt: in the box on Bazzite, exported to the host's menu, or natively on an Ubuntu host. Herdr desktop uses Herdr's official installer. On Bazzite, Herdr's terminals open in the box. Comfy Desktop installs from its vendor's apt package, and Blender from its official tarball into `~/.local/opt/blender`. On x86_64 both are checksum-checked, installed in the box and exported to the host's menu: `dotfiles apps enable blender comfyui` in the box. Before Comfy's first run, apply sets its folders under `~/ComfyUI` (`comfyui.root` in the settings file changes that), so open it only after an apply. No models are downloaded; `comfyui.modelsDirs` in the settings file adds model folders (section 13).
   **Done when:** `dotfiles apps preview` shows each selected app installed or manual, and `dotfiles drift` (or `/codify`) reports no `app-` findings.
2. *Linux.* Select Herdr's runtime too: `dotfiles apps enable herdr-core`. It installs Herdr's official `hc` release, pinned and checksum-checked, into `~/.local/bin`, the same on a Bazzite host or box and on an Ubuntu VM (x86_64). Herdr TUI (`herdr-cli`) stays alongside it during the move. On Bazzite, Herdr desktop and its core run in the box (step 6, and [docs/workstation-apps.md](docs/workstation-apps.md#herdr-runtime-herdr-core-and-herdr-tui)).
   **Done when:** `hc --version` prints the pinned version (`dotfiles apps preview herdr-core` says `the pinned release`), or `dotfiles drift` shows one `app-version` line for a copy Herdr's own updater moved on.
3. If an app was installed another way first (a vendor installer in `~/.local/bin`, `npm install -g`, or a macOS app from a download), installs skip it so there is only one copy. Run `dotfiles apps vendor` to list such copies. Then run `dotfiles apps vendor remove <app>`, which shows what it removes and asks first; settings and sign-ins stay. Then run `dotfiles apps install <app>`.
   *Linux distrobox:* a box set up before Homebrew owned the agent CLIs has the vendors' copies of herdr, Claude Code and Codex in the shared `~/.local/bin`, which the host runs too (R4 in [docs/workstation-apps.md](docs/workstation-apps.md#where-things-run)). Swap them at a quiet moment you pick, with no vendor Claude Code process running, so its updater cannot recreate `~/.local/bin/claude`. Install first, so Claude Code is never missing from `PATH` and Infinitary can keep starting Claude sessions. In the box:
   1. `brew install --cask claude-code@latest codex`, plus `brew install herdr` when `herdr-cli` is selected.
   2. `dotfiles apps vendor remove claude-code codex`, plus `herdr-cli` when it is selected.
   3. `hash -r`, then restart the herdr server and every agent session so they run the box's Homebrew copies. Afterwards the host no longer runs any of the three.
   A machine with Homebrew's older `claude-code` cask keeps it: it counts as the `claude-code@latest` install. To move to the latest channel, optionally, once: `brew uninstall --cask claude-code`, then `dotfiles apply`.
   *Linux distrobox, keeping them current:* Homebrew's `claude-code@latest` and `codex` casks don't update themselves, so `dotfiles apply` in the box also installs a daily systemd user timer on the host, `dotfiles-cli-upgrade.timer`, that runs `brew upgrade` in the box for exactly the selected `claude-code`, `codex` and `herdr-cli` ([Agent CLI upgrades](docs/workstation-apps.md#agent-cli-upgrades)). Check it on the host with `systemctl --user list-timers dotfiles-cli-upgrade.timer`; its log is `~/.local/state/dotfiles/cli-upgrade.log`. A missing, stale or not-running job shows in `dotfiles drift` as one `app-upgrade-job` line, with the repair.
   **Done when:** `dotfiles apps vendor` reports no copies outside Homebrew, `type -a herdr claude codex` lists one path for each, and on a box machine `dotfiles drift` reports no `app-vendor`, `host-agent` or `app-upgrade-job` findings. After a swap, `~/.local/bin/claude` has not returned ten minutes later.
4. Sign in to each app, and make each desktop app's first-run choices. Logins, models and preferences are never copied by dotfiles.
   **Done when:** each selected app starts signed in.

5. *Bazzite, VS Code.* VS Code moves into the box, like the Claude and ChatGPT apps, so its terminal and tools are the box's. dotfiles never touches host Homebrew, so the host cask goes by hand, after the box copy works:
   1. In the box: `dotfiles apps enable vscode`. It adds Microsoft's signed apt repository, installs `code` and exports it to the host's menu as "Visual Studio Code (on ubuntu-dev)".
   2. Open that launcher from the host's menu. In its terminal, `echo $CONTAINER_ID` prints `ubuntu-dev` and `command -v brew` prints the box's Homebrew. Sign in to Settings Sync or your extensions there if you use them.
   3. Quit every VS Code window, then on the host: `brew uninstall --cask visual-studio-code-linux`. Its settings in `~/.config/Code` are in the shared home and stay; the box copy reads the same folder.
   4. On the host: `xdg-mime query default x-scheme-handler/vscode`. If it doesn't print `ubuntu-dev-com.microsoft.VSCode.UrlHandler.desktop`, run `xdg-mime default ubuntu-dev-com.microsoft.VSCode.UrlHandler.desktop x-scheme-handler/vscode`, so `vscode://` sign-in links open the box's copy.
   **Done when:** the host's `brew list --cask` no longer lists `visual-studio-code-linux`, the app grid shows one VS Code, and its terminal is the box's zsh.

6. *Bazzite, Herdr desktop, once.* Herdr desktop used to run on the host, with its core. It now runs in the box with its core, so its terminals, agent menu and `hc run` all run in the box. The host core and the box core would share the same saved state in `~/.local/state/herdr-core`, so the host core has to stop before the box one starts. Running agents in its terminals end when it stops; let them finish first.
   1. Quit Herdr desktop on the host. In a host terminal, run `pgrep -af 'herdr-core (serve|hold)'`. If it lists a core, run `~/.local/bin/herdr-core server stop` on the host. It stops the core and parks its kept terminals; the box core gives them shells when it starts. Don't run `hc server status` there: with no core running, a host `hc` starts one.
      **Done when:** `pgrep -af 'herdr-core (serve|hold)'` prints nothing.
   2. In the box, move `hc` to the pinned release and select it. The catalog leaves a copy that is already there alone, so set the old one aside while no core runs: `mv ~/.local/bin/herdr-core ~/.local/share/herdr-core.bak && dotfiles apps enable herdr-core`. Delete the `.bak` once `hc --version` prints the pin.
      **Done when:** `hc --version` prints `hc 0.1.22`, and `dotfiles apps preview herdr-core` says `the pinned release`.
   3. In the box, with Herdr closed: `dotfiles apply`. It writes `~/.local/libexec/herdr-box/` and herdr-core's `shell`, exports "Herdr (on ubuntu-dev)" to the host menu, makes the installer's host launcher a hidden launcher for it, and sets Herdr's `core` setting. If `herdr-desktop` isn't selected yet: `dotfiles apps enable herdr-desktop`.
      **Done when:** `jq -r .core ~/.config/herdr-app/settings.json` prints `~/.local/libexec/herdr-box/herdr-core` (expanded), and `dotfiles drift` reports no `app-host-run` or `app-host-launch`.
   4. Open "Herdr (on ubuntu-dev)" from the host's app menu (a dock favourite for Herdr opens it too). In a new Herdr terminal, and in one from the agent menu, run `[ -e /run/.containerenv ] && echo box; echo $XDG_RUNTIME_DIR; command -v hc`. Then check the core: `p=$(hc server status --json | jq .pid); [ -e /proc/$p/root/run/.containerenv ] && echo core in box`.
      **Done when:** both terminals print `box`, `/run/user/<uid>` and `~/.local/libexec/herdr-box/hc`, the core check prints `core in box`, and `dotfiles drift` reports no `app-host-run`.

7. *Bazzite, Infinitary and OpenClaw.* Both install in the box like every other app, and their agents run there with the box's tools. Neither gets a host install, a host service or host copies of tools; their background parts start at login from autostart entries in `~/.config/autostart` that apply writes ([docs/workstation-apps.md](docs/workstation-apps.md#where-things-run), R7).
   1. *Infinitary.* In the box: `dotfiles apps enable infinitary`. Apply exports "Infinitary (on ubuntu-dev)" and writes `ubuntu-dev-infinitary.desktop`, which starts it at login with its first mate in the window. Open it from the menu and sign in. Leave its Settings > Start at login **off**: the app's own entry runs a box-only path the host can't start ([Infinitary](docs/workstation-apps.md#infinitary)).
      **Done when:** closing its window keeps its tray icon, and `dotfiles drift` reports no `app-autostart` for `infinitary`.
   2. *OpenClaw.* In the box: `dotfiles apps enable openclaw`, then, if `~/.openclaw/bin/openclaw` isn't there yet, `/usr/lib/OpenClaw/install-cli.sh --runtime-only` and `dotfiles apply` again, which writes `openclaw-gateway-ubuntu-dev.desktop`. With no OpenClaw config yet, `~/.openclaw/bin/openclaw onboard --mode local --skip-daemon`. Start the gateway on the host with `gio launch ~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop`, then open "OpenClaw (on ubuntu-dev)": it attaches and pairs itself. Never use **On this computer**, **Install service**, `openclaw gateway install`, `openclaw node install` or `openclaw connect --service`: from the box each writes a host unit ([OpenClaw](docs/workstation-apps.md#openclaw), first run).
      **Done when:** in the box `~/.openclaw/bin/openclaw gateway status` says `Connectivity check: ok`, and after a reboot `ss -ltn | grep 18789` shows the gateway, `ls ~/.config/systemd/user | grep -i -E 'openclaw|infinitary'` prints nothing (`systemctl --user list-unit-files` does list the autostart entries, as generated `app-…@autostart.service` units, and running apps as transient scopes), and `dotfiles drift` reports no `app-service` or `app-autostart`.

`dotfiles apps disable <app>` deselects an app without uninstalling it; `dotfiles drift` then lists it as `app-unselected` until you uninstall it or select it again.

## 13. Machine settings: network shares, FS-Cache and Comfy model folders (Linux, optional)

Off unless `~/.config/dotfiles/settings.toml` turns them on ([docs/settings.md](docs/settings.md)). The NFS server must already export each share to this machine, which is set up on the server, not here.

Network shares and FS-Cache are deprecated in v1.5.0 and leave core in v2.0.0 ([docs/network-shares.md](docs/network-shares.md#deprecated)). Until then these steps work as written, and apply and each `network-shares` command print one deprecation line. On a new machine, prefer an extension that carries them; before moving a machine to core v2.0.0, follow that page's steps.

1. *Both Linux setups.* Write the settings file: `schemaVersion = 1`, then one `[[nfsShares]]` table per share (`server`, `export`, `mountPoint`, and `mode`, `cache` if they differ from `rw` and uncached), and `[comfyui]` `root` or `modelsDirs` if Comfy needs them. For a disk that is already well filled, consider lower `[fscache]` limits ([docs/settings.md](docs/settings.md#keys)). Run `dotfiles settings check`, then `dotfiles apply` (in a box, from inside it).
   **Done when:** `dotfiles settings check` says the file is valid, and `network-shares` lists each share as `not installed`.
2. *Both Linux setups.* Install the mount units: `network-shares install`. It asks for your password: `sudo` on the host (from a box it runs there through `distrobox-host-exec`). It adds the NFS client if it is missing. With a cached share it also installs and enables cachefilesd; on an image-based host it prints `sudo rpm-ostree install --apply-live cachefilesd` instead (if `--apply-live` refuses after staging, cachefilesd is already layered for the next boot: check `rpm-ostree status` and just `systemctl reboot`; only when it is not staged yet, `sudo rpm-ostree install cachefilesd && systemctl reboot`), for you to run before running `network-shares install` again.
   **Done when:** `network-shares` shows each share as `automount active`, and with a cached share `fs-cache ...: cachefilesd active`.
3. *Both Linux setups.* `network-shares check`; with a box, run it there too.
   **Done when:** each share prints `ok`: read-write shares say you can write, read-only ones say read-only, and cached ones show `fsc`. After the first read from a cached share, `network-shares` shows `cache bound`.
4. *With Comfy Desktop and `comfyui.modelsDirs`.* Once each folder exists (a share is mounted), quit Comfy if it is open, then `dotfiles apply`. In a box, in the box.
   **Done when:** Comfy's Settings, Shared Models, lists each folder after the first one (`~/ComfyUI/models`, or `~/ComfyUI-Shared/models` for a Comfy set up before dotfiles set its folders).

## 14. Sunshine remote desktop on Bazzite (host, once)

Sunshine streams the Bazzite desktop and games to Moonlight clients, after SSH and with RDP as the fallback. It is LizardByte's RPM layered onto the host image, for KMS capture with NVENC, which works unattended. dotfiles prints the rpm-ostree commands and never runs them; once Sunshine is layered, each apply keeps its capture, encoder and network settings and its user service ([docs/workstation-apps.md](docs/workstation-apps.md#sunshine-on-the-bazzite-host)). Layering means one reboot, and slower image updates afterwards.

1. *If `ujust setup-sunshine` installed Sunshine before.* Its Flatpak or Homebrew copy would compete for the same ports, and it can't use KMS. On the host: `ujust setup-sunshine uninstall`. It asks whether to delete the Flatpak's settings; its web UI password and paired clients don't carry over either way, so steps 4 and 6 set them again.
   **Done when:** on the host, `flatpak info dev.lizardbyte.app.Sunshine` says it isn't installed, and `systemctl --user cat homebrew.sunshine` finds no unit.
2. Select it, in the box or on the host: `dotfiles apps enable sunshine`. Its apply prints the commands for this host's Fedora release, as in:
   ```sh
   sudo curl -fsSL -o /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:lizardbyte:stable.repo https://copr.fedorainfracloud.org/coprs/lizardbyte/stable/repo/fedora-45/lizardbyte-stable-fedora-45.repo
   sudo rpm-ostree install Sunshine
   systemctl reboot
   ```
   **Done when:** `dotfiles apps preview sunshine` prints those three commands, with the number `rpm -E %fedora` prints on the host.
3. On the host, at a moment you can reboot, run the printed commands in order. The repo file is LizardByte's COPR `lizardbyte/stable`; `rpm-ostree install` layers `Sunshine` (the name is case-sensitive) into the next boot, and the reboot boots it. The package gives `/usr/bin/sunshine` the `cap_sys_admin` capability KMS capture needs, and installs its udev rules for virtual input, which the reboot loads.
   **Done when:** after the reboot, `rpm -q Sunshine` on the host prints `Sunshine-2026.914.233613-1.fc45.x86_64` or a newer version.
4. Set the web UI's admin login before Sunshine ever starts, so no other device on the LAN can choose it first. On the host: `sunshine --creds <username> <password>`, with a username and password you keep in your password manager. It writes them, the password salted and hashed, to `~/.config/sunshine/sunshine_state.json` and exits. The command line lands in your shell history: start it with a space if your shell skips such lines, or delete the line afterwards. Until the login is set, apply leaves the service off and prints this step. (To reset the login later: the same command, then restart the service.)
   **Done when:** `~/.config/sunshine/sunshine_state.json` on the host has a `username` and a `password`.
5. `dotfiles apply`, in the box or on the host. It sets `capture = kms`, `encoder = nvenc` with `nvenc_preset = 4` and `nvenc_spatial_aq = enabled` (NVIDIA only), `upnp = disabled` and `origin_web_ui_allowed = lan` in `~/.config/sunshine/sunshine.conf`, writes `~/.config/sunshine/apps.json` with two apps, Desktop and Steam Big Picture, then enables and starts `app-dev.lizardbyte.app.Sunshine.service`. Both switch the host's display to the resolution the Moonlight client asks for, at the client's frame rate when the display offers it, with GNOME's `gdctl` for the stream, and back to its previous mode, refresh rate included, after; if the display has no mode of exactly that size (4K on a monitor without it), or more than one monitor is on, it stays at its native resolution. For the length of each stream, both also hold a GNOME idle and suspend inhibitor, so gamepad-only play doesn't blank or lock the host; `gnome-session-inhibit --list` on the host shows it as `sunshine` while a stream runs, and nothing after it ends. When Sunshine was already running, it shows the new app list after you restart it on the host, when no one is streaming: `systemctl --user restart app-dev.lizardbyte.app.Sunshine.service`.
   **Done when:** on the host, `systemctl --user is-active app-dev.lizardbyte.app.Sunshine.service` prints `active`, the web UI's **Applications** page lists Desktop and Steam Big Picture, `dotfiles drift` reports no `app-` finding for `sunshine`, and you can sign in to `https://localhost:47990` (accept the self-signed certificate warning) with the login from step 4.
6. Pair each Moonlight client by PIN. In Moonlight, add the host by its LAN address, or its tailnet address away from home; Sunshine is never reachable from the internet, and its ports must never be forwarded. Moonlight shows a PIN: in the web UI, open **PIN**, enter it and a name for the device.
   **Done when:** Moonlight lists the host's apps, and **Desktop** streams the host's screen.

If a stream is black while audio plays, KMS on NVIDIA needs `nvidia_drm.modeset=1`. `cat /sys/module/nvidia_drm/parameters/modeset` on the host prints `Y` on Bazzite's NVIDIA image; if it prints `N`, run `sudo rpm-ostree kargs --append-if-missing=nvidia_drm.modeset=1` on the host, then reboot. Sunshine's logs are in the web UI under **Troubleshooting**, and in `journalctl --user -u app-dev.lizardbyte.app.Sunshine` on the host.

## 15. Operator home (optional)

**Deprecated; core v2.0.0 removes it.** Move the setting to an extension that carries the setup first; an existing home and its `operator` command are left untouched ([docs/operator-home.md](docs/operator-home.md#deprecated)). These steps work until then.

A classic Operator home, for a machine that opts in (CUSTOMIZE.md, "Operator home"). Run these where the agents run: in the box with `installTarget = distrobox`.

1. Add `operatorHome` under `[data]` in `~/.config/chezmoi/chezmoi.toml`, naming a folder that doesn't exist yet, then `dotfiles apply`. To set one up without the key or a release, run `lib/operator-home.sh <home>` from a checkout of this repo.
   **Done when:** the output ends with `operator home: set up` and `installed` lines, and `dotfiles drift` shows no `operator-` row.
2. In a herdr pane, run `operator` and answer Claude Code's folder trust prompt.
   **Done when:** the session starts in the new home, addresses you with the operator persona, and lists no projects or secondmates.

## 16. Docker's engine on Bazzite (host, once)

Docker's own packages layered onto the host image, with its service on and you in its group. dotfiles prints the command and never runs it ([docs/workstation-apps.md](docs/workstation-apps.md#dockers-engine-on-the-bazzite-host)). Being in the `docker` group is root on the host. Layering means one reboot, and slower image updates afterwards.

1. Select it, in the box or on the host: `dotfiles apps enable docker-engine`. Its apply prints one `sudo sh -c '…'` command and `systemctl reboot`.
   **Done when:** `dotfiles apps preview docker-engine` prints both.
2. In a host terminal, at a moment you can reboot, run the printed command and wait for it to finish without an error, then `systemctl reboot`.
   **Done when:** after the reboot, on the host, `docker info --format '{{.ServerVersion}}'` prints a version without `sudo`, and `dotfiles drift` reports no `app-` finding for `docker-engine`.
3. *Optional, to use it from the box.* Turn on the `containers` tool set (`dotfiles toolsets on containers`) and point its docker CLI at the host's engine (section 9a step 9).
   **Done when:** in a new shell in the box, `docker ps` prints a header and no error.

**Roll back:** on the host, `sudo sh -c 'rpm-ostree uninstall docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin && rm -f /etc/yum.repos.d/docker-ce.repo /etc/systemd/system/multi-user.target.wants/docker.service && gpasswd -d "$SUDO_USER" docker'`, then `systemctl reboot` and `dotfiles apps disable docker-engine`. Images, volumes and containers stay in `/var/lib/docker` and `/var/lib/containerd` until you delete them.
