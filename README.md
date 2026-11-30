# sleep-blocker

A Claude Code plugin that keeps a Linux machine from sleeping while Claude is working on
a turn, and lets it sleep normally once Claude is idle again, even if the session stays open.

It holds a `systemd-inhibit --mode=block` lock per session:

| Hook                                | Action                    |
| :---------------------------------- | :------------------------ |
| `UserPromptSubmit`                  | acquire (no-op if held)   |
| `Stop`, `StopFailure`               | release                   |
| `Notification` (`idle_prompt`)      | release                   |
| `SessionEnd`                        | release                   |

The inhibitor wraps `tail --pid=<claude pid>`, so the lock also goes away by itself if
Claude Code dies without running its hooks.

Check what is being held with:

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

`CLAUDE_SLEEP_BLOCKER_WHAT` sets what is inhibited (default `sleep:idle`). Closing the
lid is meant to still suspend the laptop (logind's default `LidSwitchIgnoreInhibited=yes`),
though desktop power managers such as KDE's PowerDevil handle the lid themselves; set it to
`sleep:idle:handle-lid-switch` to block lid suspend too.

## Limitations

- `Stop` doesn't fire when you interrupt Claude with Esc. The lock is then released by the
  `idle_prompt` notification, about a minute later.
- Once a turn ends, the lock is released even if a background shell task Claude
  started is still running.

## Authorship and license

This plugin was mostly written by Claude, Anthropic's AI model. It is released under the
[MIT License](LICENSE).
