#!/usr/bin/env bash
set -euo pipefail

if [ "${DEBUG:=0}" = "1" ]; then
  set -x
fi

BETA_BRANCH="${BETA_BRANCH:=}"
declare -a CONFIG_ITEMS
# Field separator of CONFIG_ITEMS: the ASCII unit separator, which no setting
# contains (a | in a password split the fields before)
US=$'\x1f'
ADMIN_GENERATED=0
# The game server's executable in the volume (WORKDIR is /home/steam/server)
SERVER_EXE=/home/steam/server/Icarus/Binaries/Win64/IcarusServer-Win64-Shipping.exe

# A random 32-character password. Reads a fixed amount of random data, so no
# pipe is cut off early (that gave SIGPIPE, exit 141, under pipefail); || true
# keeps set -e from stopping the script if tr still fails.
generate_password() {
  local random
  random=$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' || true)
  printf '%s' "${random:0:32}"
}

# The game stores these settings as floats and writes them as 300.000000.
# A whole number (also negative: < 0 means never) gets ".000000"; a decimal
# number stays; anything else gives a warning and the default.
# Usage: as_float <variable name> <default>
as_float() {
  local name="$1" default="$2" value="${!1:-}"
  if [ -z "$value" ]; then
    value="$default"
  elif [[ "$value" =~ ^-?[0-9]+$ ]]; then
    value="${value}.000000"
  elif [[ ! "$value" =~ ^-?[0-9]*\.[0-9]+$ ]]; then
    echo "WARNING: $name='$value' is not a number; using $default" >&2
    value="$default"
  fi
  printf -v "$name" '%s' "$value"
}

load_config_defaults() {
  # see https://github.com/RocketWerkz/IcarusDedicatedServer/wiki/Server-Config-&-Launch-Parameters

  # If you neglect to set the admin password you will regret it sooner or later
  # Using urandom to generate a random 32 character string if the password is empty

  echo "--> Setting configuration defaults where needed"

  if [ -z "${ADMINPASSWORD:-}" ]; then
    ADMIN_GENERATED=1
  fi

  # Seconds (SHUTDOWN*) and minutes (GAMESAVEFREQUENCY), as floats
  as_float SHUTDOWNNOTJOINEDFOR 40.000000
  as_float SHUTDOWNEMPTYFOR 30.000000
  as_float GAMESAVEFREQUENCY 10.000000

  # The game's own ports; empty values would start the server with -PORT=
  : "${PORT:=17777}" "${QUERYPORT:=27015}"

  # Seconds to wait for Steam's servers to resolve (see wait_for_network)
  : "${NETWORK_WAIT:=120}"

  # true: SteamCMD updates and validates the game server at every start.
  # false: the installed server starts without SteamCMD. Weekdays (Fri, or a
  # list like Fri,Sat): SteamCMD runs on those days only (see steamcmd_needed).
  : "${STEAMCMD_UPDATE:=true}"

  local ServerSettings=/home/steam/server/Icarus/Saved/Config/WindowsServer/ServerSettings.ini
  local Engine=/home/steam/server/Icarus/Saved/Config/WindowsServer/Engine.ini

  CONFIG_ITEMS=(
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}SessionName$US${SESSIONNAME:=Icarus Dedicated Server}${US}Sets the session name in the server browser"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}JoinPassword$US${JOINPASSWORD:=}${US}Password required to join the server. Leave empty to not use a password"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}MaxPlayers$US${MAXPLAYERS:=8}${US}Max Players that can be on the server at once. Minimum 1, Maximum 8"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}AdminPassword$US${ADMINPASSWORD:=$(generate_password)}${US}Password required for using admin RCON commands"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}ResumeProspect$US${RESUMEPROSPECT:=false}${US}If true, automatically resume the last prospect on startup"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}LastProspectName$US${LASTPROSPECTNAME:=}${US}The last prospect that was run on the server. Used by ResumeProspect"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}LoadProspect$US${LOADPROSPECT:=}${US}Prospect name to load on startup"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}CreateProspect$US${CREATEPROSPECT:=}${US}Create and launch a prospect on start up"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}ShutdownIfNotJoinedFor$US${SHUTDOWNNOTJOINEDFOR:=40.000000}${US}When the server starts up, if no players join within this time, the server will shutdown and return to lobby."
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}ShutdownIfEmptyFor$US${SHUTDOWNEMPTYFOR:=30.000000}${US}When the server becomes empty the server will shutdown and return to lobby after this time (in seconds)."
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}AllowNonAdminsToLaunchProspects$US${ALLOWNONADMINSLAUNCH:=true}${US}If true, players who are not admins may launch prospects"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}AllowNonAdminsToDeleteProspects$US${ALLOWNONADMINSDELETE:=false}${US}If true, players who are not admins may delete prospects"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}FiberFoliageRespawn$US${FIBERFOLIAGERESPAWN:=true}${US}If true, (open world only) fibrous plants respawn during load"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}LargeStonesRespawn$US${LARGESTONERESPAWN:=true}${US}If true, (open world only) large stones respawn during load"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}GameSaveFrequency$US${GAMESAVEFREQUENCY:=10.000000}${US}After this time the game will automatically saved (in minutes)"
    "$ServerSettings${US}/Script/Icarus.DedicatedServerSettings${US}SaveGameOnExit$US${SAVEGAMEONEXIT:=true}${US}Save the game when exiting the server"
    "$Engine${US}OnlineSubsystemSteam${US}AsyncTaskTimeout$US${ASYNCTASKTIMEOUT:=60}${US}Timeout in seconds of Steam's asynchronous tasks (game default 15)"
  )
}

