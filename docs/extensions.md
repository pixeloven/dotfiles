# Extensions

This repo is the **core**: a generic development environment that works alone. An **extension** is another repo, public or private, that adds to it: its own files, scripts, shell config, apps and core settings. A machine lists the extensions it wants in one file it owns, `~/.config/dotfiles/extensions.toml`. The `dotfiles` command fetches each one at a pinned release and applies it **as its own chezmoi instance**, after core, in list order.

With no `extensions.toml`, nothing changes: core works exactly as it does without this page. Extensions are new in v1.2.0, as the `dotfiles-ext` command; v1.3.0 folds that into `dotfiles`, the one command for core and its extensions ([old names](#old-names)).

## Quick start

```sh
# core first, as the README says (chezmoi init --apply ...), then:
dotfiles ext add https://github.com/example/dotfiles-video.git@v0.3.1   # shows what it runs, then lists it
dotfiles apply                                                           # core, then each extension
```

`dotfiles status` shows where core and each extension are. `dotfiles check` runs every check without writing anything. `dotfiles help` lists every command, the extensions' own included. A plain `chezmoi apply` still applies core alone; run `dotfiles apply` to apply the extensions too.

## The list: `~/.config/dotfiles/extensions.toml`

Yours, beside `settings.toml`. Core never ships one. It is both the list and the lock:

```toml
schemaVersion = 1

# Optional: pin core on this machine. Without it, an extension with pinsCore = true pins core;
# with neither, core's checkout stays where it is.
# [core]
# tag    = "v1.2.0"
# commit = "<the tag's 40-character commit SHA>"

[[extension]]
name     = "personal"                                           # local id: lower-case letters, digits and -
url      = "https://github.com/example/dotfiles-personal.git"   # https, or ssh with a deploy key (below)
tag      = "v2.0.0"
commit   = "<the tag's 40-character commit SHA>"                # the tag must still point here, or apply refuses
pinsCore = true                                                 # at most one extension: its core.lock pins core
# path   = "~/Development/dotfiles-personal"                    # optional: use this working copy instead of a clone
# private = true                                                # optional: this extension may hold your fence words, so dotfiles check does not scan it

[[extension]]
name   = "video"
url    = "https://github.com/example/dotfiles-video.git"
tag    = "v0.3.1"
commit = "<the tag's 40-character commit SHA>"
```

- **List order is precedence order: later wins.** That is the one rule to know ([below](#core-settings-later-wins)).
- Every key is checked, and unknown keys are an error. A URL that carries a user name or token is refused: sign in instead ([private extensions](#private-extensions)).
- `private = true` marks an extension that may hold your private words. With a fence list on the machine (CONTRIBUTING.md, The fence), `dotfiles check` scans core and every extension *without* it, so an unmarked extension is scanned.
- `path` is for a machine where you work on an extension: its working copy is used instead of a clone. It must be clean and at `commit`, unless you pass `--unpinned`.

## Commands

`dotfiles` is the one command for core and its extensions. `apply`, `check`, `pin` and `status` act on core and every listed extension; `ext` manages the list.

| Command | What it does |
|---|---|
| `dotfiles apply [--core] [--only NAME]... [--unpinned]` | Fetches each extension at its pin, puts core at its pin, merges the core settings, runs the same checks as `check` except the fence scan, then applies core and each extension ([apply order](#apply-order)) |
| `dotfiles check [--core] [--only NAME]... [--unpinned] [--all-variants] [--extension DIR]` | Every check, writing nothing. It also lists every shadowed settings key. With a fence word list on the machine it scans core and each fetched extension not marked `private`, and says what it scanned (`apply`, `pin` and `ext update` never run that scan). `--extension DIR` checks a working copy of one extension (its CI uses this). `--all-variants` checks core under every OS, terminal and install target |
| `dotfiles fence [DIR]` | Scans DIR's tracked files and paths for the words in `~/.config/dotfiles/fence.txt` and prints file and line, never the word. `dotfiles check` runs it over core (even with no extension listed) and each fetched extension not marked `private`, when the machine has that list, and says what it scanned. `pin`, `ext update` and `apply` do not run it. `--public` scans for private-looking values with no list |
| `dotfiles pin [--core] [--only NAME]...` | Fetches each extension and puts core at its pin, without applying |
| `dotfiles pin NAME TAG` | Moves an extension's pin to TAG and its commit. `NAME = core` sets the `[core]` pin |
| `dotfiles status [--core] [--only NAME]...` | Core's checkout and pin, then each extension in order: its tag and commit, and whether its clone is at the pin. Offline |
| `dotfiles ext list` | The listed extensions in precedence order: tag, commit, URL, and, once fetched, each one's description and commands. Offline |
| `dotfiles ext add URL@TAG [--name NAME] [--pins-core] [--yes]` | Resolves the tag's commit, fetches it, shows the manifest, the commands it adds and every script it runs, then lists it last. It asks first, unless `--yes`. The name defaults to the manifest's |
| `dotfiles ext update NAME TAG [--yes]` | Moves a listed extension to a new release in one step. It keeps the entry's URL, name, place in the list and `pinsCore`, resolves and fetches TAG, shows the same manifest and scripts as `ext add` plus each script added, changed or removed since the old tag, and asks first, unless `--yes`. The old clone is moved aside until the new one and the list are in place, then removed; an unknown name, a tag that does not resolve or a clone with local changes leaves everything as it was. It does not apply: run `dotfiles apply` after. A `path =` working copy is refused (check out the tag there, then `dotfiles pin NAME TAG`) |
| `dotfiles ext remove NAME` | Drops the entry. It deletes nothing, and prints what to clean up by hand |
| `dotfiles help` | Every command, with each extension command and the extension it comes from |

`dotfiles` also runs core's tools: `dotfiles toolsets` ([tool sets](../CUSTOMIZE.md)), `dotfiles apps` ([workstation apps](workstation-apps.md)), `dotfiles settings` ([settings](settings.md)), `dotfiles fence` ([the fence](../CONTRIBUTING.md#the-fence)), `dotfiles openclaw` (deprecated; [policy](workstation-apps.md#configuration-as-code) with `check` and `apply`, [backup and restore drill](openclaw-backup.md) with `backup` and `restore-drill`) and `dotfiles drift` (what `/codify` reads).

`--unpinned` (for a machine where you work on core or an extension) leaves core's checkout where it is, and uses a `path` working copy as it is. A branch head is never fetched. Exit status: 0 when everything applied or checked, 1 on a problem, 2 on a usage error, 3 when `apply` skipped [steps that need root](workstation-apps.md#steps-that-need-root) but applied the rest.

### Targeting: `--core` and `--only`

With neither, a command acts on core and every listed extension. `--core` picks core, and `--only NAME` (repeatable) picks a listed extension; together they pick the union. `dotfiles apply --only video` applies only `video`; `dotfiles apply --core --only video` applies core, then `video`.

- **The checks still see the whole list.** Precedence and overlaps are properties of the whole list, so every listed extension is fetched at its pin, core's checkout is put at its pin, and the core settings are merged from all of them. An overlap counts when a targeted instance is one of the pair: two extensions you didn't target can't collide through this run.
- **Core's own inputs are written only with core.** Without `--core` (when targeting), `apply` leaves the generated `settings.toml`, the extensions' app rows and core's init answers as they are. If the merge would change them, it says so: `dotfiles apply --core` writes them and applies core.
- **`pin --only NAME`** moves only that extension's clone; `pin --core` moves core's checkout, and the clone of the extension whose `core.lock` pins it.
- An `--only` name that isn't listed is a usage error (exit 2).

## Extension commands

An extension can add a subcommand to `dotfiles`. It ships an executable `bin/dotfiles-<name>` at its repo root (beside its manifest, outside its chezmoi source root) and declares the name in its manifest's `commands`:

```toml
commands = ["video"]   # dotfiles video ... runs bin/dotfiles-video
```

- `dotfiles video ARGS...` runs the extension's `bin/dotfiles-video ARGS...` from its clone (or its `path` working copy), with `DOTFILES_CORE_DIR`, `DOTFILES_CORE_JSON` (`core.json`, as the last apply wrote it), `DOTFILES_EXT_NAME` and `DOTFILES_EXT_DIR` (the extension's checkout) set. It reads the clone as it is, offline.
- `dotfiles help` lists each command with the extension it comes from, and `dotfiles ext add` shows the commands an extension adds before it is listed.
- **Core's commands always win.** An extension command named `apply`, `check`, `pin`, `status`, `ext`, `toolsets`, `apps`, `settings`, `drift`, `fence` or `help` never runs; `dotfiles check` warns about it, and `help` marks it hidden. The one exception is `openclaw`, which core deprecates in v1.18.0 and drops in v2.0.0 ([OpenClaw is deprecated](workstation-apps.md#openclaw-is-deprecated)): an extension that declares it takes it over, and `dotfiles check` and `dotfiles help` say whether the extension's or core's runs.
- **One name, one extension.** Two extensions that declare the same command fail `dotfiles check` and `apply` (when either is targeted), and `dotfiles <name>` refuses to guess. A declared command without an executable `bin/dotfiles-<name>` fails them too.
- A command name follows the extension-name rule: lower-case letters, digits and `-`. An extension that isn't fetched yet adds no command until `dotfiles pin` or `apply` fetches it.

## Extension drift

An extension can report its own drift: local changes it owns that are not yet codified, in the rows `dotfiles drift` prints for core. It declares an executable in its manifest:

```toml
drift = "bin/drift"   # a path inside the extension, run by dotfiles drift
```

- `dotfiles drift` runs it once for each listed extension that is fetched and sits at its pin, in list order, with `DOTFILES_CORE_DIR`, `DOTFILES_CORE_JSON`, `DOTFILES_EXT_NAME` and `DOTFILES_EXT_DIR` set as for [extension commands](#extension-commands). It reads the clone as it is, offline,, with an empty stdin.
- **Rows:** each line the command prints is `<kind><TAB><target><TAB><action>`, the format of core's own rows (`bin/drift`), three non-empty fields. They print after all of core's rows, and `--summary`, `--hook` and `--json` count them. `/codify` reads them unchanged. The extension picks its kinds; give them its own prefix so they don't read as core's.
- **A failing hook never fails drift.** A hook that exits non-zero, is missing or not executable, or prints a malformed line gives one row, `ext-drift<TAB><extension><TAB><what went wrong>`, and none of its own rows. A manifest that doesn't read gives the same row.
- **Skipped, as apply skips it:** an extension that was not fetched, or is not at its pin, adds no row; `dotfiles drift` says so on stderr.
- An extension with no `drift` key changes nothing. The drift command must be read-only and fast: it runs whenever someone runs `dotfiles drift` or `/codify`.

Core's `bin/drift` run directly, as a Claude Code hook does for its summary, reports core only; `dotfiles drift` adds the extensions.

## What an extension is

An extension is a chezmoi source repo with a manifest at its root:

```
dotfiles-ext.toml              # the manifest (below)
bin/dotfiles-<name>            # optional: a command it adds, dotfiles <name> (above)
bin/drift                      # optional: its drift rows, named by `drift` in the manifest (below)
.chezmoiroot                   # "home", as in core
home/
  .chezmoi.toml.tmpl           # its own prompts, if any
  .chezmoidata/                # its data
  .chezmoitemplates/
    core-settings              # optional: its values for core's settings.toml (TOML, schemaVersion included)
    core-init                  # optional: core's init answers, written only when core has no config yet
  .chezmoiscripts/             # its own run_ scripts
  dot_config/<name>/...        # its own targets
  dot_config/zsh/conf.d/<name>.zsh   # optional: shell config, sourced by core's dotfiles.zsh
apps/workstation-apps.tsv      # optional: app rows in core's catalog format
Brewfile                       # optional: more Homebrew packages
core.lock                      # optional: the core release it pins, for pinsCore
```

`dotfiles-ext.toml`:

```toml
name        = "video"
description = "Video production apps and settings"
version     = "0.3.1"                 # optional, informational
commands    = ["video"]               # optional: the commands it adds, each a bin/dotfiles-<name>
drift       = "bin/drift"             # optional: reports its own drift rows ([extension drift](#extension-drift))
requires.core   = ">=1.2.0, <2.0.0"   # the core releases it is tested against
requires.schema = 1                   # the core settings schema its core-settings writes
```

`requires.core` is a comma-separated list of `>=`, `>`, `<=`, `<` and `=` constraints. If the core release doesn't satisfy it, or core reads another settings schema than `requires.schema`, apply stops before writing anything and names the extension.

`core.lock`, for an extension that pins core (`pinsCore = true` in the list):

```toml
repo   = "pixeloven/dotfiles"   # owner/name on GitHub
tag    = "v1.2.0"
commit = "<the tag's 40-character commit SHA>"
schema = 1                      # the settings schema that release reads
```

### What an extension may do

- **Manage its own targets:** files, `~/.local/bin` commands, systemd user units, launchd agents, and its own scripts.
- **Read the facts core exposes:** `${XDG_STATE_HOME:-~/.local/state}/dotfiles/core.json`, written by `dotfiles apply` before any extension renders. `dotfiles` also passes its path as `DOTFILES_CORE_JSON` (and `DOTFILES_CORE_DIR`, `DOTFILES_EXT_NAME`). It holds `schemaVersion`, `os`, `arch`, `installTarget`, `container`, `terminal`, `toolsets` (the answer as written: set names, or old set names), `toolsetsExclude` (the single tools left out of those sets), `toolsetTools` (every tool those two turn on, as `<set>/<tool>`, such as `cluster-ops/helm`), `legacyToolsets` (each old set name with a tool still on, such as `kubernetes`; both are empty when core is pinned to a release from before the tool sets were grouped by job), `workstationApps` (the selected app ids, as before: the menu that now groups the apps by job beside the tool sets changes neither the ids nor the list), `core` (`dir`, `release`, `commit`), `extensions` (the names applied, in order) and `settings` (core's settings as apply reads them, defaults filled in). The tool sets were regrouped by job: `kubernetes` and `talos` became `cluster-ops`, `terraform` and `ansible` `infra-as-code`, `aws` `cloud`, `browser` `browser-automation` and `agent-dev` `agent-tooling`, and `dotfiles toolsets` and `chezmoi init` write the new names to `toolsets`. A check such as `has "browser" $core.toolsets` should read `legacyToolsets`, or better `toolsetTools` for the tool it needs. While an extension's `.chezmoi.toml.tmpl` and `core-settings` render, `settings` is the settings file as it was before this run's merge. Read it like this:

  ```
  {{- $core := include (env "DOTFILES_CORE_JSON" | default (joinPath .chezmoi.homeDir ".local/state/dotfiles/core.json")) | fromJson -}}
  ```
- **Add core settings** through `core-settings` ([below](#core-settings-later-wins)).
- **Add workstation apps** through `apps/workstation-apps.tsv`, in core's exact column format ([workstation apps](workstation-apps.md)). Its rows show up as `<extension>/<id>`, in `dotfiles apps list` and `enable`, and install through core's methods. An apt row for a vendor that publishes only a `.deb` uses the pinned form: `desktop:<command or app name>:<desktop id>:<link scheme>;deb:<upstream version>:<sha256>:<url>` (the version has no epoch or Debian revision). Core downloads the file, checks the sha256 and installs it with `apt-get` as root, which an extension may not do from an apply, and drift reports a copy older than the version ([pinned .deb rows](workstation-apps.md#pinned-deb-rows)). The form installs the package; core's generic desktop export is optional (empty desktop fields, `desktop:::`, skip it), an extension's own steps carry any launcher or autostart entry, and core's OpenClaw-only steps run only for core's own `openclaw` row.
- **Add Homebrew packages** through its `Brewfile`. `dotfiles apply` runs `brew bundle` on it after core's apply, where core's own Brewfile would install (inside the box when `installTarget` is `distrobox`).
- **Add shell config** through a drop-in in `~/.config/zsh/conf.d/`. `dotfiles.zsh` sources every `conf.d/*.zsh` in name order: in a non-interactive shell after the environment is set, in an interactive one last, after the prompt and plugins. You can use drop-ins with no extension, too.
- **Keep its own settings file**, such as `~/.config/dotfiles/ext/<name>.toml`, with its own validator, the way core checks `settings.toml`.
- **Add a `dotfiles` subcommand** through `bin/dotfiles-<name>` and its manifest's `commands` ([extension commands](#extension-commands)).
- **Report its own drift** through a `drift` command in its manifest ([extension drift](#extension-drift)).
- **Hold `op://` references.** They are pointers, not secrets.

### What an extension may not do

- **Manage a core target, or another extension's.** The overlap check refuses it ([below](#overlap-checks)).
- **Write core's chezmoi config or state.** The one exception is `core-init`, written once, and only when core has no config yet.
- **Patch a core-owned file key by key**, such as `~/.claude/settings.json` or `~/.gitconfig`. Those are core's patch points.
- **Hold secrets.** Run gitleaks in its CI, as core does.
- **Run `sudo` or `rpm-ostree` from an apply.** Print the command for the user instead, as `network-shares install` does.
- **Write `~/.config/dotfiles/settings.toml` directly.** It contributes only through `core-settings`.

Network shares are the first core feature to move out of core into an extension: deprecated in v1.5.0, they leave core in v2.0.0, and an extension that wants NFS mounts or FS-Cache carries its own command, templates and settings ([network shares](network-shares.md#deprecated)).

## Core settings: later wins

Core's settings file ([docs/settings.md](settings.md)) is still one file, read and validated by core. When extensions contribute to it, `dotfiles apply` writes it from these sources, in this order, **later wins**:

**core defaults ← each extension's `core-settings`, in list order ← `~/.config/dotfiles/settings.local.toml` (yours)**

| Kind of key | Rule | Example |
|---|---|---|
| A value (`comfyui.root`, `fscache.bcull`) | Later wins. `dotfiles check` lists every key set by more than one source, and which one won | `comfyui.root` set by `video`, overridden in `settings.local.toml` |
| A table (`fscache`, `comfyui`) | Merged key by key | |
| A list of tables (`nfsShares`) | Appended in source order. Core's check then refuses a duplicate or nested mount point | |
| A list of values (`comfyui.modelsDirs`) | Joined, each value once, in first-seen order | |
| `schemaVersion` | Every source declares the schema core reads; a mismatch names the source | |

- **The generated file** starts with `# dotfiles-ext: generated settings file.` (the v1.2.0 marker, kept so files written then are still recognised) and names its sources. Don't edit it: put your values in `settings.local.toml`, which wins over every extension.
- **A hand-written `settings.toml` is never overwritten.** If extensions start contributing settings and your `settings.toml` has no marker, apply stops and says to move it to `settings.local.toml`.
- **A bad value names its source.** The merged file goes through core's own `dotfiles settings check`, with `--sources`, so the message ends with, for example, `(set by extension video)`.
- **No extension contributes settings:** nothing changes, and you keep writing `settings.toml` by hand.
- **An extension that couldn't be fetched:** `settings.toml` and the extension app rows are left as they were, since its values are unknown.
- Precedence is only for settings values. Two sources managing the same file is always an error.

## Overlap checks

Before anything is written, and again after core's apply, `dotfiles` compares every pair among core and the extensions (with [targeting](#targeting---core-and---only), the pairs a target is part of):

- No target is managed by two instances, and a file in one may not be a directory in another.
- No extension's target sits under another instance's `exact_` directory or matches its `.chezmoiremove`, since that instance's apply would delete it.
- App IDs are unique once prefixed with the extension's name. Drop-in names are targets, so the first rule covers them.
- `requires.core` holds for the core release, and `requires.schema` is the schema core reads.

`dotfiles check --all-variants --extension .` runs the check against core under each OS, terminal and install target, with every tool set and app on, so a target core manages under any answers counts. Run it in an extension's CI against the oldest and the newest core in its range. What a `run_` script does at run time can't be checked: an extension's scripts must touch only its own files.

## Apply order

`dotfiles` sets `umask 022` for itself and everything it runs, whatever the calling shell has, so an apply writes the same modes from any shell. An extension command or script that writes something private sets its mode itself.

1. Read `extensions.toml`, then fetch each extension at its commit. A clone already at the pinned commit needs no network, so an offline apply works.
2. Find the core pin: `[core]` in the list, else the `pinsCore` extension's `core.lock`, else none. Move core's checkout to it. It is never reset, and a checkout with local changes is refused.
3. Check each manifest's `requires` against core.
4. Render each extension's chezmoi config and its `core-settings`. Merge them with `settings.local.toml`, and check the result with core's `dotfiles settings check`.
5. Run the overlap check. **Up to here, nothing is written.**
6. Write `settings.toml`, the extension app rows and each extension's chezmoi config. Write core's init answers from `core-init` if core has none yet. Then apply core (`chezmoi init --apply`) and write `core.json`.
7. Run the overlap check again, then apply each extension in list order, each with its own config and state: `~/.config/dotfiles/extensions/<name>/chezmoi.toml`, with its state beside it.
8. Print one line for core and each extension. An extension that couldn't be fetched is skipped with a one-line fix, and makes the run exit 1; core and the others still apply.

## Private extensions

`dotfiles` uses plain git. It runs git with no password prompt (`GIT_TERMINAL_PROMPT=0`), gives up on a stalled connection, and never takes a URL that carries credentials.

- **A machine you sit at:** `brew install gh`, then `gh auth login && gh auth setup-git`. https URLs then just work.
- **A headless machine:** a read-only **deploy key** per repo, with an ssh URL. GitHub allows a deploy key on one repo only, so two private extensions need two `Host` aliases in `~/.ssh/config`, and URLs that use them:

  ```
  Host github.com-dotfiles-personal
    HostName github.com
    IdentityFile ~/.ssh/dotfiles-personal-deploy
    IdentitiesOnly yes
  ```
  `url = "git@github.com-dotfiles-personal:example/dotfiles-personal.git"`
- **Not signed in yet:** core applies, and the extension prints `extension <name>: not fetched from <url> (...); sign in first (gh auth login && gh auth setup-git), then run dotfiles apply`.
- **Never** put a token in a URL, in `extensions.toml` or in any repo.

## Trust

An extension runs scripts as you, so listing one means trusting its author.

- Pinning to a commit means a moved tag or a force-push is refused, not followed.
- `add` shows the scripts an extension carries before anything is listed.
- A selected pack's pinned `.deb` apt row (`;deb:` in its `apps/workstation-apps.tsv`) trusts the pack's choice of package and sha256: core downloads that file and installs it with `apt-get` as root, so the package's own scripts can run as root. Read the pin before you select the row.
- Nothing is fetched from a branch head. A local clone with changes is never touched.

## The contract between core and extensions

- **Core works alone, and never names an extension.** Core's code knows the mechanism and reads a user-owned list. Which repos a machine uses lives only on that machine.
- **Dependency runs one way:** extension → core. The interface is what this page lists: core's versioned settings schema ([docs/settings.md](settings.md)), `core.json`, the `conf.d` drop-ins and the app catalog format. A breaking change to any of them is a new major core release.
- **Every machine installs core first, then lists its extensions.** An extension can still pin the core release the machine runs: with `pinsCore = true` in the list, its `core.lock` decides core's version. Then one change to that extension's `core.lock` moves every machine that lists it, and every machine still runs a tagged core release. A machine where you work on core uses `--unpinned`.
- **Secrets live in neither.** They are read at apply time from a secrets manager, or placed by hand.
- **No `chezmoi apply` hook.** A plain `chezmoi apply` applies core alone; `dotfiles apply` applies everything, and the docs and hints point to it.

## Where things live

| Path | What |
|---|---|
| `~/.config/dotfiles/extensions.toml` | The list (yours) |
| `~/.config/dotfiles/settings.local.toml` | Your core settings, winning over every extension (yours) |
| `~/.config/dotfiles/settings.toml` | Core's settings: generated once an extension contributes settings, else yours |
| `~/.local/share/dotfiles/extensions/<name>/` | Each extension's clone |
| `~/.config/dotfiles/extensions/<name>/chezmoi.toml` | Each extension's chezmoi config, with its state beside it |
| `~/.local/state/dotfiles/core.json` | The facts extensions read |
| `~/.local/state/dotfiles/workstation-apps.ext.tsv` | The extensions' app rows, IDs prefixed |
| `~/.config/zsh/conf.d/*.zsh` | Shell drop-ins |
| `~/.local/bin/dotfiles` | The command; its `toolsets`, `apps` and `settings` tools are in `~/.local/libexec/dotfiles/` |

`XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `XDG_STATE_HOME` move these when set to absolute paths. `home/dot_local/bin/executable_dotfiles` is the command, and `tests/dotfiles.bats` tests it, with small extensions built in a throwaway HOME.

## Old names

v1.3.0 renamed the commands. The old names still work until the next release: each prints one line on stderr naming the new form, then runs it.

| Old (v1.2.0) | New (v1.3.0) |
|---|---|
| `dotfiles-ext apply`, `check`, `pin` | `dotfiles apply`, `check`, `pin` |
| `dotfiles-ext list` | `dotfiles status` |
| `dotfiles-ext add`, `remove` | `dotfiles ext add`, `ext remove` |
| `toolsets` | `dotfiles toolsets` |
| `workstation-apps` | `dotfiles apps` |
| `dotfiles-settings` | `dotfiles settings` |
| `~/Development/dotfiles/bin/drift` | `dotfiles drift` (the script stays where it is; the session hooks run it there) |

Nothing else changed name: the manifest is still `dotfiles-ext.toml`, the generated settings file keeps its marker, and `DOTFILES_CORE_JSON`, `DOTFILES_CORE_DIR` and `DOTFILES_EXT_NAME` are as before.
