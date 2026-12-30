# Customize

Every tool follows the same loop: **change it → try it → keep it**. To keep a change, either edit the repo copy with `chezmoi edit <live path>` and then `dotfiles apply`, or edit the live file and run `/codify` in Claude Code. `dotfiles apply` applies core and every listed [extension](docs/extensions.md); a plain `chezmoi apply` still applies core alone. `dotfiles help` lists every command.

## Ghostty

- **Where it lives:** `home/dot_config/ghostty/config.ghostty` → `~/.config/ghostty/config.ghostty`, which loads the per-OS `macos.ghostty` or `linux.ghostty` beside it
- **Common changes:**
  - Theme: `theme = Rose Pine`. Browse themes with `ghostty +list-themes` (interactive; press `d` for dark only). To follow the system light/dark instead: `theme = light:Catppuccin Latte,dark:Catppuccin Mocha`.
  - Font: `font-family = Monaspace Neon`, `font-size = 15`. Installed fonts: `ghostty +list-fonts`.
  - Ligatures on: delete the two `font-feature = -calt` / `-liga` lines.
  - Transparency: `background-opacity = 0.9`.
  - A keybind: `keybind = cmd+shift+enter=toggle_split_zoom` (on Linux, `ctrl+shift+enter`).
  - Option as Alt (in `macos.ghostty`): `macos-option-as-alt = left` (the default here) lets left Option+C open fzf's folder search; use `true` for both Options or delete the line to type special characters with either.
- **Try it:** `cmd+shift+,` reloads (`ctrl+shift+,` on Linux).
- **Keep it:** `/codify` or `chezmoi edit ~/.config/ghostty/config.ghostty`
- **Reference:** `ghostty +show-config --default --docs`, https://ghostty.org/docs/config

## Ptyxis (Linux, when it's your terminal)

- **Where it lives:** `home/dot_local/share/org.gnome.Ptyxis/palettes/catppuccin-mocha.palette` → `~/.local/share/org.gnome.Ptyxis/palettes/`, and `home/.chezmoiscripts/run_onchange_after_50-ptyxis.sh.tmpl`, which sets only the default profile's palette in GSettings. Every other Ptyxis preference, the font included, stays yours. From a distrobox it sets it on the host through `distrobox-host-exec`.
- **Common changes:**
  - Colours: edit the palette file, or point the script's `palette` line at another palette by file name without `.palette`.
- **Try it:** Ptyxis → Preferences shows the change at once.
- **Keep it:** edit the script or palette, then `dotfiles apply`. `drift` reports a palette changed in Preferences as `owned-key`.

## Shell (zsh)

- **Where it lives:** `home/dot_config/zsh/dotfiles.zsh` → `~/.config/zsh/dotfiles.zsh` (oh-my-zsh settings, history, completion, fzf-tab, fzf, zoxide, fnm, eza aliases, autosuggestions, syntax highlighting, Starship) and `home/dot_config/starship.toml` → `~/.config/starship.toml`. Your `~/.zshrc` itself is never committed; it keeps your private lines plus one line, inside a `# >>> dotfiles >>>` marker block, that sources `dotfiles.zsh` (added by `home/.chezmoiscripts/run_onchange_after_40-zshrc-source.sh`). A prompt theme your `~/.zshrc` loads with `promptinit`, such as the `adam1` that zsh's first-run helper (zsh-newuser-install) sets on a fresh Ubuntu, is turned off (`prompt off`) when Starship is installed, so Starship's prompt shows. oh-my-zsh itself is installed by `lib/oh-my-zsh.sh` at the commit pinned in `lib/oh-my-zsh.txt`, only when `~/.oh-my-zsh` is missing; it never writes `~/.zshrc`, and an existing `~/.oh-my-zsh` is left alone. To move the pin, change the commit there (a master commit at least two weeks old); an installed one moves with `omz update`.
- **What you get:** grey suggestions as you type (→ accepts), Ctrl+R history search, Ctrl+T file search, Alt+C folder jump (left Option+C in Ghostty on macOS), a fuzzy Tab menu with previews, `z <part of a path>` / `zi` to jump to folders you've visited, `ls`/`ll`/`la`/`lt` through eza with icons and git status, and Node versions from fnm that switch on `cd` into a folder with `.node-version` or `.nvmrc`.
- **Common changes:**
  - Prompt: edit `starship.toml`, e.g. `[directory] style = "bold blue"`, or add a module such as `$rust` to `format`. Colours are names from the `catppuccin_mocha` palette at the bottom.
  - Suggestion colour: `ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#7f849c'` in `dotfiles.zsh`.
  - fzf colours: `FZF_DEFAULT_OPTS` in `dotfiles.zsh`; the Tab menu uses the same colours.
  - An alias or option: add it to `dotfiles.zsh` if it's safe to publish; anything private (keys, tokens, machine paths) goes in `~/.zshrc` outside the marker block.
  - 1Password variables: this repo installs the `op` CLI only. Exporting secrets from a vault into the shell belongs in a private extension's `conf.d` drop-in (next item); see RUNBOOK section 11.
  - A file of your own: put it in `~/.config/zsh/conf.d/<name>.zsh`. `dotfiles.zsh` sources every `conf.d/*.zsh` in name order (last in an interactive shell), so it needs no edit here. [Extensions](docs/extensions.md) add their shell config the same way.
  - Syntax-highlighting colours: `catppuccin_mocha-zsh-syntax-highlighting.zsh` is vendored from Catppuccin (MIT, pinned commit in its header); edit it, or replace it with a newer copy and update the commit.
