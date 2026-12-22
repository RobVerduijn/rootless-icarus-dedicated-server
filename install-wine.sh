#!/usr/bin/env bash
# Install the newest Wine development release from WineHQ's Debian
# repository, without release candidates (11.23 rather than 12.0-rc3; 12.0
# once it is released). Wine upstream has no maintained stable branch since
# 10.0, so its fixes reach only the development releases.
#
# Runs as root during the image build (build-buildah-steamcmd-wine.sh and
# the Dockerfile), after the Debian sources are set up and ca-certificates
# and curl are installed. The build log shows the chosen version.
#
# Settings (environment variables, defaults in brackets):
#   WINE_VERSION  a fixed wine-devel version, e.g. 11.23~forky-1   [newest without ~rc]
set -euo pipefail

SUITE=forky
KEY_URL=https://dl.winehq.org/wine-builds/winehq.key
# Fingerprint of the key "WineHQ packages <wine-devel@winehq.org>"
KEY_FPR=D43F640145369C51D786DDEA76F1A20FF987672F
KEYRING=/etc/apt/keyrings/winehq-archive.gpg

# The key: the downloaded file must hold exactly one key, the one with the
# pinned fingerprint; only then is it converted for apt (another key in the
# file would be trusted by apt too)
apt-get install -y --no-install-recommends --no-install-suggests gpg
install -d -m 755 /etc/apt/keyrings
keyfile=$(mktemp)
curl -fsSL --retry 3 -o "$keyfile" "$KEY_URL"
keys=$(GNUPGHOME=$(mktemp -d) gpg --batch --show-keys --with-colons "$keyfile" 2>/dev/null || true)
pubs=$(grep -c '^pub:' <<<"$keys" || true)
if [ "$pubs" != 1 ] || ! grep -A1 '^pub:' <<<"$keys" | grep -q "^fpr:.*:$KEY_FPR:\$"; then
  echo "ERROR: the WineHQ key file must hold exactly one key, with fingerprint $KEY_FPR ($pubs keys found)" >&2
  exit 1
fi
gpg --batch --yes --dearmor -o "$KEYRING" "$keyfile"
chmod 644 "$KEYRING"
rm -f "$keyfile"
# gpg is only needed for the key check; apt verifies with gpgv
apt-get purge -y gpg

# 64-bit only: the packages are WoW64 builds and need no i386 index
cat > /etc/apt/sources.list.d/winehq.sources <<EOF
Types: deb
URIs: https://dl.winehq.org/wine-builds/debian
Suites: $SUITE
Components: main
Architectures: amd64
Signed-By: $KEYRING
EOF
apt-get update

version=${WINE_VERSION:-$(apt-cache madison wine-devel | awk '$3 !~ /~rc/ {print $3}' | sort -V | tail -n 1)}
if [ -z "$version" ]; then
  echo "ERROR: no wine-devel version without ~rc in WineHQ's $SUITE repository" >&2
  exit 1
fi
echo "Wine: wine-devel $version from WineHQ"

# A headless server needs none of the libraries of Wine's optional modules:
# scanners (SANE, which brings Perl, systemd and udev), media playback
# (FFmpeg, GStreamer), sound (PulseAudio, ALSA), the X11 and Wayland desktop
# drivers, cameras, USB, smart cards, packet capture and OpenCL. Wine loads
# such a module only when a program uses it; ntdll and ws2_32 need only glibc,
# crypt32, secur32 and winhttp need GnuTLS for TLS (installed below).
# wine-devel lists them as Depends, so a placeholder package provides them;
# apt then installs wine-devel without them, and the package database still
# lists Wine for image scanners. The placeholder also satisfies any later
# package that depends on these names: an image built on this one that needs
# one of these libraries installs it by name.
placeholder=$(mktemp -d)
mkdir "$placeholder/DEBIAN"
cat > "$placeholder/DEBIAN/control" <<EOF
Package: wine-headless-placeholder
Version: 1.0
Architecture: amd64
Maintainer: rootless-icarus-dedicated-server <root@localhost>
Provides: libsane1 (= 99), libavcodec63 (= 7:99), libavformat63 (= 7:99),
 libavutil61 (= 7:99), libgphoto2-6t64 (= 99), libgphoto2-port12t64 (= 99),
 libgstreamer1.0-0 (= 99), libgstreamer-plugins-base1.0-0 (= 99),
 libpulse0 (= 99), libasound2t64 (= 99), libasound2-plugins (= 99),
 libwayland-client0 (= 99), libwayland-egl1 (= 99), libxkbcommon0 (= 99),
 libxkbregistry0 (= 99), libpcap0.8t64 (= 99), libpcsclite1 (= 99),
 libusb-1.0-0 (= 2:99), ocl-icd-libopencl1 (= 99), libglib2.0-0t64 (= 99),
 libx11-6 (= 2:99), libxext6 (= 2:99)
Description: placeholder for the optional libraries of Wine
 Stands in for libraries that only Wine's optional modules use (scanners,
 media, sound, X11 and Wayland, USB, smart cards, packet capture, OpenCL), so
 that a headless Wine is installed without them. A package that needs one
 of these libraries does not get it by its dependencies; install it by name.
EOF
dpkg-deb --build --root-owner-group "$placeholder" "$placeholder.deb" >/dev/null
apt-get install -y "$placeholder.deb"
rm -rf "$placeholder" "$placeholder.deb"

# libfontconfig1 and libfreetype6: Depends of Debian's libwine, only
# Recommends of wine-devel. libgnutls30t64: Wine's TLS (schannel, used by
# winhttp for HTTPS); without it Wine logs "secure connections will not be
# available"
apt-get install -y --no-install-recommends --no-install-suggests \
  "wine-devel=$version" \
  "winehq-devel=$version" \
  libfontconfig1 \
  libfreetype6 \
  libgnutls30t64

# A new soname or package name in forky or WineHQ (e.g. a new FFmpeg) is not
# covered by the placeholder: apt would then install the real library and its
# dependencies, and the image would grow by about 340 MB without a message.
leaked=$(dpkg-query -W -f='${db:Status-Status} ${Package}\n' \
  | awk '$1 == "installed" {print $2}' \
  | grep -E '^(libsane|libav(codec|format|util)[0-9]|libgstreamer|libpulse|libasound|libwayland|libx11-6|libxext6|libxkb|libgphoto|libpcap|libpcsclite|libusb-1|ocl-icd|libglib2|systemd$|udev$|perl$)' || true)
if [ -n "$leaked" ]; then
  echo "ERROR: wine-devel pulled in libraries the placeholder should cover; add their names to its Provides:" >&2
  echo "$leaked" >&2
  exit 1
fi
