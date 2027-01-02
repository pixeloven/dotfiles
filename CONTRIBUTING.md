# Contributing

## What belongs in core

This repository is the core. Its base is what anyone setting up a terminal and agent CLIs on macOS or Linux would want. Every other feature is a pack. Check a new feature against this section before you add it.

### The base test

A feature joins the base only when all three hold:

1. **Anyone wants it.** It is useful without a particular machine, network, service, account or hobby.
2. **It holds none of anyone's values.** It names no host, address, share, person, agent, account, vault or company. Any such value comes from a setting that a pack or the machine fills.
3. **It is the engine, or a plain catalog row.** If only a pack uses it, it is the mechanism packs plug into (settings, tool sets, the app catalog and its install methods, drift, the extension contract), or a catalog row that installs a vendor's package and configures nothing.

### Everything else is a pack

A pack is **private** when it holds personal values or work material. It is a **public add-on** when it holds neither, others could use it, and it passes the fence check, which blocks private values from reaching a public repository. When unsure, make it a private pack: going public later is easy, and taking back what was published is not.

### Where today's features go

| Feature | Goes to | Notes |
|---|---|---|
| Terminal and shell: Ghostty, Ptyxis theme, zsh, Starship, fzf, zoxide, eza, bat, glow, delta, tmux, oh-my-zsh | Base | |
| Herdr, Claude Code and Codex settings and hooks, the `/lastreply` and `/codify` skills, the secrets guard | Base | |
| Settings file, tool sets, app catalog and install methods, drift, extension contract, `dotfiles` commands | Base | The engine packs plug into |
| Tool sets `cloud`, `cluster-ops`, `infra-as-code`, `containers` | Base | Catalog rows that install vendors' packages |
| Workstation apps: Herdr desktop, Claude and ChatGPT desktop apps, VS Code, Obsidian, Infinitary | Base | Catalog rows that configure nothing |
| Agent prerequisites: `gh`, `jq`, Node through fnm, `uv`, the 1Password CLI, and the repo checks' tools | Base | |
| Per-machine values: machine definitions and their settings | Private pack | |
| Voice: the `voice` tool set, spoken alerts, dictation and their models | Public add-on | Leaves core at the public release |
| Agent tools: the `browser-automation` and `agent-tooling` tool sets, the crew plugins and the Impeccable skill | Public add-on | Leaves core at the public release |
| Creative apps: Blender and Comfy Desktop, with Comfy's folders | Public add-on | Leaves core at the public release |
| Bazzite host: Sunshine and Docker's engine, layered on the host | Public add-on | Leaves core at the public release |

At the public release, a core install without the public add-on packs gets no spoken alerts and no crew plugins until a pack is listed.

## The fence

This repository is public, so nothing that belongs to a company or a person may reach it: no host, address, share, person, account, vault or employer. The fence has six parts. None of them puts a private word in a repository, a CI secret or an outside service.

