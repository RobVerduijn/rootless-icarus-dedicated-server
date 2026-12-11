#!/usr/bin/env bash
# Move the Icarus server to a new image: the quadlet's Image= line, the
# settings that newer images expect, a restart after the next autosave, and
# the removal of the old image.
#
# Run on the container host, as the user that runs the rootless container
# (not as root), with the new image and its tag:
#   ./update-image.sh --dry-run registry.example.com:5000/library/icarus-dedicated-server:1.30
#   ./update-image.sh registry.example.com:5000/library/icarus-dedicated-server:1.30
#
# What it does, in this order:
#  1. Pulls the new image and looks into it (a missing registry login fails
#     here, before any file changes). Also in a dry run: the image is then
#     on disk, with the copy that UserNS=nomap needs.
#  2. Writes the new unit file $HOME/.config/containers/systemd/icarus.container
#     with the new Image=, and adds what is missing:
#     - Timezone=local (the host's time zone in the container)
#     - Environment=STEAMCMD_UPDATE=<value>: the value of a STEAMCMD_UPDATE
#       line in icarus.env (the place of that setting in an earlier version;
#       the line moves to the unit file), otherwise Fri; a weekday value only
#       when the new image knows weekdays (its runsteamcmd.sh has
#       steamcmd_needed)
#     A STEAMCMD_UPDATE line in icarus.env is removed only when the unit file
#     has or gets the setting. Only that value is printed, never the other
#     lines of icarus.env.
#     It shows the change of the unit file as a diff. --dry-run stops here.
#  3. Keeps a copy of each file it changes in $HOME
#     (icarus.container.bak-<time>, icarus.env.bak-<time>; the copy of
#     icarus.env holds the passwords and keeps mode 600), then writes them
#     and runs systemctl --user daemon-reload.
#  4. A running server: asks it for its players (the Steam server query,
#     A2S_INFO, on the query port of the unit file, with python3). With
#     players, or without an answer, it waits for the next autosave (the line
#     "RecordToProspectSaveState complete" in the unit's journal), at most
#     AUTOSAVE_WAIT_MINUTES, because a stop does not save the game; without
#     players it does not wait (--now never waits). Then it restarts it.
#     A stopped server stays stopped and starts with the new image at its
#     next start.
#  5. Waits until the container runs the new image and shows its first line
#     about SteamCMD, then removes the old image with podman rmi (it frees
#     about twice the image size with UserNS=nomap); --keep-old keeps it.
#
# A run that stopped after step 3 (a failed restart, ctrl-c) can be run
# again: with the files already changed, it goes on with steps 4 and 5 as
# long as the server does not run the new image.
#
# Settings (environment variables, defaults in brackets):
#   ICARUS_SERVICE        the server's user unit                                [icarus.service]
#   AUTOSAVE_WAIT_MINUTES longest wait for an autosave, whole minutes, 1 or more [7]
#   START_WAIT_SECONDS    longest wait for the container after the restart     [180]
set -euo pipefail

ICARUS_SERVICE="${ICARUS_SERVICE:-icarus.service}"
AUTOSAVE_WAIT_MINUTES="${AUTOSAVE_WAIT_MINUTES:-7}"
START_WAIT_SECONDS="${START_WAIT_SECONDS:-180}"
UNITDIR="${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd"
UNIT="$UNITDIR/icarus.container"
ENVFILE="$UNITDIR/icarus.env"
HARDENING=(--userns=nomap --cap-drop=ALL --security-opt=no-new-privileges --network=none)

usage() {
  echo "usage: $0 [--dry-run] [--now] [--keep-old] <image>:<tag>" >&2
  exit 2
}
die() { echo "ERROR: $*" >&2; exit 1; }

dry_run=0 now=0 keep_old=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --now) now=1 ;;
    --keep-old) keep_old=1 ;;
    -*) usage ;;
    *) break ;;
  esac
  shift
