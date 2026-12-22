# Debian forky (testing) for the system; Wine from WineHQ, the newest
# development release without release candidates (install-wine.sh): a WoW64
# build, so Wine needs no 32-bit Linux libraries
# Fully qualified name: Podman does not assume docker.io
FROM docker.io/library/debian:forky-slim

# A fixed wine-devel version instead of the newest, e.g. 11.23~forky-1
ARG WINE_VERSION=""
COPY install-wine.sh /tmp/install-wine.sh

# The RUN also creates the mount point of the prospects folder, owned by
# steam: without it Podman creates the missing folders in the volume as root
RUN set -xeuo pipefail && \
    dpkg --add-architecture i386 && \
    rm -f /etc/apt/sources.list.d/debian.sources && \
    echo "deb http://deb.debian.org/debian forky main contrib" > /etc/apt/sources.list && \
    echo "deb http://deb.debian.org/debian-security forky-security main contrib" >> /etc/apt/sources.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends --no-install-suggests \
      ca-certificates \
      curl \
      lib32gcc-s1 && \
    WINE_VERSION="$WINE_VERSION" bash /tmp/install-wine.sh && \
    apt-get install -y --no-install-recommends binutils-mingw-w64-x86-64 && \
    { find /opt/wine-devel/lib/wine/x86_64-windows -type f -print0 | xargs -0 -n 50 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true; } && \
    apt-get purge -y binutils-mingw-w64-x86-64 && \
    rm -rf /opt/wine-devel/lib/wine/i386-windows && \
    find /opt/wine-devel/lib/wine -name '*.a' -delete && \
    apt-get autoremove -y && \
    apt-get clean && \
    apt-get autoremove -y && \
    rm -rf /var/lib/apt/lists/* && \
    rm -rf /var/cache/* && \
    rm -rf /var/log/* && \
    rm -rf /var/tmp/* && \
    rm -rf /tmp/* /root/.gnupg && \
    find /var/spool -type f -delete && \
    rm -rf /usr/share/man /usr/share/doc /usr/share/info /usr/share/lintian /usr/share/locale/* && \
    groupadd --gid 1000 steam && \
    useradd --create-home --uid 1000 --gid 1000 steam && \
    mkdir -p /home/steam/Steam /home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects /home/steam/.wine && \
    chown -R steam:steam /home/steam

USER steam
WORKDIR /home/steam/server

# WineHQ installs Wine in /opt/wine-devel
ENV PATH=/opt/wine-devel/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

ENV APP_ID="2089300" \
    SESSIONNAME="" \
    JOINPASSWORD="" \
    MAXPLAYERS="" \
    ADMINPASSWORD="" \
    RESUMEPROSPECT="" \
    LASTPROSPECTNAME="" \
    LOADPROSPECT="" \
    CREATEPROSPECT="" \
    SHUTDOWNNOTJOINEDFOR="" \
    SHUTDOWNEMPTYFOR="" \
    ALLOWNONADMINSLAUNCH="" \
    ALLOWNONADMINSDELETE="" \
    FIBERFOLIAGERESPAWN="" \
    GAMESAVEFREQUENCY="" \
    LARGESTONERESPAWN="" \
    SAVEGAMEONEXIT="" \
    PORT="" \
    QUERYPORT=""

COPY --chown=steam:steam runsteamcmd.sh /home/steam/runsteamcmd.sh
# The files the server host needs; the README shows how to unpack them
COPY icarus.container icarus.env.example compose.yml install-daily-restart.sh check-server-health.sh prospects-access.sh update-image.sh /opt/icarus/host/

ENTRYPOINT ["/bin/bash", "/home/steam/runsteamcmd.sh"]