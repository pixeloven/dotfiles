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

Do this on each machine, while it still runs v1.

1. **Get the replacement first.** If you use an extension, move to its release that carries what you use and still allows core v1, and run `dotfiles apply`.
2. **Save your way back**, before you change anything else:

   ```sh
   mkdir -p ~/dotfiles-v1
   dotfiles status > ~/dotfiles-v1/status.txt
   git -C ~/Development/dotfiles describe --tags > ~/dotfiles-v1/core.txt
   cd ~/.config && cp chezmoi/chezmoi.toml dotfiles/extensions.toml dotfiles/settings.toml dotfiles/settings.local.toml ~/dotfiles-v1/
   ```

   `cp` names each file you don't have and copies the rest.
3. **Settings.** Delete `nfsShares`, `fscache` and `openclaw` from `~/.config/dotfiles/settings.local.toml`, or from `settings.toml` if you write it yourself. Apply stops, changing nothing, while one is left. Put their values where your extension reads them.
4. **Apps.** If `openclaw` is selected, run `dotfiles apps disable openclaw` and enable your extension's `<extension>/openclaw`. A selection you leave behind is reported as retired and skipped.
5. **Operator home.** Delete the `operatorHome` line under `[data]` in `~/.config/chezmoi/chezmoi.toml` once your extension names the home.

## Upgrade

Follow the one that matches the machine. `dotfiles status` shows whether core is pinned and by what.

**Core not pinned** (no `[core]` table and no `pinsCore = true`, or no `~/.config/dotfiles/extensions.toml` at all). `dotfiles pin core` needs a list, so move the checkout yourself. First move each extension whose `requires.core` stops below v2 (`dotfiles ext update <name> <tag>`). `git status` must show a clean checkout:

```sh
git -C ~/Development/dotfiles status
git -C ~/Development/dotfiles fetch origin --tags
git -C ~/Development/dotfiles checkout v2.0.0
dotfiles apply
```

**Core pinned in `extensions.toml`** (it has a `[core]` table). First move each extension whose `requires.core` stops below v2 (`dotfiles ext update <name> <tag>`), then:

```sh
dotfiles pin core v2.0.0
dotfiles apply
```

**Core pinned by an extension** (`pinsCore = true`). Move it to its release that pins v2.0.0, then apply. Delete a `[core]` table from `extensions.toml` if it has one, because it would win over the extension's pin.

```sh
dotfiles ext update <name> <tag>
dotfiles apply
```

## Check

- `dotfiles check` passes.
- `dotfiles drift` shows no `app-retired` row, and anything your extension reports, it reports once.

## What upgrading leaves behind

Core stops managing these and deletes nothing. Remove what no extension manages and you no longer want:

- `~/.local/bin/toolsets`, `workstation-apps`, `dotfiles-settings`, `dotfiles-ext`.
- `~/.local/bin/network-shares` and `~/.config/network-shares/`, and the mount units it installed. Run `network-shares remove` before deleting the command if you want the units gone.
- `~/.local/bin/operator` and the home it opens.
- OpenClaw: the installed app, its `~/.openclaw` folder, the policy folder and backups. On Bazzite, `~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` still starts the gateway at login unless your extension replaced it.

## Roll back

Put the saved pins and settings back first, then apply. Copy back only the files you saved:

```sh
cd ~/dotfiles-v1
cp chezmoi.toml ~/.config/chezmoi/
cp extensions.toml settings.toml settings.local.toml ~/.config/dotfiles/
```

Then put core back at the tag in `core.txt`. With extensions, `dotfiles pin` then moves them, and a pinned core, back to the restored pins:

```sh
git -C ~/Development/dotfiles checkout <tag>
dotfiles pin      # only with extensions
dotfiles apply
```

`dotfiles status` should match `status.txt`, and `dotfiles check` should pass.
