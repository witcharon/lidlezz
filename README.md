<p align="center">
  <img src="Assets/readme-banner.png" alt="Lidlezz: close the lid, keep it running" width="100%">
</p>

<h1 align="center">Lidlezz keeps your MacBook awake with the lid closed while your AI agent works</h1>

<p align="center">
  A free Mac menu bar app for Claude Code, Codex, Cursor and other coding agents.<br>
  Close the lid and the job carries on. When it's done, or the Mac gets too hot, it sleeps.
</p>

<p align="center">
  <a href="https://github.com/witcharon/lidlezz/releases/latest/download/Lidlezz.dmg"><img src="https://img.shields.io/badge/Download_for_macOS-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
  <a href="https://lidlezz.app/#donate"><img src="https://img.shields.io/badge/Donate-0a84ff?style=for-the-badge&logo=stripe&logoColor=white" alt="Donate"></a>
  <a href="https://lidlezz.app"><img src="https://img.shields.io/badge/lidlezz.app-f7f7f7?style=for-the-badge&logoColor=121212" alt="Website"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/github/v/release/witcharon/lidlezz?style=flat-square&color=121212&label=release" alt="Latest release">
  <img src="https://img.shields.io/badge/license-MIT-121212?style=flat-square" alt="MIT license">
  <img src="https://img.shields.io/badge/Apple_Silicon-macOS_14+-121212?style=flat-square" alt="Apple Silicon, macOS 14+">
</p>

---

<p align="center">
  <img src="Assets/readme-panel.png" alt="The Lidlezz menu bar panel: live temperature, battery and agent sessions, a 24-hour battery chart with recent runs, and the settings" width="100%">
</p>

## Install

With Homebrew:

```sh
brew trust witcharon/tap   # Homebrew asks you to trust third-party taps once
brew install --cask witcharon/tap/lidlezz
```