done
[ $# -eq 1 ] || usage
new=$1
case "${new##*/}" in
  *:?*) ;;  # a tag, or @sha256:<digest>
  *) die "give the image with its tag, e.g. registry.example.com:5000/library/icarus-dedicated-server:1.30" ;;
esac
case "$new" in
  *[[:space:]]*) die "the image name contains a space: $new" ;;
esac
for v in AUTOSAVE_WAIT_MINUTES START_WAIT_SECONDS; do
  case "${!v}" in
    ''|*[!0-9]*|0*) die "$v must be a whole number, 1 or more." ;;
  esac
done

[ "$(id -u)" -ne 0 ] || die "run this as the user that runs the container, not as root."
systemctl --user show-environment >/dev/null 2>&1 ||
  die "no systemd user session. Log in as this account, or from an administrator account use: sudo machinectl shell <user>@ (see README.md)."
[ -f "$UNIT" ] || die "$UNIT not found: set up the server first (README.md, Starting at boot with a quadlet)."

[ "$(grep -c '^Image=' "$UNIT")" -eq 1 ] || die "$UNIT must have exactly one Image= line."
[ "$(grep -c '^\[Container\]' "$UNIT")" -eq 1 ] || die "$UNIT must have exactly one [Container] section."
old=$(sed -n 's/^Image=//p' "$UNIT")
container=$(sed -n 's/^ContainerName=//p' "$UNIT" | tail -n 1)
# Quadlet's own name when the unit sets none
container=${container:-systemd-${ICARUS_SERVICE%.service}}

tmp=$(mktemp -d)
jpid=""
cleanup() {
  [ -z "$jpid" ] || kill "$jpid" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The number of players on the server, by the Steam server query (A2S_INFO)
# on the query port of this host; prints nothing when it cannot be asked.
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

backup_hint() {
  if [ -n "${stamp:-}" ]; then
    echo "Back to the old unit file: cp $HOME/icarus.container.bak-$stamp $UNIT && systemctl --user daemon-reload && systemctl --user restart $ICARUS_SERVICE"
    if [ "$old" != "$new" ]; then
      echo "(the old image is pulled again from the registry when it was removed)"
    fi
  fi
}

echo "== 1. Pull $new"
if ! podman pull -q "$new" > /dev/null; then
  die "the pull failed. Log in to the registry first: podman login ${new%%/*}"
fi
new_id=$(podman image inspect --format '{{.Id}}' "$new")

# Does the new image know weekdays in STEAMCMD_UPDATE? grep: 0 yes, 1 no.
rc=0
podman run --rm "${HARDENING[@]}" --entrypoint grep "$new" -q steamcmd_needed /home/steam/runsteamcmd.sh || rc=$?
case "$rc" in
  0) weekdays=1 ;;
  1) weekdays=0 ;;
  *) die "could not look into $new (podman run exit $rc)" ;;
esac

echo "== 2. Changes"
add=()
grep -q '^Timezone=' "$UNIT" || add+=("Timezone=local")

# STEAMCMD_UPDATE: in the unit file already, or from icarus.env, or Fri
unit_has_update=0
grep -qE '^Environment="?STEAMCMD_UPDATE=' "$UNIT" && unit_has_update=1
env_value="" env_has_update=0
if [ -f "$ENVFILE" ] && grep -q '^STEAMCMD_UPDATE=' "$ENVFILE"; then
  env_has_update=1
  env_value=$(sed -n 's/^STEAMCMD_UPDATE=//p' "$ENVFILE" | tail -n 1)
fi
env_change=0
if [ "$unit_has_update" -eq 1 ]; then
  if [ "$env_has_update" -eq 1 ]; then
    env_change=1
    echo "icarus.env: STEAMCMD_UPDATE=$env_value is removed; it had no effect, the unit file sets STEAMCMD_UPDATE."
  fi
