# Operator home

> **Deprecated; core removes it in v2.0.0.** See [Deprecated](#deprecated). It works exactly as before until then.

Opt-in. The chezmoi data key `operatorHome` sets up a classic Operator home: a clone of the public pixeloven/operator at the commit pinned in `lib/operator-home.txt`, and the `~/.local/bin/operator` command that opens it. CUSTOMIZE.md ("Operator home") describes how it works and RUNBOOK.md section 15 walks through it.

## Deprecated

Core deprecates the Operator home: the `operatorHome` data key, `lib/operator-home.sh`, `lib/operator-home.txt`, the apply step `home/.chezmoiscripts/run_after_61-operator-home.sh.tmpl`, `tests/operator-home.bats` and the `operator-*` drift rows. Core v2.0.0 removes them. Core is a generic development environment and a personal Operator home is machine-specific setup, so it moves to the [extension](extensions.md) model.

Until v2.0.0 nothing changes in behaviour. A new home is still cloned, the command is still written and `dotfiles drift` still reports it. One thing is new: every apply with `operatorHome` set prints one line on stderr, `operator home: deprecated; core v2.0.0 drops operatorHome and its setup. Carry them in an extension instead (docs/operator-home.md#deprecated)`.

What to do before moving to core v2.0.0:

1. **Move the setting to an extension that carries the setup.** The extension provides its own setup script and apply step, and reads the home's folder from its own setting. Do this before you upgrade core, and only once the extension is listed and `dotfiles check` passes.
2. **Leave what exists alone.** An existing home, its `data/` and `state/`, and the `operator` command are never touched by the upgrade. An extension that writes the same command can take it over: the file's first lines say it was written by dotfiles.
3. **Then remove `operatorHome`** from `~/.config/chezmoi/chezmoi.toml`. Until the extension is in place, keep it: without the key a v1.x core stops reporting the home, and from v2.0.0 the key does nothing.
4. **You never set `operatorHome`:** nothing to do.
