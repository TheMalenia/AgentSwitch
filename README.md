![AgentSwitch menu bar preview with sample Personal and Work profiles, usage limits and Gemini model selection](assets/agentswitch.png)

A macOS menu bar app for switching ChatGPT accounts in Codex, checking remaining usage, and choosing a Gemini model for optional second opinions.

Keep work and personal projects separate, or use one local project library across accounts. AgentSwitch shows the active profile and remaining limits in the menu bar, so you can check your budget before starting a long task.

**Independent project.** AgentSwitch uses local desktop configuration and file-based login storage. Changes to Codex or Antigravity can affect compatibility.

## Build and run

Tested on Apple Silicon with macOS 26, Swift 6.2 and Homebrew under `/opt/homebrew`. Install Xcode or the Command Line Tools and the ChatGPT desktop app with Codex. The usage display needs the Codex CLI. Python 3 is used by the Gemini helper and tests.

```sh
brew install --cask codex
brew install python
bash build.sh
open AgentSwitch.app
```

The build produces a locally signed menu bar app. Look for **Default** in the menu bar. There is no main window.

## Add an account

1. Choose **Add profile** and give the account a name.
2. Sign in through the new desktop window. If interrupted, choose **Finish signing in** on that profile.
3. Choose a profile in the menu to open or focus it.

| Mode | Project history | What happens when you select a profile |
| --- | --- | --- |
| Separate profiles | Each profile has its own local library. | Opens or focuses its own desktop instance. The Dock keeps the default login. |
| Shared history | Profiles use the default local library. Existing private libraries stay separate. | Quits and reopens ChatGPT after confirmation. The selection also applies to the Dock and Codex clients using the default home. |

**Before enabling shared history**, save work and close Codex CLI and IDE sessions. Shared mode requires private, regular file-based logins. It exchanges local login files and records the switch for recovery. A shared conversation can send prior messages and project context to the newly selected account. Only share a library between accounts allowed to see the same material. Cloud histories stay separate.

To stop sharing, switch back to **Default** first, then turn off **Share local history and Dock login**. Return to Default before signing out or uninstalling.

## Read the limits

The menu shows the percentage **remaining** for each reported window. For example, `5h 73% · 7d 96% left` means 73% of the five-hour allowance and 96% of the weekly allowance remain. ChatGPT checks run about every five minutes. Gemini checks run every minute while AgentSwitch is open. Refresh buttons request an immediate update.

## Optional Gemini integration

Install the Antigravity CLI, sign in with Google and register the bundled MCP tool from the project directory.

```sh
brew install --cask antigravity-cli
agy login
codex mcp add antigravity-gemini -- /opt/homebrew/bin/python3 "$PWD/gemini_tool.py"
```

Restart Codex. Select a model under **Ask Gemini** and try “Ask Gemini for a second opinion on this function.” Naming a specific supported model overrides the menu preference. The tool uses the current Antigravity account. GPT stays the primary Codex model.

The tool sends the supplied prompt to Google. Review what you include before sharing code or private information. Keep the script at the registered path or register it again after moving the project. Remove the integration with `codex mcp remove antigravity-gemini`.

## Local data and recovery

- The default Codex home is `~/.codex`. Additional profiles, the selection record and Gemini preference use `~/Library/Application Support/MultiCodex/`. The legacy folder name preserves existing installations.
- Profile labels are stored in macOS preferences. Removing a profile from the list leaves its files on disk.
- If a switch is interrupted, AgentSwitch checks the file layout on restart. If it cannot verify the selection, close other Codex clients and choose **Retry recovery**. Preserve the files and selection record if the warning persists.
- Never publish login files, profile folders, logs or screenshots containing account details. The Git allowlist excludes local files by default. Review staged changes before committing.

## Development

```sh
bash test.sh
```

Tests use temporary profiles and mocked Gemini responses. They cover switching, rollback, interruption recovery, quota formatting and model selection. To test typing in the native Add and Rename dialogs, run the following in a graphical macOS session.

```sh
swiftc -swift-version 6 Profiles.swift Shared.swift ProfileNameDialog.swift DialogChecks.swift -o "$TMPDIR/agentswitch-dialog-check"
"$TMPDIR/agentswitch-dialog-check"
```
