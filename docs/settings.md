# Machine settings (schema v1)

The settings file is the one way to turn on this repo's per-machine features: extra Comfy Desktop model folders, letting agents attach to this machine's own Chrome, agents' 1Password access by reference ([agent secrets](agent-secrets.md)), and moving Comfy Desktop's own folders. It is optional. **With no file, every feature the file turns on is off**, and the repo works as it always has. The one default is Comfy Desktop's folders: with `comfyui` among the [workstation apps](workstation-apps.md#comfy-desktop-folders), they go under `~/ComfyUI` before Comfy's first run, file or no file.

- **Where:** `${XDG_CONFIG_HOME:-~/.config}/dotfiles/settings.toml`, from the environment chezmoi runs in (an unset or relative `XDG_CONFIG_HOME` means `~/.config`). If your shells set `XDG_CONFIG_HOME` differently in different places, such as a host and a container, keep it at `~/.config` or the same in both. `dotfiles settings path` prints it, and `dotfiles settings check` names it.
- **Who writes it:** you, by hand, or any tool you use to manage your machines. `chezmoi apply` only reads it. The one writer in this repo is `dotfiles apply`, and only once an [extension](extensions.md) contributes core settings: it then writes this file from the extensions' values and your `settings.local.toml` ([below](#with-extensions)).
- **When it is read:** at every `chezmoi apply`, so a change takes effect at the next apply, with no `chezmoi init`. Deleting the file turns the features off at the next apply (see each feature's page for what to undo on the system first).
- **Validation:** chezmoi validates the whole file before it writes anything. A bad file fails the apply with one message naming the file and the key, and nothing changes. Unknown keys are an error, so a typo or a key from a newer release is caught instead of ignored.
- **Check it:** `dotfiles settings check` (or `dotfiles settings check FILE` before you put a file in place) prints one line: what the file turns on, or the problem. `dotfiles settings show` prints the settings as apply reads them, with the defaults filled in, as JSON. `dotfiles settings check FILE --sources SOURCES` also says which source set the key a problem names; SOURCES is a file of `<key><TAB><source>` lines, such as `comfyui.root` and `extension video` (`dotfiles apply` writes one).

## The file

Every key is optional except `schemaVersion`. This example uses every key, with example values.

```toml
schemaVersion = 1                      # required: this release reads schema 1

[comfyui]
root       = "~/ComfyUI"               # where Comfy Desktop's folders go before its first run. Linux only
modelsDirs = ["/var/mnt/nas/models"]   # more folders Comfy Desktop reads models from. Linux only

[browser]
personalChrome = false                 # true lets `agent-browser personal` attach to this machine's own Chrome

[agentSecrets]                         # turns on agent secrets: agent-secret, agent-secret-run and the op guard
writeVault = "Agents"                  # the 1Password vault agent-secret writes to
tokenFile  = "~/.config/agent-secrets/op-sa-token"   # the service account token file, placed by hand (mode 600)
```

## Keys

| Key | Type | Default | Rules | Since |
|---|---|---|---|---|
| `schemaVersion` | integer | (required) | `1` | v1.0.0 |
| `comfyui` | table | none | | v1.0.0 |
| `comfyui.root` | string | `"~/ComfyUI"` | An absolute or `~/` folder path, not `/` or the home folder itself. With `comfyui` among the workstation apps, Comfy Desktop's install, models, input, output and cache folders are set under it before Comfy's first run ([workstation apps](workstation-apps.md#comfy-desktop-folders)). Changing it after that first run changes nothing. Linux only for now | v1.1.0 |
| `comfyui.modelsDirs` | list of strings | none | Absolute or `~/` folder paths, added to Comfy Desktop's Shared Models, after its first folder ([workstation apps](workstation-apps.md#comfy-desktop-model-folders)). Linux only for now | v1.0.0 |
| `browser` | table | none | | v1.2.0 |
| `browser.personalChrome` | boolean | `false` | `true` lets `agent-browser personal` attach agents to the Chrome you use on this machine, with all its sign-ins, per command ([browser tool set](browser.md#your-own-chrome)). Off, the agent lane (Chrome for Testing with its own profile) is the only browser agents get. Read only with the `browser-automation` tool set on | v1.2.0 |
| `agentSecrets` | table | none | Its presence turns agent secrets on for this machine: the pinned 1Password CLI, `agent-secret`, `agent-secret-run`, the op guard hook and the deny rules ([agent secrets](agent-secrets.md)). Without it none of them is installed, and an apply after removing it takes the hook and deny rules back out | v1.4.0 |
| `agentSecrets.writeVault` | string | (required) | The vault `agent-secret` writes every new item to, as 1Password names it: 1 to 100 characters, no control characters, no leading `-` and no leading or trailing space | v1.4.0 |
| `agentSecrets.tokenFile` | string | `"~/.config/agent-secrets/op-sa-token"` | An absolute or `~/` path to the file holding the agents' service account token. You place that file by hand, mode 600; apply never writes it. `agent-secret` and `agent-secret-run` refuse to run until it is there, yours and mode 600 (or 400) | v1.4.0 |

## Removed in v2.0.0

`nfsShares`, `fscache` and `openclaw` are no longer keys. A file that still sets one fails apply with a message naming it: move it to an extension that carries the feature, then delete it here ([upgrading to v2.0.0](upgrading-to-v2.md)). The schema stays 1.

## Versions

- `schemaVersion` is a whole number, separate from the repo's release tags. It changes only for a breaking change: a key renamed, removed or given a new meaning, or a stricter rule that rejects files that used to be valid.
- A new optional key keeps `schemaVersion = 1`, and the Keys table says which release added it. A file that uses a key newer than the installed dotfiles fails with "unknown key", so pin the dotfiles release your settings were written for.
- After a schema change, the next release still reads the old version, and prints one line saying to update, for at least one minor release.

## With extensions

[Extensions](extensions.md) (v1.2.0) can contribute values to this file. While none does, nothing here changes. Once one does, `dotfiles apply` writes `settings.toml` from these sources, later wins: core's defaults, each extension's values in the order `~/.config/dotfiles/extensions.toml` lists them, then `settings.local.toml` beside this file, which is yours. A value set twice takes the later one, tables merge key by key, and `comfyui.modelsDirs` keeps each folder once. `dotfiles check` lists every key set by more than one source and which one won.

- The generated file starts with `# dotfiles-ext: generated settings file.` Edit `settings.local.toml` instead. It uses this same schema, `schemaVersion` included.
- A hand-written `settings.toml` (no marker) is never overwritten. `dotfiles apply` stops and says to move it to `settings.local.toml`.
- The merged file goes through the same check as a hand-written one, and a problem names the extension or file that set the key.
- `chezmoi apply` reads `settings.toml` as always, generated or not. No schema key was added for extensions: the schema stays 1.

## For tools that write this file

- Write the whole file in one step (write a temporary file, then rename it), and run `dotfiles settings check FILE` on it first.
- The file is plain TOML: write it with any TOML library. Write the keys only when you mean them; leaving one out takes the default.
- The values are only ever written into this file. dotfiles reads nothing else for these features, and the init answers in `~/.config/chezmoi/chezmoi.toml` stay separate.

## How it works

`home/.chezmoitemplates/dotfiles-settings` is the reference implementation: it reads the file with `include` and `fromToml`, checks each key, and returns the settings with the defaults filled in as JSON. `home/.chezmoiignore` calls it first, which is what fails a bad file before any write. The templates for each feature call it again. `home/.chezmoiversion` requires chezmoi 2.60.0, the oldest release with every template function the repo's templates use: `promptMultichoiceOnce` (in `.chezmoi.toml.tmpl`) arrived in 2.60.0, and the rest are older (`includeTemplate` 2.22.0, `fromToml` and `toToml` 2.19.0, `.chezmoi.workingTree` 2.9.1, `.chezmoiroot` 2.8.0; `include`, `stat`, `joinPath`, `output`, `promptChoiceOnce`, `fromJson` and `toJson` are all in 2.59). An older chezmoi stops with a clear message instead of misreading the file. The data key `dotfilesSettingsFile` replaces the path; it exists for tests, which render the files in `tests/fixtures/settings/` through it (`tests/settings.bats`, `tests/render.bats`).