- **A word list on your machine.** `~/.config/dotfiles/fence.txt` holds one word or value per line (a line that starts with `#` is a comment). Make it mode 600; the scan refuses a list that others can read. Never commit it, and never copy it into CI or a chat. Words match as whole words in any capitalisation, so `ban` does not match `banana`. To get the list onto a new machine, copy it by hand from one you trust; each maintainer keeps their own.
- **`dotfiles fence [DIR]`** scans the tracked files and file paths in DIR (default: the current folder) for those words. It prints the file and line, and for a path hit the path with the word hidden, never the word. A symlink is judged by the target text it stores; the file it points at is not read. With no list, or one that holds no words, it warns and passes, so a stranger can contribute; `DOTFILES_FENCE_REQUIRED=1` makes that fail. It exits 1 on a hit.
- **A pre-push hook** in `.githooks` runs it on the commits being pushed: every line they add or change (even one a later commit in the same push removes, or one only a merge's conflict resolution adds), the whole of any file Git treats as binary, and each path a commit adds. A standalone `dotfiles fence` reads every tracked file and path as it is checked out now, so it can find more than the hook, which reads only what the push brings. It asks the destination once per push which commits it already has, so a stale remote-tracking ref cannot hide a leak; a path counts only when a commit adds it (its content is read whenever the commit changes it), so deleting an old path or merging in one that is already published does not block a push. With no list the hook warns and passes without contacting the destination. Enable it once per clone, with the secret guard: `git config core.hooksPath .githooks`. Git says nothing when a clone never did, so a push from a clone you are not sure of, and every agent's push, names the hook itself: `git -c core.hooksPath=.githooks push`. `git push --no-verify` skips it, which is on you.
- **A record of each push.** When the hook lets commits through, it ends with one `word-list scan` line: that the scan ran and up to which commit, or that it did not run because the machine has no words to look for. Quote that line in the pull request. It holds nothing from the list, nor where the list is; the warning above it names the list's path, so leave that out. No line means the hook did not run.
- **`dotfiles check`** runs the scan over core's checkout, even when no extension is listed, and over every listed extension that is fetched, when the machine has a list. It says which of them it scanned and which it did not, so you can run it before you move a pin. Nothing runs it for you: `dotfiles pin`, `dotfiles ext update` and `dotfiles apply` do not scan, and `check` reads core and each extension as they are checked out now. Mark an extension that is allowed to hold your words (a private pack) with `private = true` in `extensions.toml`; an unmarked extension is scanned.
- **CI** runs `bin/fence --public` on GitHub-hosted runners. This repository is public, so its jobs never use the self-hosted pool. CI has no list, so it flags what looks private anywhere: private IPv4 ranges (10/8, 172.16/12, 192.168/16, 100.64/10), email addresses other than placeholders (`example.*`, `.invalid`, `.test`, `localhost`), no-reply addresses and `git@github.com`, and `op://` paths other than placeholders. Its log names the file, line and kind of value, never the value, because the log is public. A documented example that looks private goes in `lib/fence-allow.txt`, one exact value per line: only values the docs show, never a test fixture (build those from parts in the test). Gitleaks still runs as before, for secrets.

CI checks out a commit that is already pushed, so it is a post-push check of what is now public, not a guarantee that nothing was published. What stops a leak before it leaves your machine is the pre-push hook and your list.

CI cannot catch your own words. The list on your machine does, so keep it current when you add a project, host or person to your private packs.

## Merging

The maintainer decides every merge along two dimensions: **alignment** and **risk and complexity**.

### Alignment: is this what was asked for?

- When a request leaves real room for interpretation, ask the maintainer before you build. The cases are two reasonable designs, an unstated trade-off, or a scope boundary you would have to guess. Ambiguous requirements are a decision to settle, not something to resolve in a pull request.
- At review time, check the change against the request and the decisions recorded for it. If the change makes a choice the requirements did not settle, raise it as a question for the maintainer rather than merging it. The answer decides whether the change merges as is, changes, or is redone.

### Risk and complexity: the seven gates

A change is **low** risk only when every gate holds:

| # | Gate | Holds when |
|---|---|---|
| 1 | Checks | Every required check is green, with no waiver, and the independent review passed with no open findings |
| 2 | Scope | It implements an approved task and stays inside it |
| 3 | Live effect | Merging changes nothing live: no deploy, apply, release, publish or auto-sync to a running system |
| 4 | Sensitivity | It touches none of: auth, permissions, secrets or credentials, security controls, network exposure, storage, backups, data deletion, migrations or schema, CI permissions or branch protection, agent instructions and safety rules |
| 5 | Reversibility | A plain revert fully undoes it |
| 6 | Size and novelty | About 400 changed lines or fewer, excluding generated files and lockfiles, and no new runtime dependency |
| 7 | Exposure | No private or internal detail lands in a public repository |

### What happens

| | Low (all gates hold) | Medium (gate 2, 3, 5 or 6 fails) | High (gate 4 or 7 fails, or destructive or irreversible) |
|---|---|---|---|
| **Clearly aligned** | **Approve:** a one-line summary and a link; wait for the maintainer's merge word | **Approve:** a one-line summary and a link; wait for the maintainer's merge word | **Review:** the maintainer reads the change before any merge word |
| **Alignment unclear** | **Decision:** ask the maintainer the requirement question; the pull request waits | Decision | Decision |

No agent merges a change without the maintainer's merge word, whatever its level. Every project keeps Ask before merging on.

Never waive a failing or missing check unless the maintainer names that check. When torn between two levels, use the stricter one.
