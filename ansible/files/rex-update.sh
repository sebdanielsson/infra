#!/bin/sh
# Keeps /usr/bin/rex at the newest build on a Rex release channel. OpenWrt has no
# Rex package, so this stands in for the apt repository the Debian hosts use.
#
# Like the Debian package, it never restarts a server that is in use, because a
# restart ends its sessions. It replaces the binary and restarts the server on a
# later run, once it has no sessions or clients. A reboot also picks it up.
#
# Usage: rex-update [--restart-only] [channel]   (default channel: snapshot)
#   --restart-only  skip the download; only restart an idle server that still
#                   runs a replaced binary. Cron runs this hourly and the full
#                   update daily, to limit writes to the SD card.
set -eu

restart_only=
if [ "${1:-}" = --restart-only ]; then
	restart_only=1
	shift
fi
channel=${1:-snapshot}
asset=rex-linux-arm64-musl.tar.gz
api="https://blob.superlogical.com/api/releases/rex/$channel"
bin=/usr/bin/rex
sock=unix:///var/run/rex/server.sock

log() { logger -t rex-update "$*"; echo "$*"; }

if [ -z "$restart_only" ]; then
	work=$(mktemp -d)
	trap 'rm -rf "$work"' EXIT

	curl -fsSL --max-time 60 -o "$work/release.json" "$api"
	latest=$(jsonfilter -i "$work/release.json" -e '@.version')
	url=$(jsonfilter -i "$work/release.json" -e "@.artifacts[@.filename='$asset'].downloadUrl")
	sha=$(jsonfilter -i "$work/release.json" -e "@.artifacts[@.filename='$asset'].sha256")
	[ -n "$latest" ] && [ -n "$url" ] && [ -n "$sha" ] || { log "no $asset on channel $channel"; exit 1; }

	installed=$("$bin" version 2>/dev/null | sed -n 's/^rex //p') || installed=
	if [ "$installed" != "$latest" ]; then
		curl -fsSL --max-time 300 -o "$work/rex.tar.gz" "$url"
		echo "$sha  $work/rex.tar.gz" | sha256sum -c -s || { log "checksum mismatch for $url"; exit 1; }
		tar -xzf "$work/rex.tar.gz" -C "$work" rex
		"$work/rex" version >/dev/null
		cp "$work/rex" "$bin.new"
		chmod 0755 "$bin.new"
		mv -f "$bin.new" "$bin"
		log "installed rex $latest (was ${installed:-none})"
	fi
fi

# The running server still uses the replaced file until it restarts. Ask procd
# for its PID, since other rex processes (clients) may be running too.
pid=$(ubus call service list '{"name":"rex"}' 2>/dev/null | jsonfilter -e '@.rex.instances.*.pid' 2>/dev/null | head -n 1) || pid=
if [ -n "$pid" ] && readlink "/proc/$pid/exe" | grep -q '(deleted)'; then
	# --if-idle stops only a server with no sessions and no connected clients,
	# and refuses clients that connect meanwhile. procd then starts the new one.
	if why=$(REX_SERVER=$sock "$bin" server stop --if-idle 2>&1); then
		/etc/init.d/rex start
		log "restarted the server on $("$bin" version | head -n 1)"
	else
		log "restart postponed: $why"
	fi
fi