- **Try it:** `chezmoi apply`, then open a new tab (or `exec zsh`). `starship explain` shows what each prompt segment is.
- **Keep it:** `/codify` or `chezmoi edit ~/.config/zsh/dotfiles.zsh`. `/codify` also reports when the `~/.zshrc` source line is missing.
- **Reference:** https://starship.rs/config/, https://github.com/junegunn/fzf, https://github.com/Aloxaf/fzf-tab, https://github.com/ajeetdsouza/zoxide, https://github.com/Schniz/fnm

## herdr

- **Where it lives:** `home/dot_config/herdr/config.toml.tmpl` → `~/.config/herdr/config.toml` (Linux pins the pane shell to `/usr/bin/zsh` under `[terminal]`)
- **Common changes:**
  - Theme: `[theme] name = "tokyo-night"`. Built-ins: catppuccin, terminal, tokyo-night, dracula, nord, gruvbox, one-dark, solarized, kanagawa, rose-pine, vesper.
  - A single colour: `[theme.custom] accent = "#f5c2e7"`.
  - Custom sounds: `[ui.sound] done_path = "sounds/done.mp3"`, `request_path = "sounds/request.mp3"` (relative to the config folder; add the mp3s with `chezmoi add`).
  - Desktop notifications instead of in-app toasts: `[ui.toast] delivery = "terminal"`.
  - Sidebar rows per agent: `[ui.sidebar.agents.rows_by_agent] claude = [["state_icon", "workspace", "tab"], ["agent"]]`.
- **Try it:** `herdr server reload-config`, then `herdr config check`.
- **Keep it:** `chezmoi edit ~/.config/herdr/config.toml` (it is a template, so `chezmoi re-add` skips it)
- **Reference:** the commented defaults in herdr's built-in template (`herdr config check` shows anything it ignores), https://herdr.dev

## Claude Code

