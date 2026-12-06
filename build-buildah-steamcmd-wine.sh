#!/usr/bin/env bash
set -euo pipefail

# Your registry: set IMAGE_NAME in the environment, or change the default here
IMAGE_NAME="${IMAGE_NAME:-registry.example.com:5000/library/icarus-dedicated-server}"
IMAGE_TAG="1.29"
APP_ID="2089300"

# Fully qualified name: Podman and buildah do not assume docker.io
container=$(buildah from docker.io/library/debian:forky-slim)

buildah run "$container" -- bash -c '
  set -xeuo pipefail

  dpkg --add-architecture i386

  # Remove the default DEB822 sources file to prevent duplicate repository warnings
  rm -f /etc/apt/sources.list.d/debian.sources

  # Write clean traditional sources with main and contrib for forky (Debian testing):
  # its Wine 11 is a WoW64 build, so Wine needs no 32-bit Linux libraries
  echo "deb http://deb.debian.org/debian forky main contrib" > /etc/apt/sources.list
  echo "deb http://deb.debian.org/debian-security forky-security main contrib" >> /etc/apt/sources.list

  apt-get update
  apt-get install -y --no-install-recommends --no-install-suggests \
    ca-certificates \
    curl \
    lib32gcc-s1 \
    libwine \
    wine \
    wine64

  # Strip debug sections from the Windows (PE) files of Wine (about half of
  # their size); the strip tools are removed again
  apt-get install -y --no-install-recommends binutils-mingw-w64-x86-64 binutils-mingw-w64-i686
  find /usr/lib/x86_64-linux-gnu/wine/x86_64-windows /usr/lib/x86_64-linux-gnu/wine/i386-windows -type f -print0 | xargs -0 -n 50 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true
  find /usr/lib/x86_64-linux-gnu/wine/i386-windows -type f -print0 | xargs -0 -n 50 i686-w64-mingw32-strip --strip-debug 2>/dev/null || true
  apt-get purge -y binutils-mingw-w64-x86-64 binutils-mingw-w64-i686
  # 64-bit server only: drop the 32-bit Windows DLLs of the WoW64 build
  rm -rf /usr/lib/x86_64-linux-gnu/wine/i386-windows
  apt-get autoremove -y

  # Aggressive system cleanup
  apt-get clean
  apt-get autoremove -y
  rm -rf /var/lib/apt/lists/*
  rm -rf /var/cache/*
  rm -rf /var/log/*
  rm -rf /var/tmp/*
  rm -rf /tmp/*
  find /var/spool -type f -delete

  ## Delete unnecessary binaries/docs/man to reduce image size
  rm -rf /usr/share/man /usr/share/doc /usr/share/info /usr/share/lintian /usr/share/locale/*

  # The dpkg database stays: without it an image scanner cannot see the
  # packages, and so cannot report their vulnerabilities

  # Explicit UID and GID 1000: the README and prospects-access.sh rely on them
  groupadd --gid 1000 steam
  useradd --create-home --uid 1000 --gid 1000 steam
  # The mount point of the prospects folder, owned by steam: without it Podman
  # creates the missing folders in the volume as root, and SteamCMD cannot
  # write into Icarus/ (tested 2026-12-02: state 0x602)
  mkdir -p /home/steam/Steam /home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects /home/steam/.wine
  chown -R steam:steam /home/steam
'

buildah config --user steam "$container"
buildah config --workingdir /home/steam/server "$container"

# Set App ID and server configuration environment variables
buildah config --env APP_ID="${APP_ID}" "$container"
buildah config --env SESSIONNAME="" "$container"
buildah config --env JOINPASSWORD="" "$container"
buildah config --env MAXPLAYERS="" "$container"
buildah config --env ADMINPASSWORD="" "$container"
buildah config --env RESUMEPROSPECT="" "$container"
buildah config --env LASTPROSPECTNAME="" "$container"
buildah config --env LOADPROSPECT="" "$container"
buildah config --env CREATEPROSPECT="" "$container"
buildah config --env SHUTDOWNNOTJOINEDFOR="" "$container"
buildah config --env SHUTDOWNEMPTYFOR="" "$container"
buildah config --env ALLOWNONADMINSLAUNCH="" "$container"
buildah config --env ALLOWNONADMINSDELETE="" "$container"
buildah config --env FIBERFOLIAGERESPAWN="" "$container"
buildah config --env GAMESAVEFREQUENCY="" "$container"
buildah config --env LARGESTONERESPAWN="" "$container"
buildah config --env SAVEGAMEONEXIT="" "$container"
buildah config --env PORT="" "$container"
buildah config --env QUERYPORT="" "$container"

buildah copy "$container" runsteamcmd.sh /home/steam/runsteamcmd.sh
# The files the server host needs; the README shows how to unpack them
buildah copy "$container" icarus.container icarus.env.example compose.yml install-daily-restart.sh check-server-health.sh prospects-access.sh update-image.sh /opt/icarus/host/
buildah config --entrypoint '["/bin/bash", "/home/steam/runsteamcmd.sh"]' "$container"

# Commit the container as a single flattened image layer
buildah commit --squash "$container" "${IMAGE_NAME}:${IMAGE_TAG}"
if [ "${IMAGE_TAG}" != "latest" ] ; then buildah tag "${IMAGE_NAME}:${IMAGE_TAG}" "${IMAGE_NAME}:latest" ; fi
buildah rm "$container"