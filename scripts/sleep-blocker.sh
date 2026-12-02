#!/usr/bin/env bash
# Holds a sleep inhibitor for each Claude Code session while Claude is working.
#
#   sleep-blocker.sh acquire   (UserPromptSubmit, PreToolUse, PostToolUse, ...)
#   sleep-blocker.sh release   (Stop, StopFailure, Notification idle_prompt, SessionEnd, ...)
#   sleep-blocker.sh prompt    (PermissionRequest: release while waiting for the user)
#
# The hook input JSON arrives on stdin. The lock is a background `kde-inhibit` (on KDE)
# or `systemd-inhibit` (elsewhere) whose child is `tail --pid=<claude pid>`, so it also
# goes away by itself if Claude Code exits without running the release hook (crash,
# kill -9, closed terminal).
#
# Environment:
#   CLAUDE_SLEEP_BLOCKER_WHAT  if set, always use systemd-inhibit and inhibit this
#                              (systemd-inhibit default: sleep)

set -u

action=${1:-}
case "$action" in
acquire | release | prompt) ;;
*)
	echo "usage: $0 acquire|release|prompt" >&2
	# Not 2: Claude Code treats that as "block the tool call".
	exit 1
	;;
esac
input=$(cat)

json_field() {
	if command -v jq >/dev/null 2>&1; then
		jq -r --arg k "$1" '.[$k] // empty' <<<"$input"
	else
		sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" <<<"$input" | head -n1
	fi
}

session_id=$(json_field session_id)
session_id=${session_id//[^A-Za-z0-9_-]/}
[ -n "$session_id" ] || exit 0

if [ "$action" = prompt ]; then
	# No hook fires when a prompt is approved, only after the tool has finished. A shell
	# command can run for a long time, so keep the lock for those.
	case "$(json_field tool_name)" in
	Bash | PowerShell | Monitor) exit 0 ;;
	esac
	action=release
fi

state_dir="${XDG_RUNTIME_DIR:-/tmp/claude-sleep-blocker-$UID}/claude-sleep-blocker"
pid_file="$state_dir/$session_id.pid"

# Prints the inhibitor PID from a pid file if that process is still our inhibitor.
live_inhibitor() {
	local pid
	pid=$(cat "$1" 2>/dev/null) || return 1
	[[ $pid =~ ^[0-9]+$ ]] || return 1
	case "$(cat "/proc/$pid/comm" 2>/dev/null)" in
	systemd-inhibit | kde-inhibit) echo "$pid" ;;
	*) return 1 ;;
	esac
}

# Walks up from the hook process to the Claude Code process that runs it.
claude_pid() {
	local pid=$PPID
	while [ "$pid" -gt 1 ]; do
		if [ "$(cat "/proc/$pid/comm" 2>/dev/null)" = claude ]; then
			echo "$pid"
			return
		fi
		pid=$(awk '{print $4}' "/proc/$pid/stat" 2>/dev/null) || break
	done
	echo "$PPID"
}

# KDE's own inhibitor blocks automatic suspend, but not screen locking or closing the lid.
use_kde() {
	[ -z "${CLAUDE_SLEEP_BLOCKER_WHAT:-}" ] &&
		command -v kde-inhibit >/dev/null 2>&1 &&
		busctl --user status org.kde.Solid.PowerManagement >/dev/null 2>&1
}

mkdir -p "$state_dir" || exit 0
# Parallel tool calls run hooks at the same time.
exec 9>"$state_dir/lock"
flock -w 5 9 || exit 0

case "$action" in
acquire)
	live_inhibitor "$pid_file" >/dev/null && exit 0

	# Drop pid files left behind by sessions that died without releasing.
	for f in "$state_dir"/*.pid; do
		[ -e "$f" ] && ! live_inhibitor "$f" >/dev/null && rm -f "$f"
	done

	if use_kde; then
		inhibit=(kde-inhibit --power)
	elif command -v systemd-inhibit >/dev/null 2>&1; then
		cwd=$(json_field cwd)
		inhibit=(systemd-inhibit
			--what="${CLAUDE_SLEEP_BLOCKER_WHAT:-sleep}"
			--who="Claude Code"
			--why="Claude is working in ${cwd:-$PWD} (session ${session_id:0:8})"
			--mode=block)
	else
		exit 0
	fi

	setsid "${inhibit[@]}" tail --pid="$(claude_pid)" -f /dev/null \
		</dev/null >/dev/null 2>&1 9>&- &
	echo $! >"$pid_file"

	# Keep the lock until the process has its final name, or the next hook starts a second one.
	for _ in {1..50}; do
		live_inhibitor "$pid_file" >/dev/null && break
		sleep 0.02
	done
	;;
release)
	if pid=$(live_inhibitor "$pid_file"); then
		# setsid made the inhibitor a group leader; this also stops its tail child.
		kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null
	fi
	rm -f "$pid_file"
	;;
esac
exit 0