- **Where it lives:** `lib/claude-hooks.fragment.json` (the hooks we own), `home/dot_claude/hooks/executable_speak-alert.sh`, and the voice helpers in `home/dot_local/bin/`: `speak-kokoro` (local Kokoro TTS), `voice-cloud` (the cloud engine), `voice` (mute and status) and `dictate` (Linux push-to-talk). Your `settings.json` itself is never committed.
- **Common changes:**
  - Spoken phrase: when an agent finishes it says "All done. Ready for you."; when it needs you it speaks Claude's own reason (e.g. "Claude needs your permission to use Bash."). Edit the `case` block in `speak-alert.sh` to change either.
  - Engine: `SPEAK_ALERT_ENGINE` is `say` (the macOS default), `kokoro` (the Linux default: local Kokoro-82M, silent until its model is downloaded, see RUNBOOK section 5b; optional on macOS), `openai-compatible` (cloud, below) or `none`. Rendered alerts are cached in `~/.cache/speak-alert` (safe to delete), so a repeated line plays at once. They play through `afplay` on macOS and `paplay` on Linux.
  - Voice and speed: with `say`, the alert uses the first installed English Premium voice, falling back to your macOS system voice (Read & Speak → System voice, e.g. a Siri voice). List voices with `say -v '?'`. With Kokoro the voice is `af_heart`; others include `af_bella`, `bf_emma` and `am_michael`. With the cloud engine it's `alloy`. All engines use rate 120 words per minute (lower is slower). Kokoro and the cloud engine treat 150 as the voice's natural pace, so 120 is a calm 0.8×. Every alert starts after 800 ms of silence so the start isn't clipped; set `SPEAK_ALERT_LEAD_MS` to change that. Set `SPEAK_ALERT_VOICE` / `SPEAK_ALERT_RATE` (for example in your own lines of `~/.zshrc`), or change the defaults in `speak-alert.sh`.
  - Spoken summaries (opt-in, off by default): `touch ~/.config/speak-alert/summaries`. At the end of a turn you then hear the project name and the first one or two sentences of the reply (code, headings and links are dropped, and it is capped at about 220 characters) instead of the done line. With `SPEAK_ALERT_SUMMARIZER=claude`, Haiku writes that sentence through `claude -p` on your subscription, with hooks off, and falls back to the first-sentences version if it fails or takes longer than `SPEAK_ALERT_SUMMARY_TIMEOUT` (15 s). Codex replies go to Haiku only with `claude-all`. The summary is its own async `Stop` hook (`speak-alert.sh summary`). Mute, fleet workers and headless runs silence it like any alert.
  - Cloud engine (opt-in): any OpenAI-compatible speech server, hosted or one you run yourself (a Kokoro or Whisper server on your machine or network). Set `VOICE_CLOUD_URL` to its base URL including the version, e.g. `http://localhost:8880/v1`; there is no default server. Then use `SPEAK_ALERT_ENGINE=openai-compatible` for alerts and `DICTATE_ENGINE=openai-compatible` for dictation. Model names are `VOICE_CLOUD_TTS_MODEL` (`tts-1`) and `VOICE_CLOUD_STT_MODEL` (`whisper-1`). The API key is optional. Never commit it: the repo is public. The first place that has one wins: `VOICE_CLOUD_KEY`, the macOS Keychain (`security add-generic-password -s dotfiles-voice -a "$USER" -w`), the Linux desktop keyring through Secret Service, such as GNOME Keyring or KWallet (`secret-tool store --label='dotfiles voice' service dotfiles-voice`), then 1Password when `VOICE_CLOUD_OP_REF` names an item (e.g. `op://example-vault/voice/credential`). `voice-cloud key-source` says which one it found, never the key.
  - Mute and status: `voice mute`, `voice unmute`, `voice toggle` (for a key in any desktop, RUNBOOK section 4c) and `voice status` (engine and readiness, summaries, mute, cloud key source). Source: `home/dot_local/bin/executable_voice`.
  - Packages: the `voice` tool set (`dotfiles toolsets on voice`) brings what the voice helpers use: ffmpeg, VoiceInk on macOS, and pulseaudio's `paplay`/`parecord` and whisper.cpp on Linux. On Linux it also downloads the models at `chezmoi apply` when they are missing: whisper.cpp's `ggml-large-v3-turbo-q5_0.bin` to `~/.local/share/whisper` and Kokoro's `kokoro-v1.0.onnx` and `voices-v1.0.bin` to `~/.local/share/kokoro`, each from a pinned URL and checked against its sha256 (`lib/voice-models.txt`, applied by `lib/voice-models.sh`; nothing downloads with `CI` set). A file already there is never replaced. Without the set, macOS alerts still speak through `say`.
  - Dictation (Linux): `dictate`, on a key you bind in your desktop: GNOME, KDE, a tiling window manager or any other (RUNBOOK section 4c). `DICTATE_PROMPT` lists words whisper should expect, `DICTATE_MODEL` picks the ggml model (default `~/.local/share/whisper/ggml-large-v3-turbo-q5_0.bin`), and `DICTATE_LANG` sets the language (`en`). On macOS, VoiceInk is the push-to-talk; set it up in its own settings.
  - Which events speak: add or remove `Stop` / `Notification` entries in the fragment. A notification speaks only for permission, idle, elicitation and needs-input prompts (`notification_type`); others, such as `auth_success`, stay silent. Edit that `case` in `speak-alert.sh` to change it.
  - Theme colours: `home/dot_claude/themes/catppuccin-mocha.json`. Inline code and commands use the `permission` token, e.g. `"permission": "#a6e3a1"` for green. Edits reload live. Pick the theme with `/theme` (stored in `~/.claude.json`, not tracked).
  - Rich view of replies: run `/lastreply` in Claude Code (or `lastreply --open`) to open a herdr split that renders that session's replies with glow, one at a time. A new pane opens at the latest reply with every earlier one already read; `p` still steps back to them. New replies never move the view; they raise an unread count in the status bar. Keys in that pane: Space, `n` or → next (marks the reply read), `p` or ← previous, `u` oldest unread, `G` or End latest (marks all read), `q` quits. A long reply scrolls in place, and the status bar shows which of its lines are on screen: ↓, `j` or Enter and ↑ or `k` a line, PgDn/PgUp a page, Ctrl-d/Ctrl-u half a page, `g`, Home or `<` its top and `>` its bottom. Another reply opens at its top. Only finished replies count, and the pane keeps the newest 50 (`QUEUE_CAP` in the script); older ones drop off. Nothing is saved between panes. In a split you opened yourself, `lastreply --watch` follows the agent in the same herdr tab (`--session <id>` to pin one, `--codex` for Codex, `--raw` for plain markdown). Source: `home/dot_local/bin/executable_lastreply`.
  - Skills: `/lastreply` and `/codify` come from one shared source each in `home/.chezmoitemplates/skills/`, installed for Claude (`home/dot_claude/skills/`) and Codex (`home/dot_agents/skills/`). Edit the shared file, not the per-tool `SKILL.md.tmpl`.
- **Try it:** `chezmoi apply` merges the fragment into `~/.claude/settings.json`, with a backup the first time it changes.
- **Keep it:** commit the repo change. Never hand-edit our hooks in `settings.json`; `/codify` reports when that has happened.
- **Reference:** https://docs.claude.com/en/docs/claude-code/hooks

## Codex

