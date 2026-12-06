---
name: codify
description: Use when the user runs {{ .invoke }}codify, says they changed their terminal/editor config or installed a tool by hand, or a session-start line reports "changes not codified". Records local config changes into the dotfiles repo (~/Development/dotfiles) safely.
---

# Codify local changes into the dotfiles repo

Shared by Claude Code and Codex; the source is `home/.chezmoitemplates/skills/codify.md` in ~/Development/dotfiles.

Repo: `~/Development/dotfiles` (chezmoi source, `.chezmoiroot` = `home`). Run every command against that path; never `cd` the user's shell elsewhere for good.

1. Run `dotfiles drift` (or `~/Development/dotfiles/bin/drift` where `~/.local/bin` isn't on PATH). If it prints nothing, say "nothing to codify" and stop.

2. Show the findings grouped by kind in one short table (kind, target, what keeping it means). For `edited` findings, include the relevant lines of `chezmoi diff ~/<target>`; that diff runs repo → machine, so read it in reverse. Ask once which findings to **keep** (record in repo), **revert** (`chezmoi apply ~/<target>` overwrites the local change), or **skip** (leave as is).

3. Apply each kept finding:
   - `settings-invalid`: the machine's settings file (`~/.config/dotfiles/settings.toml`, docs/settings.md) fails validation, so chezmoi can't apply and drift reports nothing else. It holds machine values, never repo content: fix the key the message names in that file (or ask the user to), check it with `dotfiles settings check`, then run drift again.
   - `edited`: run the action drift printed: `chezmoi re-add ~/<target>`, or for a template source `chezmoi edit ~/<target>` and make the same change there.
   - `untracked-config`: `chezmoi add ~/<target>`.
   - `pkg-extra`: append `brew "<name>"` or `cask "<name>"` to `Brewfile` in its section. Run `brew info --cask <name>` to tell which. For a **skipped** package, append its name to `lib/drift-ignore.txt` so it stops being reported.
   - `pkg-missing`: keep means `brew bundle --file=~/Development/dotfiles/Brewfile`; revert means delete its Brewfile line.
   - `plugin-missing` / `plugin-behind` (installed isn't at the crew release tag pinned in `lib/agent-plugins.txt`): nothing to record; these are the plugins in `lib/agent-plugins.txt`. Keep means run the suggested action (`dotfiles apply`, or `lib/agent-plugins.sh update`); to stop managing a plugin, remove its line from `lib/agent-plugins.txt`, or disable it in that tool.
   - `skill-missing` / `skill-behind`: the Impeccable skill is missing or older than `lib/impeccable.txt`; keep means `dotfiles apply`. `skill-ahead`: it was updated by hand past the pin; keep means setting `lib/impeccable.txt` to the version shown.
   - `app-unselected` (a catalog app from `lib/workstation-apps.tsv` installed but not selected): keep means `dotfiles apps enable <id>`, which records it in the local chezmoi config, not the repo; revert means uninstall it yourself (`brew uninstall`, or `sudo apt remove` in the box; an installer-route app such as Herdr desktop on Linux lives in `~/.local`, so remove it the way its vendor's installer documents). `app-missing` (selected but not installed): keep means `dotfiles apps install <id>`; revert means `dotfiles apps disable <id>`. `app-retired` (selected but no longer in the catalog): `dotfiles apps disable <id>`. `app-version` (a selected pinned release, such as herdr-core's `hc`, installed at another version than `lib/workstation-apps.tsv` pins): keep means moving that row's pin to the version shown, with the version, URL and sha256 from the vendor's manifest for it; revert means bringing the copy to the pin with the vendor's own tool, never by deleting it. `app-vendor` (a selected app also has a copy Homebrew doesn't manage): `dotfiles apps vendor remove <id>`, which asks before removing anything. `app-unselected-vendor` (a catalog app installed by hand, outside Homebrew, but not selected): keep means `dotfiles apps enable <id>`, then `dotfiles apps vendor remove <id>` so Homebrew takes over; revert means removing the copy with `dotfiles apps vendor remove <id>` (a bun or yarn global: uninstall it with that tool).
   - `host-agent` (installTarget = distrobox: a host terminal's login bash finds `claude`, `codex` or `herdr` on its `PATH` and would run it on the host, not in the box): nothing to record; keep means, in the box, `dotfiles apps vendor remove <id>` (it asks first), then `dotfiles apps install <id>`, so the box's Homebrew owns it (docs/workstation-apps.md, "Where things run").
   - `doc-portal-guard` / `doc-portal` (installTarget = distrobox: the document portal's D-Bus guard is missing or changed, or the host's portal runs without its `/run/user/$UID/doc` mount): nothing to record; keep means the action drift printed (`dotfiles apply` restores the guard; a lost mount needs the portal restarted on the host, docs/workstation-apps.md, "Where things run").
   - `owned-key`: change the repo's source of that key, never the live file: `lib/claude-hooks.fragment.json` for Claude hooks, `lib/codex-owned-keys.txt` for Codex settings, `home/.chezmoiscripts/run_onchange_after_20-gitconfig.sh` for git keys. Then run `dotfiles apply`. The `~/.zshrc` source line is the exception: chezmoi won't rerun its script, so run `sh ~/Development/dotfiles/home/.chezmoiscripts/run_onchange_after_40-zshrc-source.sh`.
   - `app-service` / `app-config` (a selected `sunshine`, layered on the Bazzite host: its user service isn't enabled, or a key dotfiles owns in `~/.config/sunshine/sunshine.conf` is set otherwise): nothing to record; keep means `dotfiles apply`. `app-config` `Sunshine credentials unset` means its web UI login isn't set, so apply won't start it: the user runs `sunshine --creds <username> <password>` on the host, never you, then `dotfiles apply`. For `sunshine`, `app-missing` means it isn't layered: `dotfiles apps install sunshine` prints the rpm-ostree commands for the user to run on the host, never run them yourself; `app-version` means it is older than the catalog's minimum (keep means `sudo rpm-ostree upgrade` on the host and a reboot, by the user); `app-vendor` is a Flatpak or Homebrew Sunshine (`ujust setup-sunshine uninstall` on the host, RUNBOOK §14).
   - `app-host-run` / `app-host-launch` (installTarget = distrobox: Herdr desktop or its core runs on the host, or its launcher or `core` setting would start it there): nothing to record; keep means the action drift printed (RUNBOOK §12 step 6).

4. Refuse anything matching a glob in `lib/denylist.txt` (settings.json, .zshrc, .gitconfig, Codex's auth.json and config.toml, ...). Those files can hold secrets. Offer instead to own only the specific key through a `run_onchange_after_` patch script, following `run_onchange_after_20-gitconfig.sh` as the pattern.

5. If `CUSTOMIZE.md` does not yet show the kind of setting that changed, add a one-line example under that tool's section.

6. Verify, from the repo: run `bats tests/`. Then stage only the paths this run changed, never `git add -A`, because the repo may hold unrelated work: `git add -- <each path you changed>`. Check `git status --short` shows nothing else staged, then scan exactly what will be committed: `gitleaks git --pre-commit --staged --redact --no-banner --config .gitleaks.toml`. If any step fails, stop and report the failure.

7. Commit with `chore(codify): <what changed>` and show the commit. Push only if the user says so.

8. Run `dotfiles drift` once more and confirm it prints nothing, or only the findings the user chose to skip.