update_ini_settings() {
  local file="$1"
  local section="$2"
  local key="$3"
  local value="$4"
  local comment="$5"

  # Passwords are not printed
  local shown="$value"
  case "$key" in
    *Password) [ -n "$value" ] && shown='[hidden]' ;;
  esac
  echo "$(basename "${file}")  [$section]$key  $shown  # $comment"

  mkdir -p "$(dirname "$file")"
  if [ ! -f "$file" ]; then
    touch "$file"
  fi

  # Replace the key in its section, add it to the section, or add the section.
  # Values come through the environment (ENVIRON), not through the program
  # text: a value with &, |, / or \ stays as it is. A trailing \r (a file
  # with Windows line ends) is ignored when comparing; the lines written here
  # end in \n only, also in such a file.
  INI_SECTION="$section" INI_KEY="$key" INI_VALUE="$value" awk '
    function trim(x) { gsub(/^[ \t]+|[ \t\r]+$/, "", x); return x }
    BEGIN { s = ENVIRON["INI_SECTION"]; k = ENVIRON["INI_KEY"]; v = ENVIRON["INI_VALUE"] }
    match($0, /^[ \t]*\[[^]]*\]/) {
      if (insec && !done) { print k "=" v; done = 1 }
      name = substr($0, RSTART, RLENGTH)
      sub(/^[ \t]*\[/, "", name); sub(/\]$/, "", name)
      insec = (trim(name) == s)
      if (insec) found = 1
      print
      next
    }
    insec && !done {
      eq = index($0, "=")
      if (eq && trim(substr($0, 1, eq - 1)) == k) { print k "=" v; done = 1; next }
    }
    { print }
    END {
      if (!found) printf "\n[%s]\n", s
      if (!done) print k "=" v
    }' "$file" > "$file.new"
  mv "$file.new" "$file"
}