Or [download the notarized DMG](https://github.com/witcharon/lidlezz/releases/latest/download/Lidlezz.dmg). You need an Apple Silicon MacBook on macOS 14 or later.

On first launch Lidlezz asks for one approval in System Settings and connects to the agents it finds on your Mac. After that, start a task and close the lid.

## Why a closed MacBook stops your agent

macOS has two kinds of sleep. Idle sleep comes after a few quiet minutes, and `caffeinate` can hold it off. Lid sleep comes the moment you shut the lid, and `caffeinate` can't touch it. Your Claude Code session freezes halfway through a tool call and waits until you open the Mac again.

| | Stays awake with the lid closed | Sleeps again by itself | Watches heat and battery |
|---|---|---|---|
| `caffeinate` | No | When its command ends | No |
| `sudo pmset disablesleep 1` | Yes | No, until you set it back to 0 | No |
| macOS clamshell mode | With a charger and an external display | When you unplug them | macOS defaults |
| **Lidlezz** | Yes, on battery too | When the agent finishes | Every 3 seconds |

Lidlezz uses `pmset disablesleep` as well. It sets the switch when an agent starts working and clears it afterwards, so a forgotten Mac doesn't drain itself in your bag.

## What it does

- **Follows the agent.** Hooks report when a session starts, works, waits for a usage limit or finishes. Sleep is held off only while there is work.
- **Waits for your next prompt.** You decide how long the Mac stays up after the last job, from 3 minutes to 2 hours (10 minutes by default). "Allow now" in the panel ends the wait early.
- **Slows down in the bag.** On battery with the lid closed, the agent's processes move to the efficiency cores, Low Power Mode turns on, and Time Machine and Photos analysis pause. Open the lid or plug in and everything is back to normal.
- **Lets go before it hurts.** You get a warning at 85°. At 95°, or at the battery level you pick (15% by default), Lidlezz puts a closed Mac to sleep. Next time you open it, the `claude --resume` command is waiting.
- **Keeps a history.** The panel charts the last 24 hours of battery and lists recent runs with their length, peak temperature and battery use.
- **Has a manual switch.** "Keep awake for 2 hours" covers tools that can't report their own work.
- **Rejoins your hotspot.** If the Mac loses its network mid-run, Lidlezz can join a saved network you picked. This is off until you choose one.

## Supported coding agents

Lidlezz connects to these on first launch. Each writer only touches its own entries in the agent's config, so your other hooks stay as they are.

| Agent | Coverage | Written to |
|---|---|---|
| Claude Code | Full. Start, tool calls, finish, usage-limit waits | `~/.claude/settings.json` |
| Cursor | Full. sessionStart, beforeSubmitPrompt, preToolUse, stop, sessionEnd | `~/.cursor/hooks.json` |
| Antigravity | Full. PreToolUse, Stop | `~/.gemini/config/hooks.json` |
| opencode | Full. tool.execute.before, session.idle | `~/.config/opencode/plugin(s)/lidlezz.js` |
| Hermes Agent | Full. pre_llm_call, pre_tool_call, on_session_end | `hooks:` in `~/.hermes/config.yaml` |
| Codex CLI | Partial. Only reports that a turn finished | `notify` in `~/.codex/config.toml` |
| Claude for Mac (Cowork) | None. Use the manual switch | — |

<details>
<summary>Notes on Codex and desktop apps</summary>

- **Codex has a single event**, `agent-turn-complete`. The hook never says a turn started, but the process does: while a turn runs, Codex spawns child processes for the tools it calls, and none while it waits on you. So it counts as working while those children exist, and idle once the hook reports the turn ended. Later turns in an interactive session are covered the same way.
- **Codex allows only one notify command.** If you already have one, Lidlezz does not remove it: it installs `~/.codex/lidlezz-notify.sh`, which tells Lidlezz first and then runs your old command. The old command is kept in the script on a `# lidlezz-previous:` line and restored by `lidlezz hooks uninstall codex`.
- **Desktop apps stay open all day**, so having one open does not count as work. Only its hooks do.

</details>

## Command line

The CLI ships inside the app:

```sh
lidlezz                 # keep the Mac awake from the terminal until Ctrl-C
lidlezz status          # temperature, battery, lid, sessions
lidlezz sensors         # every temperature sensor
lidlezz history         # recent runs: length, battery used, peak temperature
lidlezz log             # what Lidlezz did and why
lidlezz report          # everything a bug report needs, without your prompts
lidlezz agents          # which agents are installed and connected
lidlezz hooks install   # connect every agent found (uninstall / status)
lidlezz helper install  # install the helper daemon (status)
lidlezz battery 20      # battery level where sleep is always allowed (5-50)
lidlezz idle 120        # minutes to wait for the next prompt (3-120)
```

To type it short:

```sh
ln -s /Applications/Lidlezz.app/Contents/MacOS/lidlezz ~/.local/bin/lidlezz
```

## Questions

### How do I keep Claude Code running when I close my MacBook?

Install Lidlezz, approve its helper once, and work as usual. It notices when Claude Code starts a task and keeps the Mac awake with the lid closed until the task ends. Cursor, Codex CLI, opencode, Antigravity and Hermes Agent work the same way.

### Does it work on battery, without an external display?

Yes, that is the case it was built for. With an external display attached, Lidlezz skips the throttling and only watches heat and battery.

### Can my Mac overheat in a bag?

A bag traps heat, so Lidlezz reads the chip's temperature every three seconds. It moves the work to the efficiency cores as soon as the lid closes on battery, and puts the Mac to sleep at 95°. A fanless MacBook Air gets there sooner than a MacBook Pro.

### Why does it need an administrator's approval?

Staying awake with the lid closed takes `pmset disablesleep`, and that needs root. A small helper inside the app runs it (`SMAppService`). macOS asks you to allow it under System Settings › General › Login Items › Allow in the Background. The helper only answers the Lidlezz app signed by the same team, and only runs `pmset` and `tmutil`.

### What does it record, and does any of it leave my Mac?

Nothing leaves your Mac except a check for new versions. In `~/Library/Application Support/Lidlezz` you'll find `lidlezz.log` (what it did and why), `battery.jsonl` (two weeks of battery samples) and `runs.jsonl` (every run). Prompts are never written to any of the three. Live sessions keep the first 80 characters of a prompt so the panel can show them, and delete them with the session.

### Which Macs are supported?

MacBook Air and MacBook Pro with Apple Silicon, on macOS 14 Sonoma or later. The [full list of models](docs/SUPPORTED-MACS.md) says which ones have been tested.

## Build from source

Requires Xcode command line tools (Swift 5.10+).

```sh
git clone https://github.com/witcharon/lidlezz.git && cd lidlezz
./scripts/install.sh   # builds, installs /Applications/Lidlezz.app, wires the hooks, opens it
```

`./scripts/bundle.sh` only builds `dist/Lidlezz.app`. It signs with the first "Developer ID Application" or "Apple Development" certificate in your keychain; pick one with `SIGN_IDENTITY`. The helper needs a real signature (not ad hoc) to accept the app's calls, so build with a certificate of your own.

| Folder | What lives there |
|---|---|
| `Sources/LidlezzCore` | Guard policy, sensors, power, hooks, settings, log and history |
| `Sources/LidlezzApp` | Menu bar app (SwiftUI) and Sparkle updates |
| `Sources/LidlezzHelper` | Root daemon that runs `pmset` / `tmutil` |
| `Sources/lidlezz` | Command line tool |

Maintainers: the release flow is in [RELEASING.md](RELEASING.md).

## Contributing

Issues and pull requests are welcome. For a bug, attach the output of `lidlezz report` (also in the panel's ••• menu as "Copy bug report"). Run `swift test` before you open a pull request, and keep changes small: Lidlezz has very few settings on purpose.

If Lidlezz saved you a night of babysitting a laptop, you can [support its development](https://lidlezz.app/#donate) or leave a star so others find it.

## License

[MIT](LICENSE)
