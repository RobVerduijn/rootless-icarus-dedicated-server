#!/usr/bin/env bash
# Install a systemd user timer that restarts the Icarus server every day.
#
# Run on the container host, as the user that runs the rootless container
# (not as root). A restart also installs the latest game version when the
# entrypoint runs SteamCMD at that start (STEAMCMD_UPDATE in the unit file:
# every start, or only on the days it names, such as Fri). The restart also
# starts a server that was stopped on purpose, and revives one in the failed
# state.
# A restart missed while the host was off is not caught up: a boot starts
# the server (and SteamCMD) anyway.
#
# A stop of the server does not save the game (SIGINT ends it within seconds),
# so the restart first waits for the next autosave: the line
# "RecordToProspectSaveState complete" in the unit's journal. It waits at
# most AUTOSAVE_WAIT_MINUTES (the save interval GAMESAVEFREQUENCY plus a
# margin); without a running prospect there is presumably no autosave, and it restarts
# after the wait.
#
# Settings (environment variables, defaults in brackets):
#   RESTART_TIME          time of day for the restart, systemd OnCalendar syntax [04:00]
#   ICARUS_SERVICE        the server's user unit                                [icarus.service]
#   AUTOSAVE_WAIT_MINUTES longest wait for an autosave, whole minutes, 1 or more [7]
#
# Example, from this directory:
#   RESTART_TIME=05:30 ./install-daily-restart.sh
set -euo pipefail

RESTART_TIME="${RESTART_TIME:-04:00}"
ICARUS_SERVICE="${ICARUS_SERVICE:-icarus.service}"
AUTOSAVE_WAIT_MINUTES="${AUTOSAVE_WAIT_MINUTES:-7}"
UNITDIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
NAME="icarus-daily-restart"

if [ "$(id -u)" -eq 0 ]; then
  echo "ERROR: run this as the user that runs the container, not as root." >&2
  exit 1
fi

if ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "ERROR: no systemd user session. Log in as this account, or from an" >&2
  echo "administrator account use: sudo machinectl shell <user>@ (see README.md)." >&2
  exit 1
fi

me=$(id -un)
if [ "$(loginctl show-user "$me" -p Linger --value 2>/dev/null)" != "yes" ]; then
  echo "WARNING: linger is off for $me: the timer only runs while you are" >&2
  echo "logged in. Enable it as root: loginctl enable-linger $me" >&2
fi

case "$AUTOSAVE_WAIT_MINUTES" in
  ''|*[!0-9]*|0*)
    echo "ERROR: AUTOSAVE_WAIT_MINUTES must be a whole number of minutes, 1 or more." >&2
    exit 1 ;;
esac

mkdir -p "$UNITDIR"

cat > "$UNITDIR/$NAME.service" <<EOF
[Unit]
Description=Restart the Icarus server (daily; installs updates on the days STEAMCMD_UPDATE allows)

[Service]
Type=oneshot
# A unit that hit its start limit refuses a restart until reset-failed.
ExecStartPre=-/usr/bin/systemctl --user reset-failed ${ICARUS_SERVICE}
# Wait for the next autosave, at most ${AUTOSAVE_WAIT_MINUTES} minutes; the leading - keeps a
# timeout from stopping the restart. journalctl is left running when grep
# has its line; systemd ends it with this unit.
ExecStartPre=-/usr/bin/timeout ${AUTOSAVE_WAIT_MINUTES}m /usr/bin/bash -c 'grep -q -m1 "RecordToProspectSaveState complete" < <(exec /usr/bin/journalctl --user -u ${ICARUS_SERVICE} -f -n0 -o cat -a)'
ExecStart=/usr/bin/systemctl --user restart ${ICARUS_SERVICE}
EOF

cat > "$UNITDIR/$NAME.timer" <<EOF
[Unit]
Description=Daily Icarus restart at ${RESTART_TIME}

[Timer]
OnCalendar=*-*-* ${RESTART_TIME}

[Install]
WantedBy=timers.target
EOF

systemctl --user daemon-reload
systemd-analyze --user verify "$UNITDIR/$NAME.service" "$UNITDIR/$NAME.timer"
systemctl --user enable "$NAME.timer"
# restart, not start: a re-run with another RESTART_TIME takes effect now
systemctl --user restart "$NAME.timer"
systemctl --user list-timers "$NAME.timer"
