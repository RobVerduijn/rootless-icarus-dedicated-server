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
# so the restart first asks the server for its players (the Steam server
# query, A2S_INFO, on the query port of the quadlet, with python3, the same
# query as update-image.sh). With players, or without an answer, it waits for
# the next autosave: the line "RecordToProspectSaveState complete" in the
# unit's journal, at most AUTOSAVE_WAIT_MINUTES (the save interval
# GAMESAVEFREQUENCY plus a margin). Without players it restarts at once: about
# 30 s after the last player leaves, the server saves the prospect and returns
# to the lobby (measured in a server's journal, see REFERENCE.md, "How the
# daily restart works"), so only a restart within about 30 s of that can lose
# play since the last autosave.
#
# The steps run in a script that this installer writes to
# ~/.local/share/icarus/daily-restart.sh; the timer's service runs it.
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
QUADLET="${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd/icarus.container"
NAME="icarus-daily-restart"
HELPER="${XDG_DATA_HOME:-$HOME/.local/share}/icarus/daily-restart.sh"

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

# ExecStart= splits at spaces and expands % and $: refuse such a path.
case "$HELPER" in
  *[[:space:]%\$]*)
    echo "ERROR: the path $HELPER has a space, % or \$; set XDG_DATA_HOME to a path without them." >&2
    exit 1 ;;
esac

mkdir -p "$UNITDIR" "$(dirname "$HELPER")"

# The restart script: the settings of this run first, then the steps.
{
  echo '#!/usr/bin/env bash'
  echo '# Written by install-daily-restart.sh: restart the Icarus server, after the'
  echo '# next autosave when players are on it. Run by icarus-daily-restart.service.'
  printf 'ICARUS_SERVICE=%q\nAUTOSAVE_WAIT_MINUTES=%q\nQUADLET=%q\n' \
    "$ICARUS_SERVICE" "$AUTOSAVE_WAIT_MINUTES" "$QUADLET"
  cat <<'EOF'
set -uo pipefail

# The number of players, by the Steam server query (A2S_INFO) on the query
# port of this host; prints nothing when it cannot be asked.
players_online() {
  command -v python3 > /dev/null || return 0
  python3 -I - "$1" 2> /dev/null <<'PY' || true
import socket, sys
port = int(sys.argv[1])
req = b"\xff\xff\xff\xffTSource Engine Query\x00"
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
s.sendto(req, ("127.0.0.1", port))
d, _ = s.recvfrom(4096)
if d[4:5] == b"A":  # a challenge: ask again with it
    s.sendto(req + d[5:9], ("127.0.0.1", port))
    d, _ = s.recvfrom(4096)
if d[:5] != b"\xff\xff\xff\xffI":
    sys.exit(1)
i = 6  # after the header and the protocol byte: name, map, folder, game
for _ in range(4):
    i = d.index(b"\x00", i) + 1
print(d[i + 2])  # after the two bytes of the app ID
PY
}

# A unit that hit its start limit refuses a restart until reset-failed.
systemctl --user reset-failed "$ICARUS_SERVICE" 2> /dev/null || true

qport=$(sed -n 's/^Environment="\{0,1\}QUERYPORT=\([0-9]*\)"\{0,1\}[[:space:]]*$/\1/p' "$QUADLET" 2> /dev/null | tail -n 1)
players=$(players_online "${qport:-27015}")
if [ "$players" = 0 ]; then
  echo "No players on the server (port ${qport:-27015}): restart without waiting for an autosave."
else
  echo "Players: ${players:-unknown (no answer on port ${qport:-27015}, or no python3)}; waiting for the next autosave, at most $AUTOSAVE_WAIT_MINUTES minutes."
  # journalctl is left running when grep has its line; systemd ends it with
  # this unit. $1 is expanded by the inner bash: the service name.
  # shellcheck disable=SC2016
  if timeout "${AUTOSAVE_WAIT_MINUTES}m" bash -c 'grep -q -m1 "RecordToProspectSaveState complete" < <(exec journalctl --user -u "$1" -f -n0 -o cat -a)' _ "$ICARUS_SERVICE"; then
    echo "Autosave done."
  else
    echo "No autosave within $AUTOSAVE_WAIT_MINUTES minutes; restarting anyway."
  fi
fi
exec systemctl --user restart "$ICARUS_SERVICE"
EOF
} > "$HELPER.new"
chmod 755 "$HELPER.new"
bash -n "$HELPER.new"
mv "$HELPER.new" "$HELPER"

cat > "$UNITDIR/$NAME.service" <<EOF
[Unit]
Description=Restart the Icarus server (daily; installs updates on the days STEAMCMD_UPDATE allows)

[Service]
Type=oneshot
# Waits for an autosave first when players are on the server; see the script.
ExecStart=${HELPER}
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
