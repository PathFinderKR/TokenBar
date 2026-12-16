<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="TokenBar icon">
</p>

<h1 align="center">TokenBar</h1>

<p align="center">
  See how much of your Codex and Claude Code limits is left, right in the macOS menu bar.
</p>

<p align="center">
  <a href="https://github.com/PathFinderKR/TokenBar/releases/latest"><b>Download for macOS</b></a>
</p>

<p align="center">
  <img src="docs/preview.png" width="560" alt="TokenBar panel showing the 5-hour and weekly limits for ChatGPT and Claude">
  <br>
  <sub>Design preview with sample numbers</sub>
</p>

## Features

- **Two rings in the menu bar.** The outer green ring is ChatGPT (Codex) and the inner orange ring is Claude. Both show what is left of the weekly limit.
- **Details in one click.** See the 5-hour and weekly limits, and when each one resets.
- **Refreshes every 5 minutes**, and when your Mac wakes up.
- **Starts when you log in.**
- **Uses the sign-ins you already have.** TokenBar never reads or stores your tokens.

## Requirements

- macOS 14 or later, Apple silicon or Intel
- [Codex CLI](https://github.com/openai/codex), signed in with ChatGPT
- [Claude Code](https://code.claude.com/docs/en/overview), signed in with a Claude subscription

You can use TokenBar with only one of the two.

## Install

1. Download `TokenBar.dmg` from the [latest release](https://github.com/PathFinderKR/TokenBar/releases/latest).
2. Open it and drag **TokenBar** onto **Applications**.
3. Open TokenBar from Applications.

macOS blocks the first launch because the app isn't notarized by Apple. To allow it, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

To update, quit TokenBar and repeat these steps, replacing the old copy.

## Connect Claude Code

Codex needs no setup. Claude Code needs one line in its settings, which you add yourself:

1. Click the TokenBar icon, then **Copy setup** on the Claude card.
2. Open `~/.claude/settings.json` and paste the line inside the outer `{ }`. Separate it from other entries with a comma. If the file is otherwise empty, it looks like this:

   ```json
   {
     "statusLine": { "type": "command", "command": "'/Applications/TokenBar.app/Contents/MacOS/TokenBar' --claude-statusline" }
   }
   ```

3. Send a message in Claude Code in the terminal, then click refresh in TokenBar.

<details>
<summary><b>I already have a status line</b></summary>

Save this as a script, replace `your-existing-command` with your current command, and use the script as your `statusLine` command:

```sh
#!/bin/sh
input=$(cat)
printf '%s' "$input" | /Applications/TokenBar.app/Contents/MacOS/TokenBar --claude-statusline
printf '%s' "$input" | your-existing-command
```

</details>

## How it works

| | Source | When it changes |
|---|---|---|
| **ChatGPT** | [`codex app-server`](https://learn.chatgpt.com/docs/app-server), run on your Mac | Every 5 minutes |
| **Claude** | The usage data Claude Code passes to its [status line](https://code.claude.com/docs/en/statusline) | While you use Claude Code in the terminal |

Claude numbers don't change while Claude Code is idle, even if you use Claude elsewhere. When they are more than 5 minutes old, the card shows their age, such as `12m ago`.

TokenBar saves only the Claude percentages and reset times, in `~/.tokenbar`. It has no analytics and makes no network requests of its own. The Codex and Claude Code tools contact their own services.

## Troubleshooting

| Message | What to do |
|---|---|
| **Claude Code isn't connected yet** | Follow [Connect Claude Code](#connect-claude-code), then send a message in the terminal. |
| **Sign-in needs refreshing** | Click **Sign in**. The tool's own sign-in opens in Terminal. |
| **Codex CLI not found** or **Claude Code not found** | Install the tool, then quit and reopen TokenBar. |
| Another message on the ChatGPT card | Update Codex CLI and try again. |

For more detail, run this and include the output when you [open an issue](https://github.com/PathFinderKR/TokenBar/issues):

```sh
/Applications/TokenBar.app/Contents/MacOS/TokenBar --check
```

## Uninstall

1. Remove the `statusLine` entry you added to `~/.claude/settings.json`.
2. Quit TokenBar and move it from Applications to the Trash.
3. Delete the `~/.tokenbar` folder.

To keep the app but stop it opening at login, turn it off in **System Settings > General > Login Items**.

## Build from source

With Xcode 26 or later installed:

```sh
git clone https://github.com/PathFinderKR/TokenBar.git
cd TokenBar
scripts/build-dmg.sh
```

This creates `build/TokenBar.dmg`. GitHub Actions runs the same script on every push. To publish a version, create a release with a new tag such as `v1.0.1`; the DMG is attached when the build finishes.

## License

[MIT](LICENSE). TokenBar is an independent project and isn't affiliated with OpenAI or Anthropic.
