# Agent-tooling tool set

The `agent-tooling` tool set (named `agent-dev` before the sets were grouped by job; a config that still says `agent-dev` keeps working) installs the command-line tools that agent development work runs on: the no-mistakes validation gate, treehouse worktree pools, and the axi CLIs agents use for GitHub, task backlogs, provider quotas and HTML artifacts. It is off by default; `dotfiles toolsets on agent-tooling` turns it on, or tick it at `chezmoi init`.

Each of its six tools can be left out on its own: untick it in the optional step after you pick the set at `chezmoi init`, or run `dotfiles toolsets off treehouse` (`on treehouse` brings it back). A tool left out (listed in `toolsetsExclude`) is neither installed nor checked by drift; the others are.

As with every set, a machine whose chezmoi config still has the legacy `opsTools = true` and no `toolsets` key gets it too. Set an explicit `toolsets` list (or run `dotfiles toolsets off agent-tooling`) to leave it out.

## What it installs

`chezmoi apply` runs `lib/agent-dev.sh ensure`, naming the tools that are on, while the set is on. It installs each of those tools that is missing or older than its pin in `lib/agent-dev.txt`, from the vendor's own channel:

| Tool | Pin | From | Where |
|---|---|---|---|
| [no-mistakes](https://github.com/kunchenguid/no-mistakes) | 1.106.1 | The GitHub release archive its `install.sh` downloads, kept only if its sha256 matches the pin (taken from the release's `checksums.txt`) | `~/.no-mistakes/bin/no-mistakes`, with a `~/.local/bin/no-mistakes` link, as its installer lays it out |
| [treehouse](https://github.com/kunchenguid/treehouse) | 3.1.8 | The same, from its own releases | `~/.local/bin/treehouse` |
| `gh-axi`, `tasks-axi`, `quota-axi`, `lavish-axi` | 0.1.43, 0.2.6, 0.1.67, 0.1.98 | npm, as globals of fnm's default Node: `fnm exec --using=default npm install -g --ignore-scripts <package>@<pin>` | that Node's global `node_modules` |

Release builds are pinned for Linux and macOS on x86_64 and arm64. A newer copy, such as one a tool's own `update` command installed, is left alone, and a `~/.local/bin` name that already belongs to another copy is never replaced. A new no-mistakes binary takes effect for a running daemon only after `no-mistakes daemon restart`; apply never restarts it, since that would end pipeline runs in progress.

The npm tools need Node from fnm (`fnm install 22 && fnm default 22`, RUNBOOK); until then apply says so and installs the release tools only. The npm globals belong to one Node version, so after `fnm default` moves to a new one, run `dotfiles apply` again. With `installTarget = "distrobox"` the set installs in the box only, like the Brewfile; the box and the host share `~/.local/bin`, `~/.no-mistakes` and fnm's Node through the shared home.

Setup that belongs to each repo or session stays yours: `no-mistakes init` in a repo, `herdr integration install`, and any agent hooks a tool's `setup` command offers.

### no-mistakes in the box

On Bazzite (`installTarget = "distrobox"`) the no-mistakes daemon has to run in the box. The box's `systemctl --user` is the host's, so a no-mistakes command that finds no daemon would install it as a host systemd unit. That unit's pipelines run with the host's tools and fail to push, since the host has no `gh`. dotfiles installs `~/.local/libexec/no-mistakes-box/no-mistakes`, in the box only, and the box's zsh puts its folder first on `PATH`. That `no-mistakes` sets `NM_TEST_START_DAEMON=1` (start a detached daemon, not a service) and, unless one is set, `NM_HOME=~/.no-mistakes`, then runs the next `no-mistakes` on `PATH`, normally the pinned one through its `~/.local/bin` link. Every process started from the box inherits that `PATH`, including agents whose launcher passes on only some variables, so after a reboot the first `no-mistakes` command, whoever runs it, starts the daemon in the box. RUNBOOK §9b moves an existing daemon into the box and lists what the wrapper doesn't cover.

## Drift

`dotfiles drift` (and `/codify`) report, for the tools of the set that are on:

- `agent-dev-missing`: a pinned tool isn't installed. `dotfiles apply` installs it.
- `agent-dev-behind`: it is older than its pin. `dotfiles apply` updates it.
- `agent-dev-ahead`: it is newer than its pin. Bump the pin, or leave it.
- `agent-dev-shadowed`: another no-mistakes or treehouse comes first on `PATH`, so the pinned one never runs. The box's no-mistakes wrapper doesn't count, since it runs the next one on `PATH`.

The check is offline: it reads `--version` and the npm packages' `package.json`.

## Updating a pin

Edit `lib/agent-dev.txt`. For a release, pick one at least two weeks old, copy the four `linux`/`darwin` sums for `amd64` and `arm64` from its `checksums.txt`, and change the version and its sums together. For an npm tool, change its version. Then `dotfiles apply`.

## Turning it off

`dotfiles toolsets off agent-tooling` stops apply from managing the tools; they stay installed. To remove them, delete `~/.no-mistakes/bin/no-mistakes` and its `~/.local/bin` link (stop its daemon first; `~/.no-mistakes` also holds its run history), delete `~/.local/bin/treehouse`, and run `npm uninstall -g gh-axi tasks-axi quota-axi lavish-axi` under fnm's default Node.
