# Rootless Icarus Dedicated Server: explanations and reference

*The explanations, background and reference material for [README.md](README.md).*

## Contents

- [Where this project comes from](#where-this-project-comes-from)
- [How the build works](#how-the-build-works)
- [How the other builds work](#how-the-other-builds-work)
  - [Podman from the Dockerfile](#podman-from-the-dockerfile)
  - [Docker](#docker)
  - [Rootless Docker](#rootless-docker)
- [How the steam account is created](#how-the-steam-account-is-created)
- [Why machinectl and not sudo su](#why-machinectl-and-not-sudo-su)
- [How the server setup gets onto the host](#how-the-server-setup-gets-onto-the-host)
- [How the prospects folder is prepared](#how-the-prospects-folder-is-prepared)
- [How the hardened account works](#how-the-hardened-account-works)
- [What the steam account needs](#what-the-steam-account-needs)
- [How the quadlet reads its settings](#how-the-quadlet-reads-its-settings)
- [What the quadlet sets](#what-the-quadlet-sets)
- [How linger works](#how-linger-works)
- [Ports for several servers](#ports-for-several-servers)
- [How compose differs from the quadlet](#how-compose-differs-from-the-quadlet)
- [How the quadlet becomes a unit](#how-the-quadlet-becomes-a-unit)
- [How the image update works](#how-the-image-update-works)
- [How the daily restart works](#how-the-daily-restart-works)
- [How the game update works](#how-the-game-update-works)
- [How the forced update works](#how-the-forced-update-works)
- [How the health check works](#how-the-health-check-works)
- [How the backup and restore work](#how-the-backup-and-restore-work)
- [How the move works](#how-the-move-works)
- [Why the LAN tab stays empty](#why-the-lan-tab-stays-empty)
- [What the LAN rule does to the security of the game PC](#what-the-lan-rule-does-to-the-security-of-the-game-pc)
- [Why DIRECT CONNECT shows nothing](#why-direct-connect-shows-nothing)
- [Why the image is twice its size](#why-the-image-is-twice-its-size)
- [The image](#the-image)
- [Why a stop does not save](#why-a-stop-does-not-save)
- [Why the Wine prefix is not kept](#why-the-wine-prefix-is-not-kept)
- [Why the container user is UID 1000](#why-the-container-user-is-uid-1000)
  - [In short](#in-short)
  - [Where 1000 comes from](#where-1000-comes-from)
  - [Which ID that is on the host](#which-id-that-is-on-the-host)
- [Compose runs without nomap](#compose-runs-without-nomap)
- [Why the docker group is root on the build machine](#why-the-docker-group-is-root-on-the-build-machine)
- [What this setup does not protect](#what-this-setup-does-not-protect)

## Where this project comes from

Because I hate running containers as root I created a rootless configuration.\
The Icarus dedicated server is a Windows program; it runs here under Wine,
so it needs no Windows machine.

## How the build works

Build on a development system, so that the system that runs the container
has no build tools that can be exploited.\
The server host only pulls the image.

The build needs no extra rights with Podman or rootless Docker: a regular user
builds the image without `--cap-add`, `--device` or a label option (see
[Building another way](README.md#building-another-way)).\
Docker's `docker` group is different: it makes the user root-equivalent, see
[Why the docker group is root on the build machine](#why-the-docker-group-is-root-on-the-build-machine).

The script builds the image with buildah as one squashed layer.\
It tags the image `${IMAGE_NAME}:${IMAGE_TAG}`, and also
`${IMAGE_NAME}:latest` (unless `IMAGE_TAG` is `latest`).\
The `:latest` tag is not used: the quadlet names a fixed tag, and you do not
need to push `:latest`.

## How the other builds work

### Podman from the Dockerfile

The Dockerfile with `podman build`:

- No `--cap-add`, no `--device /dev/fuse` and no `--security-opt` label
  option are needed.
- `-t` applies the tag.
- `--no-cache` builds every step again, so a rebuild gets the current Debian
  packages and the newest Wine; with cached layers it keeps the old ones.
- `--squash-all` is optional: it makes one layer, which gives a smaller
  image.

### Docker

Docker's daemon runs as root, and only root and the `docker` group may use its
socket.

Ubuntu packages BuildKit separately as `docker-buildx`; without it Docker prints
`DEPRECATED: The legacy builder is deprecated and will be removed in a future
release` and uses its legacy builder.

Installing Docker (`docker.io` and `docker-buildx`) also starts Docker's
system daemon, which runs as root, and enables it at boot.

The script does not squash:\
Docker's builder (BuildKit) ignores `--squash` and prints a warning that it was
removed.\
The Docker image keeps its 5 layers: 204 MB compressed, about 600 MB unpacked
(the sum of the layers in `docker history`), against 578.8 MB for the squashed
Podman image.\
Squashing it afterwards (`docker export` of a container and `docker import`)
loses the image's settings, all environment variables included, so it is not
used.

### Rootless Docker

The build user runs a Docker daemon of its own, in its own account, with its
subordinate IDs; the build needs no root.\
This is Docker's
[rootless mode](https://docs.docker.com/engine/security/rootless/).\
The cost: a few more packages, a daemon per user, and the setup in
[Building with rootless Docker](README.md#building-with-rootless-docker).

Ubuntu restricts unprivileged user namespaces with AppArmor
(`kernel.apparmor_restrict_unprivileged_userns` is `1`); with these packages no
AppArmor change was needed (Ubuntu's `apparmor` package has a profile
`/etc/apparmor.d/rootlesskit`).

## How the steam account is created

The user ID (UID) and the group ID (GID) of the user on the server host do
not matter for the container: the IDs inside the container come from the
account's subordinate ID range (see
[Why the container user is UID 1000](#why-the-container-user-is-uid-1000)).

Without `--password`, `useradd` leaves the password locked
([useradd(8)](https://man7.org/linux/man-pages/man8/useradd.8.html#OPTIONS):
"Without this option, the new account will be locked and with no password
defined, i.e. a single exclamation mark in the respective field of
/etc/shadow").

`useradd` also creates the lines for the new user in `/etc/subuid` and
`/etc/subgid` when `/etc/subuid` exists, as on Fedora and RHEL.

For details see the
[rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md).

## Why machinectl and not sudo su

The other common way is `sudo su - steam -s /bin/bash`, followed by setting
`XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS` by hand.\
`machinectl shell` is used instead, for two reasons:

- `machinectl shell` gives a full interactive shell in a new login session of
  the account, with its systemd user session: `XDG_RUNTIME_DIR` is set and
  `systemctl --user` works.\
  It works also when the account has no login shell, because `/bin/bash`
  is named in the command.\
  `sudo su - steam -s /bin/bash` gives a shell without `XDG_RUNTIME_DIR`
  and `DBUS_SESSION_BUS_ADDRESS`, so `systemctl --user` fails until both
  are set by hand; without `-s /bin/bash`, `su` refuses an account whose
  shell is `nologin`.
- It is one line.\
  There are no variables to type, so fewer chances for a typo.\
  A `$UID` in such a variable, for example, is expanded by the
  administrator's shell before `su` runs, so it gives the administrator's
  UID, not the steam user's.

## How the server setup gets onto the host

The server host does not check out the git repository.\
The files it needs are in the image, in `/opt/icarus/host`:

- `icarus.container`: the quadlet
- `icarus.env.example`: the template of `icarus.env`, the file for the
  passwords
- `compose.yml`: the compose file
- `install-daily-restart.sh`: installs the daily restart
- `check-server-health.sh`: the health check
- `prospects-access.sh`: prepares the prospects folder
- `update-image.sh`: moves the server to a new image (in images built from
  this version on)

You do not need to inspect the image to get them.\
In [Getting the server setup onto the host](README.md#getting-the-server-setup-onto-the-host)
the first block logs in and pulls the image, the second one runs the image
once with `tar` as its command, writes the folder as a tar stream, and
unpacks it on the host.\
The container runs with the same hardening as the server, and `--rm` removes
it afterwards.

## How the prospects folder is prepared

A prospect is the world you play in the game.\
The game saves its prospects in
`Icarus/Saved/PlayerData/DedicatedServer/Prospects` in the container.\
The quadlet mounts the folder `Prospects` in the home directory of the steam
user on that path.\
`prospects-access.sh` prepares the folder.

What it does:

- It makes the user of the container the owner of the folder and of the
  files in it, with `podman unshare chown`.
- It removes earlier ACLs.
- It gives the container's user and your account (the steam user) read and
  write access with ACLs: `rwx` on folders, `rw` on files, and default ACLs
  on the folders so that new files and folders get the same.
- It uses `podman unshare` because only the owner of a file may change its
  ACLs, and the files the game writes belong to the container's ID.

Inside `podman unshare` your account is 0 and its range starts at 1.\
With `UserNS=nomap` the container's UID 1000 is 1001 there.\
The host ID is the start of your range plus 1000: 590824 for a range that
starts at 589824.\
The explanation is in
[Why the container user is UID 1000](#why-the-container-user-is-uid-1000).

The container's user must own the folder.\
With the folder owned by the steam account (`nobody` inside the container) and
write access only through an ACL, creating a prospect from the game does
nothing, although Wine can write a file there.

## How the hardened account works

This is optional!!\
You could make the steam user more secure with the steps of
[Making the steam account harder to misuse (optional)](README.md#making-the-steam-account-harder-to-misuse-optional),
but this makes using the account a bit more difficult.

With the nologin shell you reach the account as described in
[Opening a shell as the steam user](README.md#opening-a-shell-as-the-steam-user):
the commands `machinectl shell` and `systemctl --user -M` work with it.

A lock only affects the password: other logins, such as an SSH key, are
blocked by the `nologin` shell above, not by the lock.

By design, rootless Podman,
[linger](README.md#keeping-it-running-after-you-log-out) and
the systemd user units do not need the password.

## What the steam account needs

Files and directories that the account needs:

- `.local/share/containers` (Podman's images and volumes)
- `.config/containers/systemd` (the quadlet and `icarus.env`)
- `Prospects` (the prospects folder)
- `icarus-files` (the host files from the image)
- `backup` (the archives of the prospects)
- `.config/systemd/user` (the timer of the daily restart, when installed)
- `.local/share/icarus` (the script of the daily restart; the installer
  writes it again)

## How the quadlet reads its settings

Systemd needs a unit file to autostart a container.\
The unit file for a container is called a quadlet.\
It has a lot of similarities with a docker-compose file.

The unit file reads `EnvironmentFile=icarus.env`, a file next to the unit
file (the path is relative to the unit file's directory).\
The file must exist next to the unit file (it may be empty); without it
Podman's `--env-file` most likely fails and the container does not start.\
It is the place for `JOINPASSWORD` and `ADMINPASSWORD`, with mode 600.\
The unit file has no password lines.\
An `Environment=` line wins over the same variable in `icarus.env`.

Why the quotes are placed so:

Without them systemd splits the line at the spaces
([systemd.exec(5), `Environment=`](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html#Environment=)).\
Double and single quotes both work, and systemd removes them
([systemd.syntax(7), Quoting](https://www.freedesktop.org/software/systemd/man/latest/systemd.syntax.html#Quoting)).\
With the quadlet, Podman reads that file as it is, so quotes would become
part of the value
([podman-run(1), `--env-file`](https://docs.podman.io/en/latest/markdown/podman-run.1.html#env-file-file)).\
Compose tools, which use the same file in `compose.yml`, handle quotes in
their own way; values without quotes work with both.

The quadlet's `[Install]` section makes the unit start at boot, so no
separate enable step is needed.

## What the quadlet sets

- `UserNS=nomap`: your own user ID is not mapped into the container, so every
  user in it is a subordinate ID of your account.\
  Without it, root in the container would be your account itself.\
  It makes the image look twice its size in `podman images`:
  [The image is twice its size](README.md#the-image-is-twice-its-size).
- `DropCapability=ALL`: the container has no Linux capabilities.
- `NoNewPrivileges=true`: a process in the container cannot gain privileges,
  for example through a setuid file.
- `Volume=icarus-server:/home/steam/server`: a named volume for the game server
  (several GB, installed by SteamCMD).\
  Podman creates it at the first start.
- `Volume=%h/Prospects:…/Prospects:Z`: the prospects folder of the steam user
  (`%h` is its home directory), prepared with `prospects-access.sh`.\
  `Z` relabels it for SELinux so that this one container may use it.
- `Timezone=local`: the container has the host's time zone, so that
  `STEAMCMD_UPDATE=Fri` means the host's Friday.
- `Environment=STEAMCMD_UPDATE=Fri`: SteamCMD updates the game only at a start
  on a Friday (see
  [Setting the game update day](README.md#setting-the-game-update-day)).
- `Image=…:1.33`: a fixed tag, without a `Pull=` line.\
  Podman pulls an image only when it is missing, so a restart does not need
  the registry.\
  To update, change the tag (see [Updating the image](README.md#updating-the-image)).
- The unit waits for the network by itself: its unit gets
  `Wants=` and `After=podman-user-wait-network-online.service`.
- `Restart=always` with `RestartSec=30s`, and `WantedBy=default.target` for the
  start at boot.\
  With systemd's default of 100 ms between tries, five failed starts hit the
  start limit within about 2 seconds, and systemd gives up for good; with 30 s
  the tries go on as long as the cause lasts (DNS or the network at boot, but
  also a cause that does not go away, such as a missing `icarus.env`: read the
  log, see [Reading the logs](README.md#reading-the-logs)).\
  The 30 s also apply when the game server process ends by itself.\
  With players gone, the server returns to the lobby and keeps running (see
  [How the daily restart works](#how-the-daily-restart-works)).

## How linger works

If you do not enable linger the container will be shut down as soon as you
log out.\
When linger is enabled for the user it will also ensure that all the
containers that are specified in quadlet/unit files will be started on
boot.

After `loginctl enable-linger` (see
[Keeping it running after you log out](README.md#keeping-it-running-after-you-log-out))
systemd starts the container after a reboot if the unit file is in the
`~/.config/containers/systemd` directory.

## Ports for several servers

Several servers on one host need their own pair of ports each (for example 27017
and 17779, 27018 and 17780).\
The game's LAN tab only looks for query ports 27015 to 27020; see
[The server does not show on the LAN tab](README.md#the-server-does-not-show-on-the-lan-tab).

## How compose differs from the quadlet

Compose keeps the configuration the same every time and easy to check or
debug.\
It is the usual way to run a container with Docker; the quadlet is the way
to autostart one with Podman.

`compose.yml` sets:

- `cap_drop: ALL` and `security_opt: no-new-privileges:true`: the same as
  `DropCapability=ALL` and `NoNewPrivileges=true` of the quadlet.
- A named volume `icarus-server` for the game server.
- `${HOME}/Prospects` mounted on the prospects path, with `Z` for SELinux.
- `env_file: icarus.env` for the passwords.
  The file has no passwords and no `DEBUG`.
- No user namespace setting: rootless Docker accepts only `host` for `--userns`,
  so the compose file does not have the quadlet's `UserNS=nomap`.\
  Without `nomap` the container's UID 1000 is the start of your range plus
  999 on the host (590823 for a range that starts at 589824), and
  `prospects-access.sh` needs the option `--compose`.\
  What that costs is in
  [Compose runs without nomap](#compose-runs-without-nomap).

Compose names the volume after the folder it runs in.\
In the folder `icarus-files` it is `icarus-files_icarus-server`, a second
volume next to the quadlet's `icarus-server`, and SteamCMD downloads the game
server again into it.

Rootless Docker takes its ID range from the same `/etc/subuid` line and
maps it the same way as Podman without `nomap`, so the owner the script
sets should fit.

## How the quadlet becomes a unit

The quadlet `icarus.container` becomes the systemd user unit
`icarus.service`.

## How the image update works

What `update-image.sh` does:

1. It pulls the new image and looks into it; without a registry login it
   stops here, and no file has changed.\
   A dry run does this too: the new image is then on disk, with the copy that
   `UserNS=nomap` needs.
2. It sets `Image=` in
   `$HOME/.config/containers/systemd/icarus.container` and adds
   `Timezone=local` when it is missing.\
   Without a `STEAMCMD_UPDATE` line in the unit file, it adds
   `Environment=STEAMCMD_UPDATE=` with the value of a `STEAMCMD_UPDATE` line
   in `icarus.env` (the line moves), otherwise with `Fri`; a weekday only
   when the new image knows weekdays.\
   `--dry-run` shows the change of the unit file and stops after that.
3. It keeps a copy of each file it changes in `$HOME`
   (`icarus.container.bak-<time>`, `icarus.env.bak-<time>`), writes the
   files and reloads systemd.\
   The copy of `icarus.env` holds the passwords and keeps mode 600; remove
   the copies you no longer need.
4. It asks a running server for its players, with the Steam server query on
   the query port of the unit file (`python3` is needed for that).\
   With players it waits for the next autosave (at most 7 minutes,
   `AUTOSAVE_WAIT_MINUTES`), because a stop does not save the game, and then
   restarts it.\
   Without players it restarts at once: a server that had a prospect loaded
   saves it about 30 s after the last player leaves (see
   [How the daily restart works](#how-the-daily-restart-works)).\
   When the query gets no answer, it waits, to be on the safe side.\
   `--now` restarts at once.\
   A stopped server stays stopped, and starts with the new image at its next
   start.
5. It checks that the container runs the new image and has logged its first
   line about SteamCMD, and removes the old image with `podman rmi`.\
   With `UserNS=nomap` that frees about twice the image size (see
   [What the quadlet sets](#what-the-quadlet-sets), `UserNS=nomap`);
   `--keep-old` keeps it.

The screen shows only the log file, a wait for an autosave, the result
line, warnings and errors.\
`--dry-run` also shows the diff of the unit file and a change of
`icarus.env`.

Every step, the diff and the server's first SteamCMD line go to the log
file `$HOME/.local/state/icarus/update-image-<time>.log` (mode 600; the last
10 are kept).

The result line says "no issues found", or "with the warnings above" when
the autosave did not come, the server logged no SteamCMD line, or the old
image could not be removed.

When a step fails or the script is stopped (a failed command, ctrl-c), it
prints the error and the log file, and keeps the old image.\
When it had already changed the files, it also prints the command that puts
the old unit file back.

A run that stopped after writing the files (a failed restart, ctrl-c) can be
run again: it goes on with the restart while the server does not run the new
image.

Podman pulls the image when it is missing, so the registry is needed for the
first start with a new tag.\
A restart with an unchanged tag does not need the registry.\
The server's data stays: the game server is in the volume `icarus-server`,
and the prospects are in `$HOME/Prospects`.

## How the daily restart works

The server can crash now and then.

A daily restart does two things:

- It installs the latest game version when the container runs SteamCMD at
  that start: with the quadlet's `STEAMCMD_UPDATE=Fri` on Fridays only,
  without that setting at every start (see
  [Setting the game update day](README.md#setting-the-game-update-day)).
- It keeps the server's memory use low.

It may also prevent most crashes.
That is not proven.

Before it restarts, it asks the server for its players, with the Steam
server query on the query port of the quadlet (`python3` is needed for
that).\
Without players it restarts at once: a server that had a prospect loaded
saves it about 30 s after the last player leaves (see below).\
With players, or when the query gets no answer, it waits for the server's
next autosave, at most 7 minutes.\
A stop does not save (see
[Starting, stopping and status](README.md#starting-stopping-and-status)).\
So the restart comes right after a save and loses almost nothing.

The save after the last player leaves:

- The server writes the lines `ServerLeaveProspectSession` (players who left
  with `Quit` or `ReturnToCharacterSelect`), then, 30 to 31 s later,
  `RecordToProspectSaveState complete`, not on the autosave schedule.
- Then `Match State Changed from InProgress to LeavingMap` follows, and the
  server returns to the lobby; the game server process keeps running.
- That is known for one or two players and one prospect.\
  For a last player who loses the connection, for three or more players and
  for other prospects the time is not known.
- The 30 s is the quadlet's `SHUTDOWNEMPTYFOR=30`.\
  With a larger value, a restart at once can lose play since the last
  autosave.

So only a restart within about 30 s of the last player leaving can lose play
since the last autosave.\
To see these lines in your own server's journal:

```bash
# WHERE: server host, as the steam user
journalctl --user -u icarus.service -o cat -a |
  grep -E 'ServerLeaveProspectSession|RecordToProspectSaveState complete|LeavingMap'
```

A `LeavingMap` line without a leave before it is a switch from the lobby
into a prospect.

It watches the unit's journal for the line
`RecordToProspectSaveState complete`.\
Without an autosave within the 7 minutes it restarts anyway.\
The steps are in a script that `install-daily-restart.sh` writes to
`$HOME/.local/share/icarus/daily-restart.sh`; run the installer again to
get a new version of it.

Good to know:

- The restart also starts a server that you stopped on purpose. Disable the
  timer during maintenance.
- A restart missed while the host was off is not caught up; a boot starts
  the server anyway.
- A restart does not need the registry: the quadlet names a fixed tag, and
  Podman pulls an image only when it is missing (see
  [Updating the image](README.md#updating-the-image)).
- The timer only runs with
  [linger](README.md#keeping-it-running-after-you-log-out) on; the script
  warns when it
  is off.

## How the game update works

Without this setting the container runs SteamCMD at every start.\
SteamCMD updates the game server and checks all its files, several GB in the
volume `icarus-server`.\
With `STEAMCMD_UPDATE=Fri` it does so only at a start on a Friday, such as
the [daily restart](README.md#restarting-the-server) on Friday.\
On the other days the installed server starts without SteamCMD.\
A server that is not installed yet, in a new volume, is always downloaded.

With compose, the day is the day in UTC: `compose.yml` does not set the
time zone.

At a start with a weekday list or `false`, the log says what happened, in a
line that starts with `--> STEAMCMD_UPDATE=` (see
[Reading the logs](README.md#reading-the-logs)), for example
`--> STEAMCMD_UPDATE=Fri, today is Mon: SteamCMD skipped` on a Monday.\
With `true` there is no such line, only SteamCMD's output.\
A start forced with the file `U` (see
[Force game update](README.md#force-game-update)) has a line of its own.

Good to know:

- The day is the server host's day: the quadlet sets the host's time zone in
  the container (`Timezone=local`).\
  Podman takes it from the host's `/etc/localtime`; without that file the
  container does not start.\
  The log line `--> STEAMCMD_UPDATE=Fri, today is <day>: SteamCMD skipped
  …` or `--> STEAMCMD_UPDATE=Fri and today is <day>: running SteamCMD` shows
  the day the container uses.
- The weekly game update comes on Thursday night or Friday morning, so
  the daily restart on Friday (04:00 by default) gets it.\
  In the maintainer's five years with this game it was sometimes early, but
  never later than that (RocketWerkz is in New Zealand, about 12 hours ahead
  of Europe).\
  Emergency patches during the week are rare; they need
  [Force game update](README.md#force-game-update), because players
  whose game has
  the new version may not be able to join a server that does not.
- Only on the update days does SteamCMD check and repair the game files
  (`validate`).
- The start still waits for DNS (`NETWORK_WAIT`), because the game server
  registers with Steam too.\
  Without SteamCMD the server starts after the wait even without DNS, with a
  warning in the log.

## How the forced update works

The forced update is for an emergency patch during the week, a server that
does not start, or an update that was cut off.

At the start the container sees `U` and runs SteamCMD, whatever
`STEAMCMD_UPDATE` says.\
It removes `U` once SteamCMD has completed, so the next start (such as the
daily restart) follows `STEAMCMD_UPDATE` again.\
When SteamCMD fails, `U` stays, and the start that systemd tries 30 s later
runs SteamCMD again.\
The unit file stays as it is: there is nothing to reload and nothing to set
back.

Your account may create the file: `prospects-access.sh` gave it write
access to the folder with an ACL (see
[Keeping the save games on the host](README.md#keeping-the-save-games-on-the-host)).\
The same ACLs let the container's user delete it.\
`podman unshare touch` creates the file with the same owner as a plain
`touch`.\
The `&&` restarts only when the file was created.

## How the health check works

It shows the host's and the container's memory, the memory mappings of the
server process against `vm.max_map_count`, the uptime and the dates of the
crashes still in the journal.\
It changes nothing.

## How the backup and restore work

The prospects are in `$HOME/Prospects` on the host.\
The files belong to the container's user, a subordinate ID; your account
reads and writes them through the ACLs.\
`podman unshare tar --acls` archives them as that owner, keeps the owners and
the ACLs in the archive, and restores them from it, without root.\
`--numeric-owner` stores the owner as a number: without it, tar stores the
name that the host's `/etc/passwd` gives that number inside
`podman unshare`, and on another host the same name can have another
number.

The game server and the settings are in the volume `icarus-server`, not in
the archive.\
SteamCMD downloads the game server into a new volume at the first start, and
the start writes the settings from the variables again.\
Removing the volume (`podman volume rm`, `podman volume prune`,
`podman system prune --volumes`) deletes the files in it.\
The prospects in `$HOME/Prospects` are not in the volume.

On a restore, the owners and ACLs come back from the archive.

## How the move works

The earlier setup mounted the folder `$HOME/game` with the whole game
server, and its files belonged to UID 1000 of the container (590823 on the
host for a range that starts at 589824).\
The new setup keeps the game server in a volume, and SteamCMD downloads it
there at the first start.

## Why the LAN tab stays empty

Cause: the game broadcasts a server query and the server answers from its own
address.\
The firewalld of the game PC (zone `public` with the default services) does not
recognise that answer as a reply and drops it.\
The game only broadcasts to query ports 27015 to 27020, 26900 to 26905, 4242 and
27215, so choose a query port from 27015 to 27020 for
LAN discovery.

The LAN tab only finds servers on the game PC's own network segment: the
broadcast does not cross a router or NAT.\
A server in a virtual machine behind NAT (for example libvirt's default network)
never shows there, even with port forwards; use
[the favourites](README.md#the-server-is-on-no-list-or-direct-connect-shows-nothing)
for
it.

## What the LAN rule does to the security of the game PC

What the rule does to the security of the game PC:

- What the firewall normally does: it drops unsolicited incoming UDP.\
  It lets an answer in when it recognises it as the reply to a packet the game
  PC sent.
- Why the rule opens it: the server's answer to the broadcast is not
  recognised as a reply, so without the rule it is dropped.
- What it means concretely: any UDP port of the game PC is reachable from
  that one address, when the source port is 27015 to 27020.
- What compensates: the rule is limited to one source address, the LAN
  segment is trusted, and a service on the game PC still needs its own
  authentication.
- The residual risk: source ports are trivially spoofed on the LAN, so a
  host on the segment that uses the server's address can reach any UDP
  service of the game PC with such a packet.
- The alternative: without the rule the LAN tab stays empty.\
  The [favourites](README.md#the-server-is-on-no-list-or-direct-connect-shows-nothing)
  need no firewall change at all.

## Why DIRECT CONNECT shows nothing

After CONFIRM in DIRECT CONNECT the game sends no packet at all to the
address (LAN address and public address, query port).\
A player reports the same on the Steam community forum (a player report, not a
fix):
<https://steamcommunity.com/app/1149460/discussions/2/804595528394547088/>.

## Why the image is twice its size

For `UserNS=nomap`, Podman keeps a copy of the image's files with the IDs
changed for the user namespace, made when the first container with that
setting is created, and stored with the image.\
`podman images` counts that copy, and it uses disk space as well: the image
1.27 (581 MB) showed 1.16 GB after the first container with
`--userns=nomap`.

The copy is kept per image: an older image you keep next to the new one
keeps its copy until `podman rmi` of that image.\
The size doubles here because `build.sh` squashes the image into one
layer; of an image with several layers, `podman images` adds only the
size of the top layer.

## The image

*What is in it, how big it is and the risk of a rebuild.*

The image (`build.sh`, that is `build-buildah-steamcmd-wine.sh`, tag 1.33)
contains:

- Debian forky (testing), slim
- Wine from WineHQ's Debian repository (`dl.winehq.org`, suite forky), package
  `wine-devel`: the newest development release that is not a release
  candidate (no `~rc` in the version).\
  `install-wine.sh` installs it in `/opt/wine-devel`; the image sets `PATH`
  for it, and `winehq-devel` adds links in `/usr/bin`.\
  At tag 1.33 it is `wine-devel` 11.23~forky-1 (`wine-11.23`), a WoW64 build
  that needs no 32-bit Linux libraries.
- the pin: `WINE_VERSION` (an environment variable of `build.sh`, or
  `--build-arg` with the Dockerfile) sets a fixed version, e.g. `11.23~forky-1`
- the debug sections of the 64-bit Windows DLLs of Wine stripped (the tool is
  removed again), the 32-bit Windows DLLs (`i386-windows`) removed, and the
  import libraries (`*.a`, 62 MB) removed: they serve only to build Windows
  programs with `winegcc`, and Debian puts them in a `-dev` package
- `libfontconfig1` and `libfreetype6` installed explicitly: they are Depends
  of Debian's `libwine` and only Recommends of `wine-devel`
- `libgnutls30t64` installed explicitly: Wine's HTTPS (winhttp, schannel)
  loads it at run time, and the game server uses HTTPS.\
  At its start it opens TLS connections to the Steam Web API
  (`api.steampowered.com`), to Steam's servers and to its crash reporting,
  and fetches certificate revocation lists (a network capture, 2026-12-22).\
  Steam's `steamclient64.dll` imports `secur32.dll`, the server executable
  imports `winhttp.dll` (`objdump -p`).\
  Without it the log shows "Failed to load libgnutls, secure connections will
  not be available."
- no scanner, camera, audio, video, Wayland or X11 libraries: `install-wine.sh`
  installs a local package `wine-headless-placeholder` first, which provides
  these package names, so apt installs `wine-devel` without them.
  - `wine-devel` depends on them (libsane1, FFmpeg, GStreamer, PulseAudio,
    ALSA, libgphoto2, Wayland, libX11 and more).\
    libsane1 alone pulls in 134 packages, among them Perl's modules,
    systemd, udev, poppler and gpg.
  - Only optional Wine modules load them (`sane.so`, `winegstreamer.so`,
    `winedmo.so`, `winepulse.so`, `winealsa.so`, `winex11.so`,
    `winewayland.so`, `wineusb.so` and others).\
    ntdll and ws2_32 need only glibc; crypt32, secur32 and winhttp need
    GnuTLS for TLS, which is installed explicitly (above).
  - The package database still lists `wine-devel`, so an image scanner sees
    Wine and its version.\
    It lists `wine-headless-placeholder`, not the libraries it stands in for.\
    A scanner therefore reports no vulnerabilities in them, because they are
    not in the image.
  - The placeholder also satisfies every later package that depends on these
    names.\
    apt then does not install the real library, and the program fails at run
    time.\
    An image built on this one that needs one of them installs it by name
    (`apt-get install libx11-6` installs it with its own dependencies).
  - When forky or WineHQ renames one of these libraries (a new FFmpeg, for
    example), apt installs the real one again and the image grows by about
    340 MB.\
    `install-wine.sh` checks for that after the install.\
    It stops the build with an ERROR line that lists the libraries.\
    Their new names then go into the placeholder's `Provides`.
  - A game server opens no window, plays no sound and uses no scanner.\
    Wine logs once that the USB driver (`wineusb`) could not start, which does
    no harm.
  - The Windows DLLs of Wine stay complete.\
    The server executable imports Direct3D 9 and 11, DXGI, the D3D compiler,
    OpenGL and DirectSound (`objdump -p`, 2026-12-22); without those DLLs it
    would not load.
- no `gpg`: `install-wine.sh` installs it for the key check and removes it
  again
- the WineHQ key, downloaded at build time: the file must hold exactly one
  key, with the fingerprint `D43F 6401 4536 9C51 D786 DDEA 76F1 A20F F987 672F`,
  otherwise the build stops (apt would trust every key in the file)
- the package database (`/var/lib/dpkg`), so that an image scanner can see
  the packages
- one squashed layer
- the user `steam` with UID and GID 1000, set explicitly, and
  `runsteamcmd.sh` as entrypoint
- the folder `/home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects`,
  owned by `steam`: the mount point of the prospects folder
- the host files in `/opt/icarus/host` (see
  [Getting the server setup onto the host](README.md#getting-the-server-setup-onto-the-host))

The mount point is in the image because Podman otherwise creates the missing
folders in the volume as root, and SteamCMD cannot write there (state
`0x602`).

Tag 1.27 is a rebuild with newer Debian packages.\
Tag 1.28 adds `update-image.sh` to `/opt/icarus/host` (a first version);
tag 1.29 has the version with the rerun fix and the player check.\
Tag 1.30 adds the file `U` (see
[Force game update](README.md#force-game-update)).\
Tag 1.31 has `update-image.sh` with short screen output and a log file (see
[How the image update works](#how-the-image-update-works)).\
Tag 1.32 is a rebuild with newer Debian packages.\
Tag 1.33 takes Wine from WineHQ (`wine-devel` 11.23) instead of Debian.

Size of tag 1.33:

- 464.3 MB uncompressed: 464311538 bytes with the buildah script and 464315208
  bytes with the Dockerfile and `--squash-all` (`podman image inspect`)
- 802.4 MB without the placeholder package: the libraries it leaves out (see
  [The image](#the-image)) take 338 MB
- smaller than tag 1.26 (578.8 MB, Debian's Wine), although WineHQ's Windows
  DLLs are bigger than Debian's (`x86_64-windows` is 280 MB after the strip)

Size of tag 1.26:

- 578.8 MB uncompressed (578839262 bytes, `podman image inspect --format
  '{{.Size}}'`)
- the image before (tag 1.25): 572.1 MB uncompressed and 196.2 MB
  compressed (`podman save | gzip -c | wc -c`)
- the image before that (Debian trixie, Wine 10, not stripped): 1034.6 MB
  uncompressed and 327.8 MB compressed

Risk: forky is Debian testing, so a later rebuild can get different package
versions or fail.

A new development release of Wine can also bring a regression.\
A build with `build.sh` takes the newest release.\
A build of the Dockerfile builds with `--no-cache` (README and
`build-docker-steamcmd-wine.sh`): with cached layers it would keep the old
Wine and Debian packages.\
To go back, use the previous image tag, or build with `WINE_VERSION` set to the
last good version.

### Why Wine comes from WineHQ

Wine upstream has no maintained stable branch since 10.0 (WineHQ wiki, page
[Stable-Rules](https://gitlab.winehq.org/wine/wine/-/wikis/Stable-Rules):
"There is no longer a maintained Stable branch starting with 10.0").\
The last maintenance releases were 7.0.1 and 7.0.2, 8.0.1 and 8.0.2, and 9.0.1
(tags in
[the Wine repository](https://gitlab.winehq.org/wine/wine/-/tags)).\
So fixes, security fixes included, reach only the development releases (every
two weeks) and the yearly x.0 release.

Debian testing (forky) gets security fixes only through new versions from
unstable, and they "may lag behind" (Debian
[security FAQ](https://www.debian.org/security/faq), "How is security handled
for testing?").\
Its Wine package moved from 11.0 straight to 12.0~rc2 on 2026-12-22 (see
[the Debian package tracker](https://tracker.debian.org/pkg/wine)).

Fedora does what this image does: Fedora 45 ships the newest development
release, wine 11.23 (see
[the Fedora package](https://src.fedoraproject.org/rpms/wine), branch f45).

Debian trixie (stable) has Wine 10.\
Its amd64 package has no 32-bit Windows DLLs (not a WoW64 build; checked in
the package contents).

## Why a stop does not save

*The game gets a Ctrl-C from Wine and ends without saving.*

The quadlet stops the container with `SIGINT` (`StopSignal=SIGINT`); the
server then ends within about 2.5 seconds, but without the save that
`SaveGameOnExit` stands for.\
Podman still kills it if it takes longer than its default 10 seconds (left
as it is on purpose: the stop takes about 2.5 seconds); that is a `failed`
unit with exit status `137`, as before.\
After a normal stop the unit is `inactive`: the quadlet counts the exit
status `58` of that end as success (`SuccessExitStatus=58`).\
Any other end of the server, a crash for example, still counts as a
failure; an end with `58` that nobody asked for would show as a success.\
`Restart=always` restarts the server after any end except a stop.

To lose less on a planned stop, stop right after an autosave: wait for the
line `RecordToProspectSaveState complete` in the log (see
[Reading the logs](README.md#reading-the-logs)).\
The daily restart does that by itself when players are on the server.\
A stop while the server writes a save may leave the prospect file
incomplete; waiting for that line also avoids that.

Why a stop does not save, from one measurement (one prospect, one player;
[TESTING.md](TESTING.md#what-was-tested-by-test-system), entry "Test VM,
2026-12-04") and Wine's source:

- `SIGINT`: the server ended after 2.5 seconds with exit status `58`, the last
  byte of `0xC000013A` (`STATUS_CONTROL_C_EXIT`).\
  Wine 11.0, the version in the image when this was measured, turns `SIGINT`
  into a Ctrl-C event for the Windows program (`int_handler` in
  [`dlls/ntdll/unix/signal_x86_64.c`](https://gitlab.winehq.org/wine/wine/-/blob/wine-11.0/dlls/ntdll/unix/signal_x86_64.c)).\
  It passes the event to the program's handlers and last to its own default
  handler, which ends the process with exactly that code (`CtrlRoutine` and
  `default_ctrl_handler` in
  [`dlls/kernelbase/console.c`](https://gitlab.winehq.org/wine/wine/-/blob/wine-11.0/dlls/kernelbase/console.c)).\
  So the game has no handler that takes the Ctrl-C and shuts down by
  itself.\
  The prospect file kept its checksum and time, and the log showed no save.\
  Wine's source is cited because no Wine documentation describes this.
- Podman's default signal, `SIGTERM`, which the quadlet used before: it had no
  effect, so every stop ended in a kill after 10 seconds (exit status `137`, the
  unit `failed`).\
  Wine 11.0 sets no handler for `SIGTERM` (same file), and the main process of
  a container, PID 1 there, gets only signals it has a handler for
  ([pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html)).

## Why the Wine prefix is not kept

*A fresh Wine configuration at every start, on purpose.*

Wine keeps its configuration (the Wine prefix) in `/home/steam/.wine`.\
That folder is not on a volume: the image has it empty, and Wine sets up a
new prefix in it when the server starts.\
This is intentional.\
Problems with Wine that occurred during the operation of this server went away
after the prefix was created again, so the quadlet starts with a fresh one every
time.\
Do not put `/home/steam/.wine` on a volume to save time at the start.

How fresh it is depends on how the container runs:

- **Quadlet:** Podman removes the container when it stops, so every start,
  restart and daily restart gets a new prefix.\
  Quadlet adds `--rm` to `podman run` itself (`ConvertContainer` in
  [`pkg/systemd/quadlet/quadlet.go`](https://github.com/containers/podman/blob/v6.1.3/pkg/systemd/quadlet/quadlet.go),
  "On clean shutdown, remove container"; the same since at least v5.0.0).\
  Podman's documentation does not mention it.\
  This is from the source.
- **Compose:** `compose down` removes the container, and the next `compose up`
  gets a new prefix.\
  `compose up -d` after a change to `compose.yml` or the image tag creates the
  container again, so that also gives a new prefix.\
  `compose stop` and `compose restart` keep the container, and with it the old
  prefix.\
  So does a restart by the engine (`restart: unless-stopped` in
  `compose.yml`): after a crash, after the host boots, or after the server
  ends itself.

## Why the container user is UID 1000

### In short

The problem: in a rootless container the user `steam` is not your account.\
It is a subordinate user ID of your account, and the folder with the
prospects must belong to exactly that ID.

The solution: the image sets the UID and GID of `steam` to 1000 explicitly,
and `prospects-access.sh` uses the host IDs that follow from 1000.

### Where 1000 comes from

- `useradd` without a number takes the lowest free UID from `UID_MIN` in
  `/etc/login.defs`.\
  In the image's `/etc/login.defs` `UID_MIN` is 1000.
- The Debian base image has no user at or above that number, so `steam`
  became 1000 without being set.
- The image sets it explicitly now (`groupadd --gid 1000`, `useradd --uid 1000
  --gid 1000`), so a change in the base image cannot move it.\
  `id steam` in the image prints `uid=1000(steam) gid=1000(steam)`.

### Which ID that is on the host

The IDs come from `/etc/subuid` and `/etc/subgid` of your account, not from a
search for free IDs.\
The numbers below are an example for a range that starts at 589824.

- With `UserNS=nomap` (the quadlet), container UID *n* is the start of the range
  plus *n*: 1000 is 590824 on the host.\
  In `podman unshare` it is 1001.
- Without `nomap` (compose), container UID *n* is the start plus *n − 1*: 1000
  is 590823 on the host.\
  In `podman unshare` it is 1000.
- `prospects-access.sh` uses 1001, and with `--compose` 1000.

## Compose runs without nomap

*The compose file leaves out one of the quadlet's protections, because rootless
Docker cannot use it.\
What that costs, what still protects, and how to turn it on with Podman.*

**What `nomap` does.**\
A rootless container runs in a user namespace: the IDs inside it are mapped to
IDs of your account on the host.\
In Podman's default mapping, root in the container (UID 0) is your account
itself, and the other IDs come from your range in `/etc/subuid`.\
`--userns=nomap` (quadlet: `UserNS=nomap`) leaves your account out of that
mapping, so no process or file in the container can be your account.

**Why the compose file does not set it.**\
The compose file is there mainly for Docker users, and rootless Docker accepts
only `host` for `--userns`
([`docker run --userns`](https://docs.docker.com/reference/cli/docker/container/run/)).

**What that means.**\
The game runs as UID 1000 in both cases, which is a subordinate ID on the host
(for example 590823 with compose), not your account.\
What changes is UID 0 in the container: without `nomap` it is your
account.\
A process in the container that became UID 0 would act on the host with
your account's rights, on what it can reach: the mounted prospects folder,
and after an escape from the container also your account's other files and
its other containers.\
With `nomap` it would be an ID that owns nothing on the host.

**What compensates** (see
[Checking that it runs rootless](README.md#checking-that-it-runs-rootless)):

- the container's process runs as UID 1000, not as root;
- `cap_drop: ALL`: no capabilities (`capeff` `none`);
- `no-new-privileges`: no way to gain rights through a setuid program, so
  the process cannot become UID 0 that way;
- SELinux `container_t` (on a host with SELinux enforcing): the process may
  use only the container's own files and the folder relabelled with `Z`.

**What remains.**\
A bug in the kernel or the container runtime that gives the process UID 0 in the
container despite these controls would give it your account's rights.\
On a host without SELinux the last control is missing as well.

**Turning it on.**\
With Podman, add `userns_mode: nomap` to the service in `compose.yml`, and run
`./prospects-access.sh` without `--compose` (the container's user is then the
same host ID as with the quadlet), and check it as in
[Checking that it runs rootless](README.md#checking-that-it-runs-rootless).\
Docker refuses the file then.\
Or use the quadlet, which sets it.

## Why the docker group is root on the build machine

*What the `docker` group gives a build user, what remains, and how to undo
it.*

Docker's socket belongs to root and the `docker` group.\
That group is the control that keeps regular users away from a daemon that runs
as root.\
A member of the group can tell that daemon to start a container with the host's
root folder mounted, and so change any file on the build machine: Docker's
[Docker daemon attack surface](https://docs.docker.com/engine/security/#docker-daemon-attack-surface)
says that such a container "can alter your host filesystem without any
restriction".\
This needs no sudo, so there is no password prompt and no entry in the sudo
log.\
Docker's post-installation page says it plainly: "The `docker` group grants
root-level privileges to the user"
([Manage Docker as a non-root user](https://docs.docker.com/engine/install/linux-postinstall/)).\
So:

- add only an account you would trust with root on that machine, and only
  on a build machine; on the server host use Podman or rootless Docker;
- nothing compensates for it on the machine itself: whoever takes over that
  account, through a leaked SSH key or any program run as that user, has
  root on the build machine;
- to undo it, take the user out of the group
  (`sudo gpasswd -d <build user> docker`, then log out and in) and use
  rootless Docker; that costs the setup in
  [Building with rootless Docker](README.md#building-with-rootless-docker).

## What this setup does not protect

*Limits of the rootless setup that the hardening does not change.*

- **The admin password is plain text.**\
  The game reads `AdminPassword` from `ServerSettings.ini` in the volume; the
  script writes it there.\
  Anyone who can use the steam account can read it (with `podman unshare`
  or `podman exec`), and so can the game server itself.\
  `icarus.env` (mode 600) keeps it out of the unit file and the
  repository, not out of the volume.
- **The image downloads the game server at every start by default.**\
  SteamCMD downloads or updates the game server from Steam when the container
  starts; the image pins no version and no checksum of it.\
  The unit file and `compose.yml` set `STEAMCMD_UPDATE=Fri`: SteamCMD then
  downloads only on Fridays and for a new volume.\
  The image trusts Steam and SteamCMD for what runs.\
  The image offers no pinned version, for three reasons (owner,
  2026-12-02):
  - By default Steam updates a game client to the latest version before it
    starts, so the server must be on the latest version too.
  - Every player already trusts Steam: the game client does not run
    without it, so a pin would not remove that trust.
  - The goal is an image as small as possible.\
    The game server is not in the image (464.3 MB at tag 1.33, see
    [The image](#the-image)); in the volume it takes about 10 GB.
- **A start needs DNS and Steam.**\
  When SteamCMD runs at a start, the container first waits until Steam's
  servers resolve (`NETWORK_WAIT`, 120 s).\
  If they do not, it exits without touching the installation; with the quadlet,
  systemd starts it again 30 s later (`RestartSec`), with compose the engine's
  `restart: unless-stopped` does.\
  When SteamCMD does not run at that start (`STEAMCMD_UPDATE`), the installed
  server starts after the wait anyway.\
  At boot, this covers a DNS server that starts after the user units (for
  example a local BIND), which a user unit cannot wait for.\
  Without the wait, SteamCMD would fail, and after its second failure the script
  would delete the installation (everything but the prospects and the logs),
  which then has to be downloaded again.\
  A host where that name never resolves (DNS only through `/etc/hosts`, a
  filtering resolver) sets `NETWORK_WAIT=0`.\
  The check is for DNS only: when Steam itself fails after DNS works, the
  clean-up after the second failure still runs.
- **No limit on outgoing traffic.**\
  The container may connect to any address the host can reach; the hardening
  does not restrict that.
- **The game ports are open to every network the firewall zone allows.**\
  The quadlet publishes 17777/udp and 27015/udp on all host addresses;
  firewalld decides who reaches them
  ([Letting players in through the firewall](README.md#letting-players-in-through-the-firewall)).
- **The host account that runs the container owns everything.**\
  This is the account on the server host (`steam` in the README, see
  [Creating the account that runs the server](README.md#creating-the-account-that-runs-the-server)),
  not the user `steam` inside the container.\
  Anyone who can use that host account can stop, change or delete the server
  and the prospects.\
  Protect it like an administrator account.