- **Where it lives:** `lib/codex-owned-keys.txt` (the few settings we own, one `<table> <key> <value>` per line), applied by `home/.chezmoiscripts/run_onchange_after_30-codex-settings.sh.tmpl`. Your `~/.codex/config.toml` itself is never committed; it can hold connector tokens.
- **Common changes:**
  - Theme: `tui theme "catppuccin-mocha"` sets Codex's built-in syntax-highlighting theme; any built-in name works, e.g. `"dracula"`.
  - Another owned setting: add a line such as `tui animations false`.
  - Review pane: `$lastreply` in Codex (or `lastreply --open` in a Codex shell) opens the same glow pane, pinned to that Codex session through `$CODEX_THREAD_ID`, with the same keys. It shows Codex's final answer, not its progress notes, once Codex reports the task complete.
  - Skills: `$codify` and `$lastreply`, from the shared sources above.
- **Try it:** `chezmoi apply`. The first change backs up the file to `~/.codex/config.toml.bak-dotfiles`.
- **Keep it:** commit the repo change. `/codify` reports when an owned Codex setting has been changed by hand.
  - Spoken alerts and the drift notice: `lib/codex-hooks.fragment.json`, merged into `~/.codex/hooks.json` beside your own hooks. They say "All done. Ready for you." when a turn finishes and "Codex needs your permission to use <tool>." on an approval request; headless `codex exec` runs and fleet workers stay silent. Each `statusMessage` is the name `/hooks` shows.
- **Approve hooks:** Codex runs a new or changed hook only after you approve it in `/hooks`, so after editing the fragment, approve again.
- **Check alerts:** `tail ~/.local/state/speak-alert/events.log` shows what each alert decided (spoke, or silent and why).
- **Linux:** alerts use local Kokoro once its model is downloaded (RUNBOOK section 5b). Until then the log says `silent: no speech backend`. Summaries come from Codex's own `Stop` hook (`codex-summary`) when the summaries file exists.

## Agent plugins (crew)

