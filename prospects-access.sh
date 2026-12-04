#!/usr/bin/env bash
# Makes the user steam (UID 1000) inside the Icarus container the owner of
# the prospects folder, and gives the account that runs the container read
# and write access to it with ACLs. Run it as that account (not as root): before
# the first start, and again after you copied prospects into the folder.
# Running it again does no harm.
#
#   ./prospects-access.sh            for the quadlet (UserNS=nomap)
#   ./prospects-access.sh --compose  for compose.yml (no nomap)
#
# PROSPECTS_DIR sets another folder (default: $HOME/Prospects).
#
# Why: in a rootless container the user steam is not your account but a
# subordinate user ID (/etc/subuid). Inside "podman unshare" your account is
# 0 and your range starts at 1. With UserNS=nomap the container's UID 1000 is
# 1001 there; without nomap (compose, rootless Docker) it is 1000. The ACLs
# give that ID and your account rwx, and the default ACLs pass that on to new
# files and folders. podman unshare is needed because only a file's owner may
# change its ACLs, and the files the game writes belong to the container's ID.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as the account that runs the container, not as root." >&2
  exit 1
fi

ns_cid=1001
case "${1-}" in
  '') ;;
  --compose) ns_cid=1000 ;;
  *) echo "Usage: $0 [--compose]" >&2; exit 1 ;;
esac

dir="${PROSPECTS_DIR:-$HOME/Prospects}"
mkdir -p "$dir"

# The container's user owns the folder and its files: the game cannot create
# a prospect in a mounted folder it does not own, even with write access
# through an ACL (tested 2026-12-02: the request did nothing). Your account
# keeps access through the ACLs below.
podman unshare chown -R "${ns_cid}:${ns_cid}" "$dir"

# Remove earlier ACLs first (for example of the other mode, --compose or not)
podman unshare setfacl -R -b "$dir"
# Folders: rwx now and as default for new files and folders; files: rw
podman unshare find "$dir" -type d -exec setfacl -m "u:${ns_cid}:rwx,u:0:rwx,m::rwx,d:u:${ns_cid}:rwx,d:u:0:rwx,d:m::rwx" {} +
podman unshare find "$dir" -type f -exec setfacl -m "u:${ns_cid}:rw,u:0:rw,m::rw" {} +

# The container's ID as the host sees it, for the message: line 2 of the
# namespace's map is "1 <start of your range> <count>"
start=$(podman unshare cat /proc/self/uid_map | awk 'NR == 2 { print $2 }')
echo "$dir: read and write for you and for the container's user (host UID $((start + ns_cid - 1)))."