apply_configurations() {
  # Before image 1.26 this script wrote LastProspectName='' (two quote
  # characters, not empty). Clear exactly that leftover; a name the game
  # recorded stays.
  local settings=/home/steam/server/Icarus/Saved/Config/WindowsServer/ServerSettings.ini
  if [ -f "$settings" ]; then
    sed -i "s/^\([[:space:]]*LastProspectName[[:space:]]*=\)''\(\r\{0,1\}\)$/\1\2/" "$settings"
  fi

  for entry in "${CONFIG_ITEMS[@]}"; do
      IFS="${US}" read -r file section key value comment <<< "$entry"
      # The game records the last prospect itself: keep it unless it is set
      if [ "$key" = "LastProspectName" ] && [ -z "$value" ]; then
        continue
      fi
      update_ini_settings "$file" "$section" "$key" "$value" "$comment"
  done

  if [ "$ADMIN_GENERATED" = "1" ]; then
    echo "--> ADMINPASSWORD was empty: a random one was generated. Read it on the host with:"
    echo "    podman exec icarus-dedicated-server grep AdminPassword /home/steam/server/Icarus/Saved/Config/WindowsServer/ServerSettings.ini"
  fi

  # Ensure prospect dir exists for easy backup restore
  mkdir -p /home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects
}

validate_environment() {
  if [ -z "${APP_ID}" ]; then
    echo "ERROR: APP_ID is not set." >&2
    exit 1
  fi
  case "${NETWORK_WAIT}" in
    *[!0-9]*) echo "ERROR: NETWORK_WAIT must be a number of seconds, not '${NETWORK_WAIT}'." >&2; exit 1 ;;
  esac
  local day='(Mon|Tue|Wed|Thu|Fri|Sat|Sun)'
  if [[ ! "${STEAMCMD_UPDATE}" =~ ^(true|false|$day(,$day)*)$ ]]; then
    echo "ERROR: STEAMCMD_UPDATE must be true, false or weekdays like Fri or Fri,Sat, not '${STEAMCMD_UPDATE}'." >&2
    exit 1
  fi
}

# Whether SteamCMD runs at this start. STEAMCMD_UPDATE=false, or a start on a
# day that is not in its list, skips it, so the start does not download or
# check several GB, but only while the server is installed: a new volume
# always gets its download. The day is the container's (the quadlet sets the
# host's time zone; otherwise UTC), in English (LC_ALL=C).
# A file U in the prospects folder forces SteamCMD on any day; main removes
# it once SteamCMD has succeeded. The host account creates it in its mounted
# folder with podman unshare touch ~/Prospects/U (the folder belongs to the
# container's user), so the unit file and the environment stay as they are.
UPDATE_MARKER=/home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects/U
steamcmd_needed() {
  local today
  if [ -e "$UPDATE_MARKER" ]; then
    echo "--> $UPDATE_MARKER exists: running SteamCMD (forced update)"
    return 0
  fi
  today=$(LC_ALL=C date +%a)
  case "$STEAMCMD_UPDATE" in
    true) return 0 ;;
    false) ;;
    *)
      if [[ ",$STEAMCMD_UPDATE," == *",$today,"* ]]; then
        echo "--> STEAMCMD_UPDATE=$STEAMCMD_UPDATE and today is $today: running SteamCMD"
        return 0
      fi
      ;;
  esac
  if [ ! -f "$SERVER_EXE" ]; then
    echo "--> STEAMCMD_UPDATE=$STEAMCMD_UPDATE, but the server is not installed yet: running SteamCMD"
    return 0
  fi
  echo "--> STEAMCMD_UPDATE=$STEAMCMD_UPDATE, today is $today: SteamCMD skipped, the installed server starts as it is"
  return 1
}

# Wait until Steam's servers resolve before SteamCMD runs. At boot the host's
# DNS server may start after this container (seen on a host whose only DNS
# server is a local BIND that starts seconds after the user units). Without
# DNS SteamCMD would fail, and after its second failure run_steamcmd would
# clean the installation (about 10 GB). So wait up to NETWORK_WAIT seconds
# (elapsed time, each lookup limited to 5 s), then exit without touching the
# installation; the quadlet starts the container again (RestartSec).
# Without SteamCMD (STEAMCMD_UPDATE=false and an installed server) nothing is
# at risk: after the wait the server starts anyway, with DNS if it came in
# time (the game server registers with Steam too).
# NETWORK_WAIT=0 skips the check.
# Usage: wait_for_network steamcmd|nosteamcmd
wait_for_network() {
  local host=api.steampowered.com
  local start=$SECONDS
  local announced=0
  [ "$NETWORK_WAIT" -gt 0 ] || return 0
  until timeout 5 getent hosts "$host" > /dev/null; do
    if [ $((SECONDS - start)) -ge "$NETWORK_WAIT" ]; then
      if [ "$1" = nosteamcmd ]; then
        echo "WARNING: $host does not resolve after $((SECONDS - start))s; starting the installed server anyway." >&2
        return 0
      fi
      echo "ERROR: $host does not resolve after $((SECONDS - start))s; exiting without updating, the installation is left as it is." >&2
      exit 1
    fi
    if [ "$announced" -eq 0 ]; then
      echo "--> Waiting for DNS: $host does not resolve yet (up to ${NETWORK_WAIT}s)"
      announced=1
    fi
    sleep 5
  done
}

