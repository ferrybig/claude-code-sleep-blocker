#!/usr/bin/env bash
# Holds a systemd-inhibit lock for each Claude Code session while Claude is working.
#
#   sleep-blocker.sh acquire   (UserPromptSubmit)
#   sleep-blocker.sh release   (Stop, StopFailure, Notification idle_prompt, SessionEnd)
#
# The hook input JSON arrives on stdin. The lock is a background `systemd-inhibit`
# whose child is `tail --pid=<claude pid>`, so it also goes away by itself if
# Claude Code exits without running the release hook (crash, kill -9, closed terminal).
#
# Environment:
#   CLAUDE_SLEEP_BLOCKER_WHAT  what to inhibit (default: sleep:idle)

set -u

action=${1:-}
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

state_dir="${XDG_RUNTIME_DIR:-/tmp/claude-sleep-blocker-$UID}/claude-sleep-blocker"
pid_file="$state_dir/$session_id.pid"

# Prints the inhibitor PID from a pid file if that process is still our systemd-inhibit.
live_inhibitor() {
	local pid
	pid=$(cat "$1" 2>/dev/null) || return 1
	[[ $pid =~ ^[0-9]+$ ]] || return 1
	[ "$(cat "/proc/$pid/comm" 2>/dev/null)" = systemd-inhibit ] || return 1
	echo "$pid"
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

case "$action" in
acquire)
	command -v systemd-inhibit >/dev/null 2>&1 || exit 0
	mkdir -p "$state_dir"
	live_inhibitor "$pid_file" >/dev/null && exit 0

	# Drop pid files left behind by sessions that died without releasing.
	for f in "$state_dir"/*.pid; do
		[ -e "$f" ] && ! live_inhibitor "$f" >/dev/null && rm -f "$f"
	done

	cwd=$(json_field cwd)
	setsid systemd-inhibit \
		--what="${CLAUDE_SLEEP_BLOCKER_WHAT:-sleep:idle}" \
		--who="Claude Code" \
		--why="Claude is working in ${cwd:-$PWD} (session ${session_id:0:8})" \
		--mode=block \
		tail --pid="$(claude_pid)" -f /dev/null \
		</dev/null >/dev/null 2>&1 &
	echo $! >"$pid_file"
	;;
release)
	if pid=$(live_inhibitor "$pid_file"); then
		# setsid made the inhibitor a group leader; this also stops its tail child.
		kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null
	fi
	rm -f "$pid_file"
	;;
*)
	echo "usage: $0 acquire|release" >&2
	exit 2
	;;
esac
exit 0
