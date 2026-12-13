#!/bin/sh
# Restarts per-user Rex servers that still run a binary apt has replaced. The
# Rex package leaves them running on purpose, because a restart ends their
# sessions. `rex server stop --if-idle` stops a server only when it has no
# sessions and no connected clients; the login server starts the new version
# on the next connection. Run hourly by rex-restart-idle.timer.
set -u

for pid in $(pgrep -x rex); do
	readlink "/proc/$pid/exe" | grep -q '(deleted)' || continue
	# Only `rex server run ...` itself: login-server processes pass that
	# command along further down their own arguments.
	[ "$(tr '\0' '\n' < "/proc/$pid/cmdline" | sed -n '2,3p' | tr '\n' ' ')" = "server run " ] || continue
	uid=$(awk '/^Uid:/ { print $2 }' "/proc/$pid/status")
	user=$(id -nu "$uid")
	if why=$(runuser -u "$user" -- env XDG_RUNTIME_DIR="/run/user/$uid" rex server stop --if-idle 2>&1); then
		logger -t rex-restart-idle "stopped the idle rex server of $user (pid $pid)"
	else
		logger -t rex-restart-idle "kept the rex server of $user (pid $pid): $why"
	fi
done
