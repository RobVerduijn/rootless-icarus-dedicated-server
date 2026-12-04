#!/usr/bin/env bash
# Show the figures used in CRASH-ANALYSIS-2026-11.md: memory, the memory
# mapping count against its limit, uptime and the dates of the crashes.
#
# Run on the container host, as the user that runs the rootless container
# (not as root), while the server runs. Changes nothing.
#
# Settings (environment variables, defaults in brackets):
#   CONTAINER      container name [icarus-dedicated-server]
#   ICARUS_SERVICE user unit      [icarus.service]
set -uo pipefail

CONTAINER="${CONTAINER:-icarus-dedicated-server}"
ICARUS_SERVICE="${ICARUS_SERVICE:-icarus.service}"

echo "== Host memory"
free -h

echo
echo "== Container: uptime, memory, memory limit (0 = none)"
podman ps --filter "name=^${CONTAINER}\$" --format '{{.Names}} running for {{.RunningFor}}'
podman stats --no-stream --format '{{.Name}} {{.MemUsage}} CPU {{.CPUPerc}}' "$CONTAINER"
echo "memory limit: $(podman inspect "$CONTAINER" --format '{{.HostConfig.Memory}}')"
systemctl --user show "$ICARUS_SERVICE" -p MemoryMax -p MemoryHigh

echo
echo "== Memory mappings of the server process"
echo "limit: $(cat /proc/sys/vm/max_map_count)"
# The process runs under a sub-UID: podman top gives its host PID, and
# podman unshare gives the right to read its /proc entry.
hpid=$(podman top "$CONTAINER" hpid args | awk '/IcarusServer-Win64-Shipping/ {print $1; exit}')
if [ -n "${hpid:-}" ] && [ "$hpid" != "?" ]; then
  if maps=$(podman unshare cat "/proc/$hpid/maps"); then
    echo "in use: $(printf '%s\n' "$maps" | wc -l) (host PID $hpid)"
  else
    echo "in use: could not read /proc/$hpid/maps"
  fi
else
  echo "in use: server process not found (is the server running?)"
fi

echo
echo "== Crashes in the journal (it only covers what the journal still keeps)"
if journal=$(journalctl --user -u "$ICARUS_SERVICE" --no-pager -q -o short-iso) && [ -n "$journal" ]; then
  echo "journal starts: $(printf '%s\n' "$journal" | head -1 | awk '{print $1}')"
  crashes=$(printf '%s\n' "$journal" | grep "LogWindows: Error: === Critical error: ===" | awk '{print $1}')
  echo "${crashes:-no crashes}"
else
  echo "could not read the journal of $ICARUS_SERVICE (no entries, or no permission)"
fi
