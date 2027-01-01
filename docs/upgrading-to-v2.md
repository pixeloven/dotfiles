# Upgrading to v2.0.0

v2.0.0 removes three features from core. Each now belongs to an [extension](extensions.md); core carries none of them.

| Removed | What core had |
|---|---|
| OpenClaw | The `openclaw` app row and its box steps, `dotfiles openclaw`, the `openclaw.policyDir` setting and the `openclaw-*` drift rows |
| Operator home | The `operatorHome` key, its apply step and the `operator-*` drift rows |
| Network shares | The `network-shares` command and its apply step, and the `nfsShares` and `fscache` settings |

It also removes the old command names `toolsets`, `workstation-apps`, `dotfiles-settings` and `dotfiles-ext`. Use `dotfiles toolsets`, `dotfiles apps`, `dotfiles settings` and `dotfiles ext`.

If you never used any of these, upgrade as usual.

## Before you upgrade

Do this on each machine, while it still runs v1. Paths under `~/.config` below are under `$XDG_CONFIG_HOME` instead when that is set to an absolute path; the save and roll back blocks work this out themselves.

1. **Get the replacement first.** If you use an extension, move to its release that carries what you use and still allows core v1, and run `dotfiles apply`.
2. **Save your way back**, before you change anything else. This makes a new folder that only you can read. It must end with `saved in <folder>`; if it does not, fix what it names and run it again:

   ```sh
   (
     set -eu
     conf="${XDG_CONFIG_HOME:-}"; case "$conf" in /*) ;; *) conf="$HOME/.config" ;; esac
     save="$(mktemp -d "$HOME/dotfiles-v1.XXXXXX")"
     dotfiles status > "$save/status.txt"
     git -C ~/Development/dotfiles rev-parse HEAD > "$save/core.txt"
     for f in chezmoi/chezmoi.toml dotfiles/extensions.toml dotfiles/settings.toml dotfiles/settings.local.toml; do
       if [ -e "$conf/$f" ] || [ -L "$conf/$f" ]; then cp "$conf/$f" "$save/"; fi
     done
     touch "$save/complete"
     echo "saved in $save"
   )
   ```

3. **Settings.** Delete `nfsShares`, `fscache` and `openclaw` from `~/.config/dotfiles/settings.local.toml`, or from `settings.toml` if you write it yourself. Apply stops, changing nothing, while one is left. Put their values where your extension reads them.
4. **Apps.** If `openclaw` is selected, run `dotfiles apps disable openclaw` and enable your extension's `<extension>/openclaw`. A selection you leave behind is reported as retired and skipped.
5. **Operator home.** Delete the `operatorHome` line under `[data]` in `~/.config/chezmoi/chezmoi.toml` once your extension names the home.

## Upgrade

First, on every machine, move each listed extension whose `requires.core` stops below v2 to a release that allows it (`dotfiles ext update <name> <tag>`). One that still requires v1 stops apply. Then follow the case that matches the machine; `dotfiles status` shows whether core is pinned and by what.

**Core not pinned** (no `[core]` table and no `pinsCore = true`, or no `~/.config/dotfiles/extensions.toml` at all). `dotfiles pin core` needs a list, so move the checkout yourself. `git status` must show a clean checkout:

```sh
git -C ~/Development/dotfiles status
git -C ~/Development/dotfiles fetch origin --tags &&
git -C ~/Development/dotfiles checkout v2.0.0 &&
dotfiles apply
```

**Core pinned in `extensions.toml`** (it has a `[core]` table, which wins over an extension's pin):

```sh
dotfiles pin core v2.0.0 &&
dotfiles apply
```

**Core pinned by an extension** (`pinsCore = true` and no `[core]` table). Move that extension to its release that pins v2.0.0, then apply:

```sh
dotfiles ext update <name> <tag> &&
dotfiles apply
```

## Check

- `dotfiles check` passes.
- If you use Codex, open `/hooks` and approve the changed drift notice. Codex does not run a changed hook until you do.
- `dotfiles drift` shows no `app-retired` row, and anything your extension reports, it reports once.

## What upgrading leaves behind

Core stops managing these and deletes nothing. Remove what no extension manages and you no longer want:

- `~/.local/bin/toolsets`, `workstation-apps`, `dotfiles-settings`, `dotfiles-ext`.
- `~/.local/bin/network-shares` and `~/.config/network-shares/`, and the mount units it installed. Run `network-shares remove` before deleting the command if you want the units gone.
- `~/.local/bin/operator` and the home it opens.
- OpenClaw: the installed app, its `~/.openclaw` folder, the policy folder and backups. On Bazzite, `~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` still starts the gateway at login unless your extension replaced it.

## Roll back

Set `save` to the folder that step 2 named, then run the whole block. It changes nothing without a complete backup, and stops at the first step that fails, before it applies. A file you did not have then is moved into the backup folder, not deleted. It puts the saved files back, checks out the saved core commit and, with extensions, moves them to their restored pins:

```sh
(
  set -eu
  save=~/dotfiles-v1.XXXXXX
  [ -f "$save/complete" ] || { echo "no complete backup in $save"; exit 1; }
  conf="${XDG_CONFIG_HOME:-}"; case "$conf" in /*) ;; *) conf="$HOME/.config" ;; esac
  for f in chezmoi/chezmoi.toml dotfiles/extensions.toml dotfiles/settings.toml dotfiles/settings.local.toml; do
    name="${f##*/}"
    if [ -f "$save/$name" ]; then cp "$save/$name" "$conf/$f"
    elif [ -e "$conf/$f" ]; then mv "$conf/$f" "$(mktemp "$save/$name.v2.XXXXXX")"; fi
  done
  git -C ~/Development/dotfiles checkout "$(cat "$save/core.txt")"
  if [ -f "$conf/dotfiles/extensions.toml" ]; then dotfiles pin; fi
  dotfiles apply
)
```

`dotfiles status` should match `status.txt`, and `dotfiles check` should pass. A core that was on a branch is now at that commit without the branch; `git -C ~/Development/dotfiles switch <branch>` returns to it. In Codex, approve the drift notice in `/hooks` again.