init_steamcmd() {
    if [ ! -f "/home/steam/Steam/steamcmd.sh" ]; then
        curl -sSL "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz" | tar -xz -C /home/steam/Steam
    fi
}

run_steamcmd() {
  local steam_args=(
    +@sSteamCmdForcePlatformType windows
    +force_install_dir "/home/steam/server"
    +login anonymous
    +app_update "${APP_ID}"
  )

  if [ -n "$BETA_BRANCH" ]; then
    steam_args+=("-beta" "${BETA_BRANCH}")
  fi

  steam_args+=("validate")

  pushd /home/steam/Steam
    local attempt=1
    local max_attempts=3

    # Temporarily disable exit-on-error so the loop can catch and handle non-zero exit codes gracefully
    set +e
    while [ $attempt -le $max_attempts ]; do
      echo "Running SteamCMD for App ID ${APP_ID} (Attempt $attempt/$max_attempts)..."
      ./steamcmd.sh "${steam_args[@]}" +quit
      local exit_code=$?

      if [ $exit_code -eq 0 ]; then
        echo "SteamCMD installation/update completed successfully."
        set -e
        popd
        return 0
      else
        echo "WARNING: SteamCMD failed with exit code $exit_code. Retrying..."
        if [ $attempt -eq 2 ]; then
          echo "Cleaning  dir before trying again, preserving Prospects"
          local clean_dir=/home/steam/server
          find "$clean_dir" -mindepth 1 \( \
            -path "$clean_dir/Icarus/Saved/Logs" -o \
            -path "$clean_dir/Icarus/Saved/Logs/*" -o \
            -path "$clean_dir/Icarus" -o \
            -path "$clean_dir/Icarus/Saved" -o \
            -path "$clean_dir/Icarus/Saved/PlayerData" -o \
            -path "$clean_dir/Icarus/Saved/PlayerData/DedicatedServer" -o \
            -path "$clean_dir/Icarus/Saved/PlayerData/DedicatedServer/Prospects" -o \
            -path "$clean_dir/Icarus/Saved/PlayerData/DedicatedServer/Prospects/*" -prune \
          \) -o -exec rm -rf {} \;
        fi
        sleep 3
        ((attempt++))
      fi
    done
    set -e

    echo "ERROR: SteamCMD failed to install App ID ${APP_ID} after $max_attempts attempts."
    popd
    exit 1
}

start_server() {
  echo "--> Starting Icarus Dedicated Server..."

  exec wine Icarus/Binaries/Win64/IcarusServer-Win64-Shipping.exe \
    -LOG \
    -SteamServerName="${SESSIONNAME}" \
    -PORT="${PORT}" \
    -QueryPort="${QUERYPORT}"
}

main() {
  load_config_defaults
  validate_environment
  if steamcmd_needed; then
    wait_for_network steamcmd
    init_steamcmd
    run_steamcmd
    # A marker that cannot be removed must not stop the server after a
    # successful update; the next start then forces SteamCMD again.
    rm -f "$UPDATE_MARKER" ||
      echo "WARNING: could not remove $UPDATE_MARKER: the next start runs SteamCMD again." >&2
  else
    wait_for_network nosteamcmd
  fi
  apply_configurations
  start_server
}

main "$@"