else
  value=Fri
  [ "$env_has_update" -eq 0 ] || value=$env_value
  case "$value" in
    true|false|'') usable=1 ;;
    *[!A-Za-z,]*) usable=0 ;;
    *) usable=$weekdays ;;
  esac
  if [ "$usable" -eq 1 ]; then
    add+=("Environment=STEAMCMD_UPDATE=$value")
    if [ "$env_has_update" -eq 1 ]; then
      env_change=1
      echo "icarus.env: STEAMCMD_UPDATE=$value moves to the unit file."
    fi
  elif [ "$env_has_update" -eq 1 ]; then
    echo "note: icarus.env keeps STEAMCMD_UPDATE=$env_value: $new does not take that value in the unit file."
  else
    echo "note: $new does not know weekdays in STEAMCMD_UPDATE; Environment=STEAMCMD_UPDATE=Fri is not added."
  fi
fi

# The new unit file: the new Image=, the missing lines after [Container]
extra=""
if [ "${#add[@]}" -gt 0 ]; then
  extra="# Added by update-image.sh (README.md, Starting without a game update)
$(printf '%s\n' "${add[@]}")"
fi
IMG="$new" EXTRA="$extra" awk '
  /^Image=/ { print "Image=" ENVIRON["IMG"]; next }
  { print }
  /^\[Container\]/ && ENVIRON["EXTRA"] != "" { printf "%s\n", ENVIRON["EXTRA"] }
' "$UNIT" > "$tmp/unit"
if [ "$env_change" -eq 1 ]; then
  sed '/^STEAMCMD_UPDATE=/d' "$ENVFILE" > "$tmp/env"
fi

unit_change=0
cmp -s "$UNIT" "$tmp/unit" || unit_change=1
files_change=0
[ "$unit_change" -eq 0 ] && [ "$env_change" -eq 0 ] || files_change=1

# The image of the server's container now (empty: no container)
running_id=$(podman inspect --format '{{.Image}}' "$container" 2>/dev/null || true)
if [ "$files_change" -eq 0 ]; then
  if [ "$running_id" = "$new_id" ]; then
    echo "Nothing to change: the files name $new, and the server runs it."
    exit 0
  fi
  echo "The files already name $new; the server does not run it yet (an earlier run stopped?)."
  # The unit file names the new image already: the old one is the image of
  # the container that still runs.
  running_name=$(podman inspect --format '{{.ImageName}}' "$container" 2>/dev/null || true)
  if [ -n "$running_name" ] && [ "$running_name" != "$new" ]; then
    old=$running_name
  fi
fi
if [ "$unit_change" -eq 1 ]; then
  diff -u --label "$UNIT (now)" --label "$UNIT (new)" "$UNIT" "$tmp/unit" || true
fi
if [ "$old" != "$new" ]; then
  if [ "$keep_old" -eq 1 ]; then
    echo "The old image $old is kept (--keep-old)."
  else
    echo "The old image $old is removed after the restart."
  fi
fi
if [ "$dry_run" -eq 1 ]; then
  echo "Dry run: no file changed (the new image was pulled). Run again without --dry-run to apply."
  exit 0
fi

stamp=""
if [ "$files_change" -eq 1 ]; then
  echo "== 3. Write the files"
  stamp=$(date +%Y%m%d-%H%M%S)-$$
  cp -p "$UNIT" "$HOME/icarus.container.bak-$stamp"
  echo "copy of the unit file: $HOME/icarus.container.bak-$stamp"
  cat "$tmp/unit" > "$UNIT"
  if [ "$env_change" -eq 1 ]; then
    cp -p "$ENVFILE" "$HOME/icarus.env.bak-$stamp"
    echo "copy of icarus.env (with the passwords, mode kept): $HOME/icarus.env.bak-$stamp"
    cat "$tmp/env" > "$ENVFILE"
  fi
  systemctl --user daemon-reload
fi

