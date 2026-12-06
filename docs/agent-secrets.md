# Agent secrets

The agent-secrets feature lets coding agents (Claude Code, Codex) use 1Password secrets **by reference, never by value**. Agents read a secret by handing an `op://vault/item/field` reference to the command that needs it. They write a secret only through `agent-secret`, which puts it in one vault set aside for agents and prints just the new item's ID. A guard hook and deny rules stop the commands that would print a value into the session.

It is off by default. It turns on for a machine when that machine's [settings file](settings.md) has an `[agentSecrets]` table. A private layer usually writes that table: an [extension's](extensions.md) `core-settings` decides which machines get it and names the vault. This repo holds no vault names, host names or tokens.

## What it installs

With the table, `chezmoi apply` adds:

| What | Where |
|---|---|
| The 1Password CLI, pinned with a sha256 per platform in `lib/agent-secrets.txt` and downloaded from 1Password's own server when missing or at another version. It is not put on `PATH`: the Brewfile's `1password-cli` is still the `op` you run | `~/.local/share/agent-secrets/bin/op` |
| `agent-secret`, the only way agents write ([below](#writing-agent-secret)) | `~/.local/bin/agent-secret` |
| `agent-secret-run`, `op run` as the agents' service account ([below](#reading-references-not-values)) | `~/.local/bin/agent-secret-run` |
| Their shared shell library | `~/.local/libexec/agent-secrets/common.sh` |
| The guard hook, `op-guard.sh` ([below](#the-guard)) | `~/.claude/hooks/op-guard.sh` |
| The guard hook and deny rules, merged key by key. Every other hook and rule stays | `~/.claude/settings.json`, and `~/.codex/hooks.json` where Codex is installed |
| Codex exec-policy rules that forbid `op read` and direct item writes | `~/.codex/rules/agent-secrets.rules` |
| The write vault and token file path from the settings file, for the commands above (its folder is mode 700) | `~/.config/agent-secrets/config.json` |

Every file lives in the home folder, so on a distrobox host the host and the box share them.

## The token file

One service account per consumer: on an agent machine, one service account token gives agents what they may do in 1Password (typically read on a shared vault, read and write on the agents' vault, and nothing else). You grant those vault permissions in 1Password, not here. Those permissions are the real boundary: the wrapper and the guard keep values out of an agent's context, but they cannot widen or narrow what the token may do.

Place the token by hand, once per machine. It is never in a repo and never written by apply:

```sh
umask 077
$EDITOR ~/.config/agent-secrets/op-sa-token      # paste the token, save
chmod 600 ~/.config/agent-secrets/op-sa-token
```

That is the default path; `agentSecrets.tokenFile` names another. `agent-secret` and `agent-secret-run` refuse to run unless the file is a regular file (not a symlink), yours, non-empty and mode 600 (or 400). They read it themselves and pass it to `op` in its environment only, never on a command line. Every other 1Password sign-in (`OP_CONNECT_*`, `OP_SESSION_*`, `OP_ACCOUNT`) is dropped for that `op`, so it acts as the service account and nothing else.

## Settings

```toml
schemaVersion = 1

[agentSecrets]
writeVault = "Agents"                              # required: the vault agent-secret writes to
tokenFile  = "~/.config/agent-secrets/op-sa-token" # optional; this is the default
```

[docs/settings.md](settings.md#keys) has the rules for each key. `dotfiles settings check` says `agent secrets on` while the table is there.

## Reading: references, not values

Refer to a secret as `op://<vault>/<item>/<field>` and let 1Password resolve it where it is used:

- **`agent-secret-run [--env-file FILE]... -- COMMAND`** runs COMMAND with each environment variable (and each `--env-file` line) whose value is an `op://` reference set to the secret it names. It is `op run` with the token from the token file. op masks those secrets in COMMAND's output, `--no-masking` is refused (and `OP_RUN_NO_MASKING` and `OP_FORMAT` are dropped), and the token itself is taken out of COMMAND's environment.

  ```sh
  DB_PASSWORD="op://Agents/db/password" agent-secret-run -- ./migrate
  agent-secret-run --env-file .env.op -- npm test     # .env.op holds KEY=op://... lines
  ```

- **`op inject -i TEMPLATE -o FILE`** writes a config file with its references resolved, straight to disk (mode 600). Without `-o` it would print the secrets, so the guard blocks it.

## Writing: agent-secret

`agent-secret` has two verbs. Both create a new item in the vault `writeVault` names, as the service account, and print only the new item's ID. There is no `--vault`, and no way to read, change or delete an item.

```sh
agent-secret generate --title "CI deploy password"                 # 1Password generates it
agent-secret generate --title "svc login" --category login --username svc-bot --recipe letters,digits,24
some-tool create-key | agent-secret store --title "API key" --category api-credential
agent-secret store --title "TLS key" --file ./key.pem
```

- **generate** makes a `password` (default) or `login` item, with a password 1Password generates. `--recipe` is op's `--generate-password` recipe (default `letters,digits,symbols,32`).
- **store** makes a `password` (default), `login` or `api-credential` item holding a value it reads from stdin (a pipe, never a terminal) or from `--file`. One trailing newline is dropped. The value reaches op inside a JSON item template on op's stdin, so it never appears as an argument any process list shows. A value given as an argument (`--value`, `--password`, ...) is refused.
- Both take `--url` and `--tags`. op's whole reply, value included, stays inside the script.

Use the ID it prints in references: `op://<vault>/<ID>/password` (or `/credential` for an API credential).

## The guard

`op-guard.sh` is a PreToolUse hook for Claude Code (Bash and Read) and Codex (Bash). It splits a command the way a shell would, on `;`, `&&`, `|`, newlines, `( )`, `$( )` and backticks, inside double quotes too. Quoted text stays one word, so `grep "op read" docs/` is fine. It looks through `sudo`, `env`, `xargs`, `eval`, `bash -c`, `op run --`, `agent-secret-run --`, and the wrappers that reach the host from a container or a Flatpak (`distrobox-host-exec`, `host-spawn`, `flatpak-spawn --host`), and skips comments and here-document bodies. It blocks, with the reason and the alternative on stderr:

| Blocked | Instead |
|---|---|
| `op read` | a reference through `agent-secret-run`, or `op inject -o FILE` |
| `--reveal` or `--no-masking` on any op command, and setting or exporting `OP_RUN_NO_MASKING` | masking on: `op run`, `agent-secret-run` |
| `op item get` with `--fields`, `--otp` or JSON output (`--format json`, or `OP_FORMAT=json` set or exported) | `op item get` without them shows the item with its secrets concealed |
| `op inject`, and `op document get`, without `--out-file` | write the result to a file |
| `op item create`, `edit`, `delete`, `move`, `share`, and `op document create`, `edit`, `delete` | `agent-secret generate` or `store` |
| reading the token file (Claude Code's Read tool, or a command naming it other than `chmod`, `ls`, `stat` or `test`) | `agent-secret`, `agent-secret-run` |

The Claude Code deny rules (`lib/agent-secrets-claude.fragment.json`) and the Codex rules (`home/dot_codex/rules/agent-secrets.rules`) block the plainest forms before the hook runs. Codex runs a new or changed hook only after you approve it once in its `/hooks` review.

This is a guard rail against reveals by habit or by mistake, not a sandbox. Anything that runs as you can read the token file and run op another way: through a script file, a variable holding the command, or another language. The service account's vault permissions are what limit the damage.

## Drift

`dotfiles drift` (and `/codify`) report, while the table is there:

- `agent-secrets-missing`: the pinned op isn't installed, or is at another version. `dotfiles apply` installs it.
- `agent-secrets-guard`: the guard hook or a deny rule is gone from `~/.claude/settings.json`, or the hook from `~/.codex/hooks.json`. `dotfiles apply` puts them back.
- `agent-secrets-token`: the token file is missing, or isn't a file of yours with mode 600 (or 400). Place it as [above](#the-token-file), or `chmod 600` it.

The check is offline: it runs `op --version` and reads the files.

## Updating the pin

Pick a 1Password CLI release at least two weeks old (`https://app-updates.agilebits.com/product_history/CLI2`). Download `op_linux_amd64`, `op_linux_arm64`, `op_darwin_amd64` and `op_darwin_arm64` `_v<version>.zip` from `https://cache.agilebits.com/dist/1P/op2/pkg/v<version>/`. Check each one's `op` with `gpg --verify op.sig op` against 1Password's code-signing key (fingerprint `3FEF 9748 469A DBE1 5DA7 CA80 AC2D 6274 2012 EA22`). Then put the version and the four zips' sha256 sums in `lib/agent-secrets.txt` together, and run `dotfiles apply`.

## Turning it off

Remove the `[agentSecrets]` table. The next apply takes the guard hook and deny rules back out of `~/.claude/settings.json` and `~/.codex/hooks.json`, exactly what it merged, and stops managing the rest. The files stay. To remove them, delete `~/.local/share/agent-secrets`, `~/.local/bin/agent-secret`, `~/.local/bin/agent-secret-run`, `~/.local/libexec/agent-secrets`, `~/.claude/hooks/op-guard.sh`, `~/.codex/rules/agent-secrets.rules` and `~/.config/agent-secrets` (the token file is in that folder, unless `tokenFile` moved it).
