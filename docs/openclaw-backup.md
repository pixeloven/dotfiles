# OpenClaw backup and restore drill

`dotfiles openclaw backup` makes a verified archive of an OpenClaw install, and `dotfiles openclaw restore-drill` proves the newest archive restores into a gateway that boots. Both are for any machine with the OpenClaw app ([OpenClaw](workstation-apps.md#openclaw)). They schedule nothing: run them yourself, or call them from your own timer, cron job or backup job. Nothing runs them at `dotfiles apply`.

## Scope

- **`dotfiles openclaw backup`** runs `openclaw backup create --verify --output <archives>`, where `<archives>` is `~/.local/state/openclaw-backup/archives` (mode 700, outside `~/.openclaw`; the command refuses a folder inside it). On Bazzite it runs in the app's box, where the CLI and the gateway live. It then:
  - keeps the newest 3 archives, and trims only after a verified new one exists. A failed run deletes its partial archive and leaves the good ones;
  - writes `backup-receipt.json` beside the archives: time, OpenClaw version, archive name, size, verify result and the session count read from the archive (rows of `session_nodes` in each agent database snapshot inside it). It keeps the last attempt and the last good one;
  - tells OpenClaw the outcome with `openclaw backup record --status ok|failed --target dotfiles-archive`, so `openclaw status` and `openclaw doctor` see it. A failed `record` only warns.
- **`dotfiles openclaw restore-drill [--from <archive>]`** restores the newest staged archive, or the one named, into a fresh scratch folder under `~/.local/state/openclaw-backup/scratch`, never in place:
  1. `openclaw backup restore <archive> --target <scratch>/restored`, run under its own `OPENCLAW_STATE_DIR`, `OPENCLAW_CONFIG_PATH` and a scratch `HOME`, with a cleaned environment.
  2. Reads the session count from the restored databases.
  3. Boots a throwaway gateway in `bwrap` on port 28789 (`OPENCLAW_DRILL_PORT` changes it; 18789 is refused): scratch `HOME`, a network namespace with loopback only, nothing of your home but the CLI itself, and `OPENCLAW_CONFIG_READONLY=1`, `OPENCLAW_SKIP_CHANNELS=1`, `OPENCLAW_SKIP_CRON=1` and `OPENCLAW_NO_AUTO_UPDATE=1` set. It needs `bwrap` (bubblewrap) in the box.
  4. Passes when `/readyz` answers, `openclaw config validate` passes, the restored agents equal the declared policy's agents when one exists, and the session count equals the receipt's (for an archive the receipt doesn't describe, the count read from that archive).
  5. Deletes the scratch folder, only after a path guard accepts it as a folder this script made directly under the scratch root and marked, then writes `drill-receipt.json` (the last drill and the last pass, each check's result).

The declared policy is `~/.config/dotfiles/openclaw-policy.json` (`OPENCLAW_POLICY_FILE` overrides), with an `agents` list of ids or of objects with an `id`. With no file the agents check is skipped and says so.

Both commands exit 1 on a failure and take a lock, so a backup and a drill never overlap. They need `jq`, `tar` and `sqlite3` (or `python3`).

## What OpenClaw leaves out, and why

An archive is OpenClaw's own, made through SQLite's online backup, so it is safe while the gateway runs. It leaves out:

- **Plugin `node_modules` and the generated `plugin-skills/` index.** They are rebuilt: after restoring, run `openclaw plugins update <id>` and `openclaw skills list`.
- **Logs, npm caches and tools** (`~/.openclaw/npm`, `tools`, `logs`). They are downloads or output, not state.
- **Delivery and dedupe state after a restore point.** Restoring is time travel: messaging channels with ratchet state (WhatsApp) may need relinking, and pending approvals roll back.

dotfiles itself never copies a live `.sqlite`, `-wal` or `-shm` file. Backing up `~/.openclaw` with a file-level tool (rsync, a PBS file backup) copies those files while the gateway writes them, and the copy can be torn. Back up the archives folder instead and exclude `~/.openclaw`.

Archives hold credentials and session history. The archives folder is mode 700; encrypt whatever copies it leaves the machine in.

## Drift

`dotfiles drift` reports, once `~/.openclaw/openclaw.json` and the CLI exist:

- `openclaw-backup`: no verified archive yet, no verified archive in 36 hours, or the last attempt failed. Run `dotfiles openclaw backup`, and check whatever schedules it.
- `openclaw-restore-drill`: no passing drill yet, none in 35 days, or none since the OpenClaw version changed. Run `dotfiles openclaw restore-drill`.

## Activating a restore (stop, move, doctor, start)

The drill restores nothing you use. To recover for real from an archive:

1. Stop the gateway: end the `openclaw … gateway run` process (on Bazzite there is no service). A running gateway must not be replaced.
2. Restore into a fresh folder: `~/.openclaw/bin/openclaw backup restore <archive> --target <fresh-folder>`. The folder holds the archive's root, `manifest.json` and `payload/`; the manifest says which payload folder is the state, config, credentials and workspaces.
3. Move the live state aside (`mv ~/.openclaw ~/.openclaw.old`) and move the restored state into place at the path the manifest records, and likewise for agent folders and workspaces that live elsewhere.
4. Run `openclaw doctor` (with the temp variables from [OpenClaw](workstation-apps.md#openclaw) in the box), then `openclaw plugins update` for each plugin and `openclaw skills list`.
5. Start the gateway: on Bazzite, `gio launch ~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` on the host. Review pending approvals and relink channels before resuming.

Delete `~/.openclaw.old` only once the restored install works.

## Environment

Test seams, for the Bats tests: `OPENCLAW_BACKUP_STATE`, `OPENCLAW_BACKUP_CLI`, `OPENCLAW_BACKUP_BWRAP`, `OPENCLAW_BACKUP_CONTAINER_MARKER`, `OPENCLAW_BACKUP_TARGET`, `OPENCLAW_BACKUP_NOW`, `OPENCLAW_DRILL_PORT`, `OPENCLAW_DRILL_READY_TIMEOUT`.