echo "== 4. Restart"
if ! systemctl --user is-active --quiet "$ICARUS_SERVICE"; then
  echo "$ICARUS_SERVICE is not running: it stays stopped, and starts with $new at its next start."
  if [ "$old" != "$new" ] && [ "$keep_old" -eq 0 ] && podman image exists "$old"; then
    podman rmi "$old" > /dev/null && echo "Removed the old image $old." ||
      echo "WARNING: could not remove the old image $old (still used by a container?)." >&2
  fi
  exit 0
fi
wait_save=1
if [ "$now" -eq 1 ]; then
  wait_save=0
else
  qport=$(sed -n 's/^Environment="\{0,1\}QUERYPORT=\([0-9]*\)"\{0,1\}[[:space:]]*$/\1/p' "$UNIT" | tail -n 1)
  players=$(players_online "${qport:-27015}")
  case "$players" in
    0) wait_save=0
       echo "No players on the server (Steam query on port ${qport:-27015}): no wait for an autosave." ;;
    '') if command -v python3 > /dev/null; then
          echo "Could not ask the server for its players: no answer on port ${qport:-27015}."
        else
          echo "Could not ask the server for its players: python3 is not installed."
        fi ;;
    *) echo "$players player(s) on the server." ;;
  esac
fi
if [ "$wait_save" -eq 1 ]; then
  echo "Waiting for the next autosave (at most $AUTOSAVE_WAIT_MINUTES minutes; --now skips this)..."
  saved=0
  exec {jfd}< <(exec timeout "${AUTOSAVE_WAIT_MINUTES}m" journalctl --user -u "$ICARUS_SERVICE" -f -n0 -o cat -a)
  jpid=$!
  while IFS= read -r -u "$jfd" line; do
    case "$line" in
      *"RecordToProspectSaveState complete"*) saved=1; break ;;
    esac
  done
  kill "$jpid" 2>/dev/null || true
  jpid=""
  exec {jfd}<&-
  if [ "$saved" -eq 1 ]; then
    echo "Autosave done."
  else
    echo "No autosave within $AUTOSAVE_WAIT_MINUTES minutes (no prospect running?); restarting anyway."
  fi
fi
# A unit that hit its start limit refuses a restart until reset-failed.
systemctl --user reset-failed "$ICARUS_SERVICE" 2>/dev/null || true
if ! systemctl --user restart "$ICARUS_SERVICE"; then
  echo "ERROR: the restart failed. Look at: journalctl --user -u $ICARUS_SERVICE" >&2
  echo "The old image is kept. Run this script again once the cause is fixed." >&2
  backup_hint >&2
  exit 1
fi

echo "== 5. Check the new container"
running_id="" steam_line=""
for _ in $(seq 1 "$START_WAIT_SECONDS"); do
  running_id=$(podman inspect --format '{{.Image}}' "$container" 2>/dev/null || true)
  if [ "$running_id" = "$new_id" ]; then
    steam_line=$(podman logs "$container" 2>&1 | grep -m1 -E -- '^--> STEAMCMD_UPDATE=|Running SteamCMD' || true)
    [ -z "$steam_line" ] || break
  fi
  sleep 1
done
if [ "$running_id" != "$new_id" ]; then
  echo "ERROR: after $START_WAIT_SECONDS s the container $container does not run $new." >&2
  echo "The old image is kept. Look at: journalctl --user -u $ICARUS_SERVICE" >&2
  backup_hint >&2
  exit 1
fi
echo "The container runs $new."
if [ -n "$steam_line" ]; then
  echo "Log: $steam_line"
else
  echo "No SteamCMD line in the log yet; follow it with: podman logs -f $container"
fi

if [ "$old" != "$new" ] && [ "$keep_old" -eq 0 ] && podman image exists "$old"; then
  if podman rmi "$old" > /dev/null; then
    echo "Removed the old image $old."
  else
    echo "WARNING: could not remove the old image $old (still used by another container?)." >&2
  fi
fi
echo "Done."
backup_hint
