# sleep-blocker

A Claude Code plugin that keeps a Linux machine from sleeping while Claude is working on
a turn, and lets it sleep normally once Claude is idle again, even if the session stays open.

It holds one lock per session:

- **KDE Plasma:** `kde-inhibit --power`. It blocks automatic suspend. It is not a systemd
  lock, so screen locking and suspending by closing the lid are meant to keep working.
- **Elsewhere:** `systemd-inhibit --what=sleep --mode=block`.

| Hook                                             | Action                    |
| :----------------------------------------------- | :------------------------ |
| `UserPromptSubmit`                               | acquire (no-op if held)   |
| `PreToolUse`, `PostToolUse`, `PostToolUseFailure` | acquire (no-op if held)   |
| `PermissionRequest`, except for shell commands   | release                   |
| `Elicitation` / `ElicitationResult`              | release / acquire         |
| `Stop`, `StopFailure`                            | release                   |
| `Notification` (`idle_prompt`)                   | release                   |
| `SessionEnd`                                     | release                   |

This releases the lock while Claude waits for you to approve a plan or answer a question.

The inhibitor wraps `tail --pid=<claude pid>`, so the lock also goes away by itself if
Claude Code dies without running its hooks.

Check what is being held on KDE (a new lock shows up after a few seconds, listed as
"Running Script"):

```sh
busctl --user call org.kde.Solid.PowerManagement /org/kde/Solid/PowerManagement/PolicyAgent \
  org.kde.Solid.PowerManagement.PolicyAgent ListInhibitions
```

Elsewhere:

```sh
systemd-inhibit --list
```

## Install

```sh
claude plugin marketplace add ferrybig/claude-code-sleep-blocker
claude plugin install sleep-blocker@ferrybig-sleep-blocker
```

Or try it for one session from a clone:

```sh
git clone https://github.com/ferrybig/claude-code-sleep-blocker.git
claude --plugin-dir ./claude-code-sleep-blocker
```

## Configuration

Setting `CLAUDE_SLEEP_BLOCKER_WHAT` makes the plugin use `systemd-inhibit` with that value,
on KDE too. Set it to `sleep:handle-lid-switch` to also stop logind from suspending on lid
close.

## Limitations

- Outside KDE, closing the lid may not suspend while the lock is held. logind ignores it for
  the lid by default (`LidSwitchIgnoreInhibited=yes`), but a desktop power manager that
  handles the lid itself can be refused.
- A turn that is still running pauses when the laptop suspends.
- A permission prompt for a shell command keeps the lock: no hook fires when you approve it,
  so releasing would leave the command unprotected while it runs.
- `Stop` doesn't fire when you interrupt Claude with Esc. The lock is then released by the
  `idle_prompt` notification, about a minute later.
- Once a turn ends, the lock is released even if a background shell task Claude
  started is still running.

## Authorship and license

This plugin was mostly written by Claude, Anthropic's AI model. It is released under the
[MIT License](LICENSE).
