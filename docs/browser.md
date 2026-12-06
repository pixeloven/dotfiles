# Browser-automation tool set

The `browser-automation` tool set (named `browser` before the sets were grouped by job; a config that still says `browser` keeps working) gives agents a browser of their own. It is one tool, `agent-browser`: the pinned chrome-devtools-axi, chrome-devtools-mcp, Playwright CLI and Chrome for Testing below, installed together because they work as one lane. It is off by default; `dotfiles toolsets on browser-automation` turns it on, or tick it at `chezmoi init`.

One exception: a machine whose chezmoi config still has the legacy `opsTools = true` and no `toolsets` key gets every set, browser-automation included, so its next `chezmoi apply` downloads Chrome for Testing and runs the npm install. Set an explicit `toolsets` list (or run `dotfiles toolsets off browser-automation`) to leave it out.

By default every agent gets the **agent lane**: a pinned Chrome for Testing with its own profile, launched headless by chrome-devtools-axi. It never touches the Chrome you browse with. Your own Chrome, with all its sign-ins, is a separate lane that an agent reaches only by asking for it in a command, and only on a machine whose settings allow it.

## What it installs

`chezmoi apply` runs `lib/agent-browser.sh ensure` while the set is on. It installs what is missing or not at its pin, and nothing else:

| What | Pinned in | Where |
|---|---|---|
| chrome-devtools-axi 0.1.46, chrome-devtools-mcp 1.13.0 and Playwright CLI (`@playwright/cli`) 0.1.25, with every dependency at the version and integrity hash in the lockfile. `npm ci --ignore-scripts`, so no package runs an install script | `lib/agent-browser/package.json` and `package-lock.json` | `~/.local/share/agent-browser/npm` |
| Chrome for Testing 158.0.8127.36 for this platform (Linux x86_64 or arm64, macOS arm64 or x86_64), from Google's official download. The zip is kept only if its sha256 matches the pin | `lib/agent-browser.txt` | `~/.local/share/agent-browser/chrome/<version>`, with `chrome/current` pointing at it |
| The agent profile, mode 700. It starts signed out | | `~/.local/share/agent-browser/profile` |
| `chrome-devtools-axi` and `playwright-cli` links to the pinned copies, where nothing else has those names | | `~/.local/bin` |
| `agent-browser`, the lane helper, and its settings file | `home/dot_local/bin/executable_agent-browser` | `~/.local/bin/agent-browser`, `~/.config/agent-browser/settings` |

It needs Node and npm (fnm, RUNBOOK section 1). With `installTarget = "distrobox"` it installs in the box only, like the Brewfile. `AGENT_BROWSER_HOME` moves `~/.local/share/agent-browser`.

Every pin was at least two weeks old when it was chosen. Google publishes no sha256 for Chrome for Testing, so each sum in `lib/agent-browser.txt` comes from a download whose MD5 matched the `x-goog-hash` that Google's storage served with it.

## The agent lane

`dotfiles.zsh` makes the agent lane the default for any chrome-devtools-axi command, once the install is in place. A value you already set wins.

| Variable | Default |
|---|---|
| `CHROME_DEVTOOLS_AXI_EXECUTABLE_PATH` | the pinned Chrome for Testing |
| `CHROME_DEVTOOLS_AXI_USER_DATA_DIR` | the agent profile |
| `CHROME_DEVTOOLS_AXI_MCP_PATH` | the pinned chrome-devtools-mcp, instead of `npx chrome-devtools-mcp@latest` at every bridge start |
| `CHROME_DEVTOOLS_AXI_IDLE_TIMEOUT_MS` | `1800000`: a bridge with no command for 30 minutes stops itself, with its browser |
| `CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS` | `1`: chrome-devtools-mcp sends no usage statistics |
| `PLAYWRIGHT_MCP_BROWSER`, `PLAYWRIGHT_MCP_EXECUTABLE_PATH` | `chromium` on the pinned Chrome for Testing, so Playwright CLI never picks the installed Chrome |

