# OpenClaw backup and restore drill

`dotfiles openclaw backup` makes a verified archive of an OpenClaw install, and `dotfiles openclaw restore-drill` proves the newest archive restores into a gateway that boots. Both are for any machine with the OpenClaw app ([OpenClaw](workstation-apps.md#openclaw)). They schedule nothing: run them yourself, or call them from your own timer, cron job or backup job. Nothing runs them at `dotfiles apply`.

## Scope

- **`dotfiles openclaw backup`** runs `openclaw backup create --verify --output <staging>` with `--json`, where `<staging>` is a private folder under `~/.local/state/openclaw-backup/scratch`. Only an archive the CLI reports as verified, that sits in the staging folder, and whose session count can be read, is moved into `~/.local/state/openclaw-backup/archives` (mode 700, outside `~/.openclaw`; the command refuses a folder inside it or reached through a link). On Bazzite it runs in the app's box, where the CLI and the gateway live. It takes a lock first, so a backup and a drill never overlap. It then:
  - keeps the newest 3 archives named `*-openclaw-backup.tar.gz`, and trims only after the new one is published and its receipt written. A failed run leaves nothing in `archives/`, never trims, and records the failure;
  - writes `backup-receipt.json` beside the archives: time, OpenClaw version, archive name, size, verify result and the session count read from the archive. It keeps the last attempt and the last good one. A receipt that cannot be written makes the backup fail;
  - tells OpenClaw the outcome with `openclaw backup record --status ok|failed --target dotfiles-archive`, so `openclaw status` and `openclaw doctor` see it. A failed `record` only warns.
- **`dotfiles openclaw restore-drill [--from <archive>]`** restores the newest staged archive, or the one named, into a fresh scratch folder under `~/.local/state/openclaw-backup/scratch`, never in place. Both the restore and the gateway run in `bwrap` with no network (the gateway gets loopback only) and none of your home, `/run` or live credentials; only a read-only allowlist of the system and the CLI's own runtime, and the scratch folder, are mounted. If `bwrap` is missing or cannot start a sandbox, the drill fails. It:
  1. runs `openclaw backup restore <archive> --target <scratch>/restored` under its own `OPENCLAW_STATE_DIR`, `OPENCLAW_CONFIG_PATH` and a scratch `HOME`. The archive's `manifest.json` names the restored state and config; their paths begin with the archive's root folder and must stay inside the restored tree.
  2. reads the session count from the restored agent database snapshots the manifest lists.
  3. boots a throwaway gateway on port 28789 (`OPENCLAW_DRILL_PORT` changes it; 18789 is refused) with `OPENCLAW_CONFIG_READONLY=1`, `OPENCLAW_SKIP_CHANNELS=1`, `OPENCLAW_SKIP_CRON=1` and `OPENCLAW_NO_AUTO_UPDATE=1`. Every step is bounded in time (`OPENCLAW_DRILL_READY_TIMEOUT`, `OPENCLAW_DRILL_RESTORE_TIMEOUT`), and an interrupt stops the sandbox and deletes the scratch folder.
  4. passes when `/readyz` answers, `openclaw config validate` passes, the restored agents equal the declared policy's agents when it declares any, and the session count equals the receipt's. The receipt counts only for the archive it describes (same name and size); for any other archive the count is read from that archive.
  5. deletes the scratch folder, only after a path guard accepts it as a folder this script made directly under the scratch root, then writes `drill-receipt.json` (the last drill and the last pass, each check's result). A receipt that cannot be written fails the drill.

The declared policy is the one `dotfiles openclaw check` reads: `policy.json` in the policy folder, the settings key `openclaw.policyDir` ([settings](settings.md#keys)), default `~/.config/dotfiles/openclaw`. Its `agents` object is keyed by agent id. No folder, or no agents declared: the agents check is skipped and says so. A folder with a missing or unreadable `policy.json` fails the drill.

Both commands exit 1 on a failure. They need `jq`, `tar`, `flock` and `sqlite3` (or `python3`); the drill also needs `bwrap`.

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
- `openclaw-restore-drill`: no passing drill yet, none in 35 days, or none since the OpenClaw version changed. Run `dotfiles openclaw restore-drill`. When the OpenClaw version, or the version recorded by the last drill, cannot be read, the row says so rather than assuming it is unchanged. On a Bazzite host outside the box, drift reads the version from the installed package and never starts the box.

## Activating a restore (stop, drill, move, doctor, start)

The drill restores nothing you use. To recover for real from an archive:

1. Drill it first: `dotfiles openclaw restore-drill --from <archive>`. Do not activate an archive that fails.
2. Stop the process that owns the gateway. On Bazzite there is no service: in the box, `pgrep -af 'openclaw.*gateway run'`, then end that process (a running gateway must not be replaced). On a machine that runs it as a service, stop the service that `openclaw gateway status` names.
3. Restore into a fresh folder: `~/.openclaw/bin/openclaw backup restore <archive> --target <fresh-folder>`. Under it, the archive's root folder holds `manifest.json` and `payload/`; the manifest's `assets` say which payload path is the state, config, credentials and workspaces, and where each was.
4. Move the live state aside, but leave the CLI runtime where it is: on Bazzite `~/.openclaw/bin` and `~/.openclaw/tools` are the app's runtime and the box's `doctor` needs them. Move every other entry of `~/.openclaw` into `~/.openclaw.old`, then move the restored state's entries into `~/.openclaw`, and likewise for agent folders and workspaces that live elsewhere. If the restore replaced the runtime or you removed it, reinstall it first: `/usr/lib/OpenClaw/install-cli.sh --runtime-only`.
5. Run `openclaw doctor` (with the temp variables from [OpenClaw](workstation-apps.md#openclaw) in the box), then `openclaw plugins update <id>` for each plugin and `openclaw skills list`.
6. Start the gateway: on Bazzite, `gio launch ~/.config/autostart/openclaw-gateway-ubuntu-dev.desktop` on the host. Review pending approvals and relink channels before resuming.

Delete `~/.openclaw.old` only once the restored install works.

## Environment

Test seams, for the Bats tests: `OPENCLAW_POLICY_DIR`, `OPENCLAW_BACKUP_STATE`, `OPENCLAW_BACKUP_CLI`, `OPENCLAW_BACKUP_BWRAP`, `OPENCLAW_BACKUP_CONTAINER_MARKER`, `OPENCLAW_BACKUP_TARGET`, `OPENCLAW_BACKUP_NOW`, `OPENCLAW_DRILL_PORT`, `OPENCLAW_DRILL_READY_TIMEOUT`.
