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

1. **Get the replacement first.** While still on v1, move to a release of your extension that carries what you use, and run `dotfiles apply`. Keep the output of `dotfiles status`: its tags are your way back.
2. **Settings.** Delete `nfsShares`, `fscache` and `openclaw` from `~/.config/dotfiles/settings.local.toml`, or from `settings.toml` if you write it yourself. Apply stops, changing nothing, while one is left. Put their values where your extension reads them.
3. **Apps.** If `openclaw` is selected, run `dotfiles apps disable openclaw` and enable your extension's `<extension>/openclaw`. A selection you leave behind is reported as retired and skipped.
4. **Operator home.** Delete the `operatorHome` line under `[data]` in `~/.config/chezmoi/chezmoi.toml` once your extension names the home.

## Upgrade

If an extension pins core, move it to its release that pins v2.0.0 (`dotfiles ext update <name> <tag>`), then apply. Otherwise check that each extension's `requires.core` allows v2, run `dotfiles pin core v2.0.0`, then apply.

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

```sh
dotfiles pin core <the tag you had>
dotfiles apply
```

Restore the settings, app selection and `operatorHome` lines you changed. With an extension that pins core, move the extension back to its old tag instead.