The browser runs headless unless `CHROME_DEVTOOLS_AXI_HEADED=1`, so you can watch it when you want to. chrome-devtools-axi always launches it with `--use-mock-keychain --password-store=basic`, so it never touches your OS keychain.

`agent-browser <command>` runs a chrome-devtools-axi command in the agent lane whatever the shell has set: `agent-browser open https://example.com`, `agent-browser snapshot`, `agent-browser stop`. Use it from scripts, cron jobs and any shell that doesn't load `dotfiles.zsh`. `agent-browser env` prints the lane's variables as `export` lines. `agent-browser exec -- <command>` runs any command (a project's test runner, a script) with the agent lane's environment, for unattended jobs and shells that don't load `dotfiles.zsh`; like `agent-browser <command>`, it refuses a session whose bridge is attached to a running browser.

**Sessions.** The default session uses the agent profile, so its sign-ins stay between runs. One profile serves one browser at a time, so a named session (`CHROME_DEVTOOLS_AXI_SESSION=<name> agent-browser ...`) gets a throwaway profile instead. Give each unattended agent or task its own session name, so concurrent agents never share a bridge. A plain `chrome-devtools-axi` command with a named session still gets the agent profile from `dotfiles.zsh`, and fails while the default session's browser has it open; use `agent-browser` for named sessions.

**Signing the agent profile in.** It starts signed out. When a task needs an account, sign the profile in to a dedicated, low-privilege account made for agents, never your own: run `CHROME_DEVTOOLS_AXI_HEADED=1 agent-browser open <the site>`, sign in in the window, then `agent-browser stop`. The sign-in stays in the profile. Which accounts it holds is your choice per machine and is never committed.

## Playwright CLI

`agent-browser playwright <command>` runs the pinned Playwright CLI in the agent lane, for writing and debugging tests: `codegen`, tracing, video, storage-state files. It launches Chromium on the pinned Chrome for Testing, with an in-memory profile unless you pass `--persistent`. It never attaches to a running browser: `attach`, `--cdp`, `--endpoint` and `--extension` are refused, as is a `--profile` that names one of your Chrome profiles, or a `.playwright/cli.config.json` (in the project or in your home folder) that sets `cdpEndpoint`, `remoteEndpoint` or `extension`. A plain `playwright-cli` command gets the same browser from `dotfiles.zsh`, but none of those checks.

Install its agent skill per project, where you write tests: `playwright-cli install --skills`. Playwright Test itself (`@playwright/test`) stays a project dependency.

### Playwright MCP, per project or per session

Playwright MCP is never configured globally: it loads its tool schemas (about 5k tokens) into every session whether a browser is used or not. Turn it on where it earns that:

- **Per project:** add it to the project's `.mcp.json`, pinned and on the agent lane's browser:

  ```json
  {
    "mcpServers": {
      "playwright": {
        "command": "npx",
        "args": ["-y", "@playwright/mcp@<version>", "--browser", "chromium", "--headless", "--isolated"]
      }
    }
  }
  ```

  Started from a shell that loaded `dotfiles.zsh`, it inherits `PLAYWRIGHT_MCP_EXECUTABLE_PATH` and so launches the pinned Chrome for Testing. Pick a version at least two weeks old.
- **Per session:** keep that JSON in a file outside the project and start Claude Code with it: `claude --mcp-config <file>`. For one Codex run, pass the server as config overrides: `codex -c 'mcp_servers.playwright.command="npx"' -c 'mcp_servers.playwright.args=["-y","@playwright/mcp@<version>","--browser","chromium","--headless","--isolated"]'`.

Never give it `--extension` or `--cdp-endpoint` pointing at your own Chrome.

## Your own Chrome

`agent-browser personal <command>` attaches chrome-devtools-axi to the Chrome you use, with every tab and sign-in in it. It is for attended work that needs your accounts, with you watching. Agents should use it only when you ask. `agent-browser exec --personal -- <command>` is the same explicit, per-command opt-in for any other command: it runs that command with the personal lane's environment, under the same permission and in the same `personal` session.

- **Off by default.** It works only where the machine's settings file has `[browser] personalChrome = true` ([settings](settings.md)). Anywhere else it (and `exec --personal`) exits with status 3 and says so. The settings file is written per machine by you or a tool you use (such as a private dotfiles repo), never by this repo, and `chezmoi apply` copies the value to `~/.config/agent-browser/settings`.
- **Turn remote debugging on** in that Chrome at `chrome://inspect/#remote-debugging`. Chrome asks you to allow each new connection, and shows a banner while one is open.
- **Its own session.** It always runs in the session named `personal`. The default session, which the SessionStart hook shows, never points at your Chrome. `CHROME_DEVTOOLS_AXI_SESSION=personal agent-browser stop` ends it; the idle timeout ends it after 30 minutes anyway.
- **macOS:** it uses chrome-devtools-axi's auto-connect.
- **Linux:** it reads the `ws://` endpoint from Chrome's `DevToolsActivePort` file: the native profile (`~/.config/google-chrome`, or under `CHROME_CONFIG_HOME` or `XDG_CONFIG_HOME`) or the Flatpak's (`~/.var/app/com.google.Chrome/config/google-chrome`), whichever has a Chrome listening. Auto-connect can't find the Flatpak's profile, and the endpoint changes at every Chrome restart, so it is read again at each command. `AGENT_BROWSER_CHROME_DIR` names another profile folder, such as a beta channel's. The Flatpak can read files only from your Downloads, Documents and media folders, so an `upload` from elsewhere needs the file copied there first.

This is a guard rail for defaults, not a sandbox. Anything running as you can reach a Chrome that has remote debugging on.

## The SessionStart hook

Claude Code and Codex get a managed SessionStart hook, `agent-browser hook`, from `lib/claude-hooks.fragment.json` and `lib/codex-hooks.fragment.json`. It prints chrome-devtools-axi's home view for the agent lane: the page the agent browser has open, or that none is running. When the session's bridge is attached to a running browser (one started by hand with `CHROME_DEVTOOLS_AXI_BROWSER_URL` or auto-connect, say), it prints one line saying so, and no page. On a machine without the set it does nothing.

`chrome-devtools-axi setup hooks` installs a bare `chrome-devtools-axi` hook instead, which shows whatever the default session points at. With the set on, `chezmoi apply` removes that hook from `~/.claude/settings.json` and `~/.codex/hooks.json` (backing each file up first), and `agent-browser setup` refuses to add it back. Don't run `setup hooks` or `update` with the pinned chrome-devtools-axi.

The agent lane also refuses a command on a session whose bridge is attached to a running browser, and says how to stop it.

## Check and status

- `agent-browser status`: the pinned versions, Chrome for Testing's path, whether this machine allows your own Chrome, what the current session's bridge drives, and which `chrome-devtools-axi` is first on your `PATH`.
- `dotfiles drift` (the SessionStart drift notice and `/codify`) reports, while the set is on: `browser-missing` (an install not at its pin; `dotfiles apply`), `browser-shadowed` (another `chrome-devtools-axi`, such as an `npm install -g` copy, ahead of the pinned one on `PATH`; `npm uninstall -g chrome-devtools-axi`) and `browser-hook` (the bare hook is back; `dotfiles apply`).

## Updating a pin

- **npm tools:** in `lib/agent-browser/`, set the exact versions in `package.json`, then `npm install --package-lock-only --ignore-scripts --before <a date two weeks ago>` so no dependency is newer than that either. Check that no package in the lockfile has `hasInstallScript`. Then `dotfiles apply`.
- **Chrome for Testing:** pick a Stable release at least two weeks old (`https://googlechromelabs.github.io/chrome-for-testing/`), download each platform's `chrome-<platform>.zip`, check its MD5 against the `x-goog-hash` header, and put the version and the four sha256 sums in `lib/agent-browser.txt`. The next apply installs it and removes the old version.

## Turning it off

`dotfiles toolsets off browser-automation` stops managing it: nothing is removed, and the hook keeps working. To remove it, delete `~/.local/share/agent-browser`, `~/.config/agent-browser` and `~/.local/bin/agent-browser`, plus the `chrome-devtools-axi` and `playwright-cli` links in `~/.local/bin`. The hook then does nothing.