- **Where it lives:** `lib/agent-plugins.txt` lists the plugins kept installed at user scope for Claude Code, Codex and pi: crew and its four packs (`infra-skills`, `planning-skills`, `identity-skills`, `language-skills`) from the `pixeloven` marketplace, which github.com/pixeloven/crew serves for itself and the packs. Its `@` line is the crew release tag (`@v0.67.0`), the only pin: one tag pins crew and every pack. `lib/agent-plugins.sh` does the work; `home/.chezmoiscripts/run_after_60-agent-plugins.sh.tmpl` runs its `ensure` on every `chezmoi apply`.
- **What it does:** for each tool that is installed, it points the `pixeloven` marketplace at crew's pinned tag, installs the plugins that are missing, and brings each installed, enabled plugin that isn't at the tag up to it. Claude Code: it sets `extraKnownMarketplaces.pixeloven.source` in `~/.claude/settings.json` to `{source: github, repo: pixeloven/crew, ref: <tag>}` first, then runs `claude plugin marketplace add pixeloven/crew#<tag>` and `claude plugin update` (never `marketplace remove`, which uninstalls every plugin). Codex: it sets `source` and `ref` in `[marketplaces.pixeloven]` of `~/.codex/config.toml`, then runs `codex plugin marketplace upgrade pixeloven`. pi: one package, `git:github.com/pixeloven/crew@<tag>`, unfiltered, since crew's manifest declares every pack's skills. A machine set up from the old `pixeloven/marketplace` catalogue moves the same way at its next `chezmoi apply`: plugin IDs and enabled states stay, and pi's five `git:github.com/pixeloven/<name>@<sha>` packages become crew's one (crew's stays unfiltered, so packs stay user-wide; if one of the old packages was turned off or filtered, the apply prints a one-line notice pointing at crew's [pi quickstart](https://github.com/pixeloven/crew/blob/main/docs/quickstart-pi.md), whose `skills` filter recipe you can re-apply on crew's package). If a step fails (offline), the old setup is left working and the next apply tries again. A tool installed later gets the plugins at the next `chezmoi apply`. On pi you get crew's skills and its readable roles; there is no in-session dispatch there (orchestrate from the operator instead).
- **A plugin you disable stays disabled:** a disabled plugin is never re-installed or updated, because `claude plugin install` and `codex plugin add` would turn it back on. `update` skips it too, and `/codify` doesn't report it.
- **Common changes:**
  - Add or drop a plugin: edit `lib/agent-plugins.txt`, then `dotfiles apply`. Dropping a name stops managing it; uninstall it yourself if you want it gone.
  - New versions: change the `@` line in `lib/agent-plugins.txt` to the new crew release tag, then `dotfiles apply`, which brings Claude Code, Codex and pi to it together. `~/Development/dotfiles/lib/agent-plugins.sh update` does the same for what is installed and refreshes even what looks current. Claude's own auto-update for the marketplace stays off.
  - Opt a machine out: `agentPlugins = false` under `[data]` in your untracked `~/.config/chezmoi/chezmoi.toml`. Nothing is installed or reported then; already installed plugins stay.
- **Try it:** `chezmoi apply`, then `~/Development/dotfiles/lib/agent-plugins.sh check`; it prints nothing when every tool is at the pinned tag.
- **Keep it:** commit the repo change. `/codify` reports `plugin-missing` (run `dotfiles apply`) and `plugin-behind` (not at the pinned tag: Claude Code's or Codex's marketplace is on another source or ref, a Claude Code plugin isn't at its marketplace clone's commit, or pi's crew package is at another ref or an old per-pack package is left; run `lib/agent-plugins.sh update`). The check stays offline; since the pin lives in this repo, a new tag shows up as soon as the repo change is pulled.

## Impeccable design skill

- **Where it lives:** `lib/impeccable.txt` holds the version of [Impeccable](https://impeccable.style) kept installed for Claude Code (`~/.claude/skills/impeccable/`), Codex (`~/.agents/skills/impeccable/`) and pi (`~/.pi/agent/skills/impeccable/`). `lib/impeccable.sh` does the work; `home/.chezmoiscripts/run_after_62-impeccable.sh.tmpl` runs its `ensure` on every `chezmoi apply`.
- **What it does:** for each tool that is installed, where the skill is missing or older than the pin, it runs Impeccable's own installer (`npx impeccable@<version> install --user`) on that release's bundle (`skill-v<version>` on GitHub), from `~` so no project is touched. It passes `--no-hooks`, so every tool gets the skill only and nothing is written to `~/.claude/settings.json`. A copy it did not install (one you installed by hand) is first backed up to `~/.local/state/dotfiles/impeccable/backup/`. A copy newer than the pin is left alone. pi reads `~/.agents/skills/` too, so with Codex installed it warns about the name collision and keeps its own copy.
- **Common changes:**
  - New version: `~/Development/dotfiles/lib/impeccable.sh latest` shows the pin and the latest release. Set `lib/impeccable.txt` to it, then `dotfiles apply`.
  - Opt a machine out: `agentPlugins = false`, as for agent plugins. Nothing is installed or reported then; an installed skill stays.
- **Try it:** `chezmoi apply`, then `~/Development/dotfiles/lib/impeccable.sh check`; it prints nothing when every tool is at the pin.
- **Keep it:** commit the repo change. `/codify` reports `skill-missing` and `skill-behind` (run `dotfiles apply`) and `skill-ahead` (updated by hand past the pin; set `lib/impeccable.txt` to that version).

## bat, delta, glow

- **Where they live:** `home/dot_config/bat/config`, `home/.chezmoitemplates/glow.yml` (installed to `~/Library/Preferences/glow/glow.yml` on macOS and `~/.config/glow/glow.yml` on Linux), the glow style `home/dot_config/glow/catppuccin-mocha.json`, and the git keys in `home/.chezmoiscripts/run_onchange_after_20-gitconfig.sh`
- **Common changes:**
  - bat theme: `--theme="Catppuccin Macchiato"` (list: `bat --list-themes`).
  - Side-by-side diffs: in the gitconfig script, `git config --global delta.side-by-side true`.
  - delta theme: `git config --global delta.syntax-theme "Dracula"` (list: `delta --list-syntax-themes`).
  - Git LFS: `run_after_21-git-lfs.sh` runs `git lfs install --skip-repo` on every apply where `git-lfs` (Brewfile) is installed, which sets the `filter.lfs.*` keys.
  - glow width: `width: 120`.
  - glow pager: off in the config, so piped output (such as the Bazzite login MOTD) never waits on `less`; use `glow -p README.md` to page a file.
  - glow colours: edit `catppuccin-mocha.json`, e.g. inline code `"code": {"color": "#a6e3a1"}` for green. `lastreply` uses the same style.
- **Try it:** run `dotfiles apply`, then `bat README.md`, `git diff` or `glow README.md`.
- **Keep it:** `/codify`. A git key changed by hand shows up as owned-key drift; put the new value in the script.

## Operator home (optional, off by default)

> **Deprecated; core v2.0.0 removes it.** Move the setting to an extension that carries the setup first; an existing home and its `operator` command are left untouched. See [docs/operator-home.md](docs/operator-home.md#deprecated). It works as before until then.

- **Where it lives:** the chezmoi data key `operatorHome`, set by hand in your untracked `~/.config/chezmoi/chezmoi.toml` (chezmoi never asks for it, and a re-init keeps it). `home/.chezmoiscripts/run_after_61-operator-home.sh.tmpl` runs `lib/operator-home.sh <home>` at every apply, in the box only with `installTarget = distrobox`. The fork and the commit a new home starts at are in `lib/operator-home.txt`. Without the key, nothing renders.
- **Turn it on:**
  ```toml
  [data]
  operatorHome = "~/Development/my-operator"   # a folder that doesn't exist yet
  ```
- **What it does:** when the folder is missing, it clones the fork at the pinned commit, sets the persona `operator`, runs the home's `bin/po-crew.sh fence` (crew stays out of that home's own sessions) and sets Herdr as the backend. A step that fails leaves no home, and the next apply tries again. It then installs `~/.local/bin/operator`, which starts Claude Code in that home and no other, with its own treehouse root (`~/.treehouse-operator`): without it, two homes' clones of one repository share one pool of work folders. That separation holds with the Herdr backend, where the home leases work folders from its own session.
- **What it never does:** write into or pull an existing home (its `data/` and `state/` are the sessions' own), or take a folder that holds `data/secondmates.md` or `.fm-secondmate-home`. It won't replace an `operator` command it didn't write.
- **Without a release:** `lib/operator-home.sh <home>` from any checkout of this repo does the same.
- **Try it:** `dotfiles apply`, then `operator`.
- **Keep it:** the key lives only in your local chezmoi config. `/codify` reports `operator-missing`, `operator-persona`, `operator-launcher` (missing or changed command) and `operator-refused`, each with the fix. To stop managing it, remove the key; the home, the command and `~/.treehouse-operator` stay until you delete them.
- **Moving the pin:** a new commit in `lib/operator-home.txt` applies to new homes only. An existing home updates itself from inside its own sessions.

## Optional tool sets (off by default)

- **Where it lives:** `lib/toolsets.txt` groups the optional tools into sets by the job they do, with a short description for every set and every tool: `cluster-ops` (kubectl, helm, argocd, and talosctl and omnictl from Sidero Labs' tap), `infra-as-code` (terraform from HashiCorp's tap, ansible), `cloud` (the AWS CLI), `containers` (the docker CLI only), `voice` (ffmpeg everywhere; VoiceInk on macOS; pulseaudio and whisper.cpp on Linux, for spoken alerts and `dictate`, whose models `lib/voice-models.sh` downloads at `chezmoi apply`), `browser-automation` (one tool, `agent-browser`, with no Homebrew packages: `lib/agent-browser.sh` installs the agent browser bundle at `chezmoi apply`, [docs/browser.md](docs/browser.md)) and `agent-tooling` (no Homebrew packages: `lib/agent-dev.sh` installs no-mistakes, treehouse and the axi CLIs at the pins in `lib/agent-dev.txt`, [docs/agent-dev.md](docs/agent-dev.md)). A tool's Homebrew packages can be `cask:<name>`, and an `@darwin` or `@linux` suffix keeps one to one OS. The sets that are on are the chezmoi data key `toolsets`, and the single tools left out of them are `toolsetsExclude`, both lists in your untracked `~/.config/chezmoi/chezmoi.toml`. `chezmoi init` asks for the sets once as checkboxes, none ticked, each showing what the set is for and its tools (one tool, or a group). If you chose a group, it then asks whether to untick single tools in it. The Brewfile, the install scripts (through `home/.chezmoitemplates/toolsets-tools`) and drift read the table, and `home/dot_local/libexec/dotfiles/executable_toolsets` is the command (`dotfiles toolsets`).
- **Common changes:**
  - See what's on and installed: `dotfiles toolsets` (or `dotfiles toolsets status`) shows each set and each of its tools, on or off; `dotfiles toolsets list` describes every set and tool, with its formulae.
  - Turn sets on: `dotfiles toolsets on cluster-ops cloud`. It changes only the `toolsets` line (and `toolsetsExclude`, when a tool is left out), then runs `chezmoi apply --include scripts`, which installs them (on a distrobox host it skips, as `chezmoi apply` does). Turning a set on turns on all of its tools.
  - Pick single tools: `dotfiles toolsets off argocd` keeps `cluster-ops` on without argocd; `dotfiles toolsets on helm` with `cluster-ops` off turns the set on with helm alone. Turning off a group's last tool turns the set off.
  - Turn sets or tools off: `dotfiles toolsets off cluster-ops`. Their tools stay installed. `dotfiles toolsets off cluster-ops --uninstall` also runs `brew uninstall` on them (`--cask` for a cask) and untaps a tap when nothing from it is left; `brew autoremove` then clears dependencies nothing needs.
  - Update an `agent-tooling` pin: edit `lib/agent-dev.txt` (a release's version and its four sums from its `checksums.txt` together), then `dotfiles apply` ([docs/agent-dev.md](docs/agent-dev.md#updating-a-pin)).
  - Add or change a set: edit `lib/toolsets.txt` (a `set` line with its description, then a `tool` line for each tool: its name, Homebrew packages and description; `owner/tap/name` brings its tap), then `dotfiles toolsets on <set>`. A new set starts off everywhere.
  - Old set names: before the sets were grouped by job they were `kubernetes`, `talos`, `terraform`, `ansible`, `aws`, `browser` and `agent-dev`. The table's `alias` lines map each one to the tools it had, so a config that still names one installs the same tools; the next `dotfiles toolsets on|off` rewrites the config with the new names. Keep an alias when you move tools between sets.
  - A machine from before tool sets has `opsTools` instead: `true` counts as every set and `false` as none, until `chezmoi init` replaces it with `toolsets` without asking.
  - A machine from before the minimal base had `voice` and `aws` in its base Brewfile. Their packages stay installed (`brew bundle` never uninstalls, and drift never flags a tool set's packages as `pkg-extra`), but the sets are off until you turn them on. Run `dotfiles toolsets on voice cloud` to keep them managed and reinstalled on a rebuild.
- **Try it:** `dotfiles toolsets`.
- **Keep it:** the answer lives only in your local chezmoi config. `/codify` never reports a tool from any set as `pkg-extra`, and reports `pkg-missing` only for sets that are on.

## Workstation apps (herdr-cli, claude-code and codex by default)

- **Where it lives:** `lib/workstation-apps.tsv` is the catalog: one row per app and platform with its route: Homebrew `formula`/`cask`; `apt`, a vendor's Ubuntu package, in the box on Bazzite and exported to the host menu; `installer`, a vendor's official Linux installer; `tarball`, a vendor's official Linux tarball pinned by sha256, unpacked into `~/.local/opt` and exported the same way; `release`, the one program in a vendor's official release archive, pinned by version and sha256, into `~/.local/bin` (herdr-core's `hc`); `layered`, RPMs layered onto the Bazzite host from a vendor's COPR or repo file, whose rpm-ostree commands dotfiles prints and never runs (Sunshine, Docker's engine); or `manual`, how to spot a copy Homebrew doesn't manage, and a `community` label for packages their vendor doesn't publish. The selected apps are the chezmoi data key `workstationApps` in your untracked `~/.config/chezmoi/chezmoi.toml`. `chezmoi init` asks for it once, in the one menu by job it shares with the tool sets: `lib/toolsets.txt` groups the apps into `agents`, `creative`, `desktop-chat`, `editor`, `notes`, `container-engine` and `streaming` (an `app` row per app, with a short description and `on` for a default), with `herdr-cli`, `claude-code` and `codex` ticked; `herdr-core`, `herdr-desktop`, `claude-desktop`, `chatgpt-desktop`, `infinitary`, `openclaw`, `blender`, `comfyui`, `vscode`, `obsidian`, `sunshine` and `docker-engine` are off until you tick them. An answer already saved, an empty one included, is kept on re-init. A new app needs its catalog rows here and an `app` row in one of those sets (a test checks every app has one). `lib/workstation-apps.sh` does the work, `home/.chezmoiscripts/run_before_01-workstation-apps.sh.tmpl` runs it on every apply, and `home/dot_local/libexec/dotfiles/executable_apps` is the command (`dotfiles apps`).
- **Common changes:**
  - See the apps and how each installs here: `dotfiles apps`; `dotfiles apps preview` shows the selection's state.
  - Select apps: `dotfiles apps enable herdr-cli codex` (or `on`). It changes only the `workstationApps` line, then runs `chezmoi apply --include scripts`, which installs them.
  - Deselect: `dotfiles apps disable codex` (or `off`). The app stays installed.
  - Hand a vendor or npm copy to Homebrew: `dotfiles apps vendor`, then `dotfiles apps vendor remove <app>` (it asks first).
  - Add an app or a platform route: add a row to `lib/workstation-apps.tsv`; the `chezmoi init` choices come from it. A package its vendor doesn't publish gets `community` in the label column, and only after it is approved. A new apt app also needs its vendor's install recipe in `apt_recipe` (`lib/workstation-apps.sh`), and its desktop ID and link scheme (or none) in the vendor column. An apt app that must never install natively on an Ubuntu host (VS Code) is listed in `box_only`. A tarball row carries the pinned sha256 and the URL in the vendor column, and a release row the pinned version, sha256 and URL (`release:<version>:<sha256>:<url>`). On Bazzite a box app's background part never becomes a systemd user service: it runs inside the box from an XDG autostart entry, as OpenClaw's gateway does (`openclaw_gateway_autostart`). A layered row carries its COPR and minimum version (`copr:<owner>/<project>:<version>`); its user service, config file and the keys dotfiles owns there go in `layered_service`, `layered_conf` and `layered_settings`, and another install that competes with it in `layered_others`. A layered row can instead name its vendor's repo file (`repo:<url>`) and several packages, separated by spaces; one with a system service names that service in `layered_service` and the group that may use it in `layered_group`, and both become part of the one command dotfiles prints (Docker's engine). Bumping herdr-core means changing the version, URL and sum on its Linux x86_64 row together, from Herdr's `https://releases.herdr.dev/core/<version>/manifest.json`. Bumping Blender or Comfy means changing the pinned URL and the vendor's published sum together. Comfy's are in its `latest-linux.yml`, next to the deb, with the sum in base64.
- **Try it:** `dotfiles apps`.
- **Keep it:** the selection lives only in your local chezmoi config. `/codify` reports `app-missing`, `app-unselected`, `app-retired`, `app-outdated`, `app-version`, `app-vendor`, `app-unselected-vendor`, for `sunshine` and `docker-engine` `app-service` and `app-config`, on a box machine for `openclaw` `app-service` and `app-autostart` and for `infinitary` `app-autostart`, never `pkg-extra`, for catalog apps, and on a box machine `host-agent` for `claude`, `codex` or `herdr` on the host's `PATH`.

## Machine settings: network shares, FS-Cache, Comfy model folders, agent secrets (off by default)

- **Where it lives:** your untracked `~/.config/dotfiles/settings.toml`, schema v1 ([docs/settings.md](docs/settings.md)); no file means every feature the file turns on is off (an OpenClaw policy folder, where one exists, is its own switch). `home/.chezmoitemplates/dotfiles-settings` validates it and fills in the defaults, and `home/.chezmoiignore` runs that check before apply writes anything. `home/dot_config/network-shares/shares.conf.tmpl` turns `nfsShares` and `fscache` into the share list, `home/dot_local/bin/executable_network-shares` is the command ([docs/network-shares.md](docs/network-shares.md)), and `home/.chezmoiscripts/run_after_46-network-shares.sh.tmpl` runs its status on every apply. `home/.chezmoiscripts/run_after_47-comfyui.sh.tmpl` runs `lib/comfyui-settings.sh` with `comfyui.root` (when `comfyui` is a selected workstation app) and `comfyui.modelsDirs`, and, when `comfyui` is selected, `lib/comfyui-launcher.sh` for Comfy Desktop's dock icon on an Ubuntu host.
- **Common changes:**
  - Check the file: `dotfiles settings check`; `dotfiles settings show` prints what apply reads.
  - See the shares: `network-shares`; `network-shares check` mounts them and tests a write.
  - Add or change a share, or the cache: edit the settings file, `chezmoi apply`, then `network-shares install`.
  - Turn the shares off: `network-shares remove`, then delete `nfsShares` and `chezmoi apply`.
  - Network shares are deprecated in v1.5.0 and leave core in v2.0.0 ([docs/network-shares.md](docs/network-shares.md#deprecated)): don't build on `nfsShares`, `fscache` or `network-shares` here; an extension carries them.
  - Agent secrets: add an `[agentSecrets]` table (`writeVault`, and `tokenFile` if not the default), place the service account token file by hand (mode 600), then `chezmoi apply`. A private extension's `core-settings` is the usual writer, per machine. `lib/agent-secrets.sh` installs the pinned op (`lib/agent-secrets.txt`), `home/.chezmoiscripts/run_after_11-agent-secrets-guard.sh.tmpl` merges the guard hook and deny rules, and `home/dot_claude/hooks/executable_op-guard.sh` is the guard ([docs/agent-secrets.md](docs/agent-secrets.md)).
  - Add a setting: add the key to the partial (with its check and default), `docs/settings.md` (with the release that adds it), a fixture under `tests/fixtures/settings/` and a test. A new optional key keeps `schemaVersion = 1`.
- **Try it:** `network-shares units` prints the units without installing anything.

## Extensions: other repos layered over this one (none by default)

- **Where it lives:** your untracked `~/.config/dotfiles/extensions.toml` lists the extension repos this machine uses, public or private, each pinned to a tag and its commit, in precedence order: later wins ([docs/extensions.md](docs/extensions.md)). With no file, nothing changes. `home/dot_local/bin/executable_dotfiles` is the command. It fetches each one into `~/.local/share/dotfiles/extensions/<name>` and applies it as its own chezmoi instance after core, with its config in `~/.config/dotfiles/extensions/<name>/`. Extensions add core settings, app rows (`<extension>/<id>`), a Brewfile and `conf.d` drop-ins through the points that page lists. They never manage a core target.
- **Common changes:**
  - Add one: `dotfiles ext add <url>@<tag>`. It shows what the extension runs, then lists it last. Then `dotfiles apply`.
  - Move one to a new release: `dotfiles ext update <name> <tag>`, then `dotfiles apply`.
  - Move a pin: `dotfiles pin <name> <tag>`, then `dotfiles apply`. Remove one: `dotfiles ext remove <name>` (it deletes nothing, and prints what to clean up).
  - Override a setting an extension sets: put it in `~/.config/dotfiles/settings.local.toml`, which wins over every extension.
  - Work on an extension: set `path = "~/<working copy>"` in its entry, then `dotfiles apply --unpinned`.
- **Try it:** `dotfiles check` runs every check (pins, settings, overlaps) and lists every shadowed setting, writing nothing. `dotfiles status` shows what is listed and where each is.
- **Keep it:** the list is per machine and never committed here. An extension's own changes go to its repo, as a new tag.

## Packages

- **Where they live:** `Brewfile`, the minimal base every machine gets; anything optional goes in a set in `lib/toolsets.txt` instead (Optional tool sets, above)
- **Add:** `brew install <name>` (or `--cask`), then `/codify` and keep it. Or add the line to the Brewfile and run `dotfiles apply`.
- **Don't track:** choose "skip" in `/codify`, which adds the name to `lib/drift-ignore.txt`.
- **Remove:** delete the line, then `brew uninstall <name>`.

## Undo a change

1. `chezmoi diff`: see how the machine differs from the repo.
2. `git -C ~/Development/dotfiles revert <commit>`: undo a recorded change.
3. `chezmoi apply`: put the machine back in line with the repo.
