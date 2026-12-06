# Rootless Icarus Dedicated Server

## TL;DR

A rootless Podman container that runs the Windows Icarus dedicated server under
Wine, so that no part of the server runs as root.\
A systemd user unit (a quadlet) starts it at boot and restarts it after a
crash.\
A timer can restart it every day, which also installs the latest game version.

What it takes:

- A server host: Linux with systemd, rootless Podman, firewalld, `setfacl`
  (package `acl`) and `machinectl` (package `systemd-container`, often not
  installed by default), a regular user to run the container, and enough space
  in that user's home directory for the server's files.\
  The server host needs no git checkout and no build tools: it pulls the image
  from your registry, and the files it needs come out of the image.
- A build machine with buildah to build the image (with `build.sh`), and
  Podman to push it, and a registry the server host can pull it from.
- Two UDP ports open on the server host: 17777 (game) and 27015 (query).

To do this you need to:

1. [Build the image](#building-the-image) on a build machine with
   `build.sh`, and push it to your registry.
2. [Prepare the server host](#preparing-the-server-host): the account, the
   server setup from the image, the savegames folder, and optionally a
   harder account.
3. [Run the server](#running-the-server): quadlet, linger, firewall, and a
   check that it runs rootless.

## Contents

- [Where this project comes from](#where-this-project-comes-from)
- [Where each step runs](#where-each-step-runs)
- [Building the image](#building-the-image)
  - [What you need to build](#what-you-need-to-build)
  - [Build and push the image](#build-and-push-the-image)
  - [Other ways to build](#other-ways-to-build)
- [Preparing the server host](#preparing-the-server-host)
  - [Create the account that runs the server](#create-the-account-that-runs-the-server)
  - [Open a shell as the steam user](#open-a-shell-as-the-steam-user)
  - [Get the server setup onto the host](#get-the-server-setup-onto-the-host)
  - [Keep the savegames on the host](#keep-the-savegames-on-the-host)
  - [Make the steam account harder to misuse (optional)](#make-the-steam-account-harder-to-misuse-optional)
- [Running the server](#running-the-server)
  - [Start at boot with a quadlet](#start-at-boot-with-a-quadlet)
  - [Keep it running after you log out](#keep-it-running-after-you-log-out)
  - [Let players in through the firewall](#let-players-in-through-the-firewall)
  - [Start with compose instead](#start-with-compose-instead)
  - [Check that it runs rootless](#check-that-it-runs-rootless)
- [Maintaining the server](#maintaining-the-server)
  - [Start, stop and status](#start-stop-and-status)
  - [Update to a new image](#update-to-a-new-image)
  - [Restart the server every day](#restart-the-server-every-day)
  - [Start without updating the game](#start-without-updating-the-game)
  - [Check the server health](#check-the-server-health)
  - [Back up the savegames](#back-up-the-savegames)
  - [Restore the savegames](#restore-the-savegames)
  - [Move from the earlier setup](#move-from-the-earlier-setup)
- [Troubleshooting](#troubleshooting)
  - [Read the logs](#read-the-logs)
  - [The server does not show on the LAN tab](#the-server-does-not-show-on-the-lan-tab)
  - [The server is on no list, or DIRECT CONNECT shows nothing](#the-server-is-on-no-list-or-direct-connect-shows-nothing)
  - [The container stops when I log out](#the-container-stops-when-i-log-out)
  - [The container does not start](#the-container-does-not-start)
  - [A new prospect is not saved](#a-new-prospect-is-not-saved)
- [Reference](#reference)
  - [Environment variables](#environment-variables)
  - [The image](#the-image)
  - [Why the Wine prefix is not kept](#why-the-wine-prefix-is-not-kept)
  - [Why the container user is UID 1000](#why-the-container-user-is-uid-1000)
  - [Compose runs without nomap](#compose-runs-without-nomap)
  - [Why the docker group is root on the build machine](#why-the-docker-group-is-root-on-the-build-machine)
  - [What this setup does not protect](#what-this-setup-does-not-protect)
  - [What was tested](#what-was-tested)

## Where this project comes from

*Why it runs rootless, and why under Wine.*

Because I hate running containers as root I created a rootless configuration.\
The Icarus dedicated server is a Windows program; it runs here under Wine,
so it needs no Windows machine.

## Where each step runs

*Every command and action names the machine and the account it runs as.*

Every command and action says where it is done: a first line `# WHERE: <place>`
in a shell block, or a line `**Where:** <place>` before a step that is not a
shell command.\
The places are:

- server host, as root
- server host, as an administrator (sudo)
- server host, as the steam user (the account that runs the container; see
  [Open a shell as the steam user](#open-a-shell-as-the-steam-user))
- server host, as the account that runs rootless Docker (compose with Docker
  only)
- build machine, as a regular user
- build machine, as an administrator (sudo) (Docker only)
- game PC, as root, or with sudo (the Linux PC that runs the game client)
- Steam application (the Steam client window on the game PC, not the Icarus
  game)
- in the game (the Icarus client)

## Building the image

*Build the container image once, on a machine that is not the server host,
and push it to your registry.*

Build on a development system, so that the system that runs the container
has no build tools that can be exploited.\
The server host only pulls the image.

The build needs no extra rights with Podman or rootless Docker: a regular user
builds the image without `--cap-add`, `--device` or a label option (see
[Other ways to build](#other-ways-to-build)).\
Docker's `docker` group is different: it makes the user root-equivalent, see
[Why the docker group is root on the build machine](#why-the-docker-group-is-root-on-the-build-machine).

> If you must build on the server host, use a different account than the one
> that runs the container, with Podman or rootless Docker, never the `docker`
> group.

### What you need to build

*The tools and the space for a build.*

- buildah, to build with `build.sh` (the tested way)
- Podman, to push the image to the registry
- Podman or Docker, for the alternatives under
  [Other ways to build](#other-ways-to-build) (Docker also needs
  `docker-buildx`, and rootless Docker or the `docker` group, see there)
- enough space to build the image
- a regular user with subordinate IDs (`/etc/subuid` and `/etc/subgid`):
  `useradd` creates them for a new user, see
  [Create the account that runs the server](#create-the-account-that-runs-the-server)

Check the user's lines (for more, see the
[rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md)):

```bash
# WHERE: build machine, as a regular user
grep "^$USER:" /etc/subuid /etc/subgid
```

### Build and push the image

*Three steps: set the name and tag, build one squashed image with buildah,
and push the tag.*

The build was tested (see [What was tested](#what-was-tested)).\
The push to a registry was not tested: the test moved the image to the test
server host with `podman save` and `podman load`.

`build.sh` is a symlink to `build-buildah-steamcmd-wine.sh`.\
Edit `build-buildah-steamcmd-wine.sh` itself, or use an editor that keeps
the symlink.\
An editor or `sed -i` that writes a new file replaces the symlink with a
regular file.\
In the examples the registry is `registry.example.com:5000`, the image is
`library/icarus-dedicated-server` and the tag is `1.29`.\
Use your own registry and tag.

**Step 1: set the image name and the tag.**

**Where:** build machine, as a regular user, in an editor: at the top of
`build-buildah-steamcmd-wine.sh` (`build.sh`), the line with `IMAGE_TAG`
becomes (your new tag):

```bash
IMAGE_TAG="1.29"
```

`IMAGE_NAME` is your own registry and image name.\
The script's default is
`registry.example.com:5000/library/icarus-dedicated-server`.\
Change the default once in the script, or set it in the environment of the
build (step 2), e.g.:

```bash
export IMAGE_NAME="registry.example.com:5000/library/icarus-dedicated-server"
```

**Step 2: build the image.**

The script builds the image with buildah as one squashed layer.\
It tags the image `${IMAGE_NAME}:${IMAGE_TAG}`, and also
`${IMAGE_NAME}:latest` (unless `IMAGE_TAG` is `latest`).\
The `:latest` tag is not used: the quadlet names a fixed tag, and you do not
need to push `:latest`.

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
./build.sh
```

**Step 3: push the tag.**

Log in to your registry, then push the image under its tag.\
The server host takes it when you change the tag in its `Image=` line (see
[Update to a new image](#update-to-a-new-image)).

```bash
# WHERE: build machine, as a regular user
podman login registry.example.com:5000
podman push registry.example.com:5000/library/icarus-dedicated-server:1.29
```

### Other ways to build

*The Dockerfile with `podman build`, and a script that builds with Docker.\
`podman build` tested as a regular user; the script tested with Docker on
Ubuntu 26.10, with rootless Docker and through the `docker` group, not with
Podman.*

#### Build with Podman from the Dockerfile

The Dockerfile with `podman build`:

- No `--cap-add`, no `--device /dev/fuse` and no `--security-opt` label
  option are needed (tested: built as a regular user without them, with
  Podman 6.1.3 on Fedora 45).
- `-t` applies the tag.
- `--squash-all` is optional: it makes one layer, which gives a smaller
  image.

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
podman build -t registry.example.com:5000/library/icarus-dedicated-server:1.29 -f Dockerfile --squash-all .
```

#### Build with Docker

A regular user cannot use Docker by default: the script then stops with
`permission denied while trying to connect to the docker API at
unix:///var/run/docker.sock`.\
Docker's daemon runs as root, and only root and the `docker` group may use its
socket.\
There are two ways, both tested:
[Build with rootless Docker](#build-with-rootless-docker) (recommended) and
[Build through the docker group](#build-through-the-docker-group).

Install Docker and BuildKit first.\
Ubuntu packages BuildKit separately as `docker-buildx`; without it Docker prints
`DEPRECATED: The legacy builder is deprecated and will be removed in a future
release` and uses its legacy builder (a build with that builder was not tested).

```bash
# WHERE: build machine, as an administrator (sudo)
sudo apt-get install docker.io docker-buildx
```

This also starts Docker's system daemon, which runs as root, and enables it
at boot.

The script `build-docker-steamcmd-wine.sh` builds with Podman or, when Podman is
not installed, with Docker.\
It has no switch: on a machine with Podman installed it always builds with
Podman, so to build with Docker use a machine without Podman, and check that the
script's first line of output is `Using container engine: docker`.\
Set up one of the two ways below first.\
Set `IMAGE_TAG` at the top first, and `IMAGE_NAME` as for the buildah script
(the default at the top, or in the environment).\
It tags only the tag you set.

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
./build-docker-steamcmd-wine.sh
```

With Podman, push the image as in step 3 above.\
With Docker (not tested: the test did not push), log in to your registry and
push the tag:

```bash
# WHERE: build machine, as a regular user
docker login registry.example.com:5000
```

```bash
# WHERE: build machine, as a regular user
docker push registry.example.com:5000/library/icarus-dedicated-server:1.29
```

The script does not squash:\
Docker's builder (BuildKit) ignores `--squash` and prints a warning that it was
removed.\
The Docker image keeps its 5 layers: 204 MB compressed, about 600 MB unpacked
(the sum of the layers in `docker history`), against 578.8 MB for the squashed
Podman image.\
Squashing it afterwards (`docker export` of a container and `docker import`) was
tried and gave 203 MB compressed, and it loses the image's settings, all
environment variables included, so it is not used.

Both builds gave the user `steam` with UID 1000 in the image.

##### Build with rootless Docker

The build user runs a Docker daemon of its own, in its own account, with its
subordinate IDs; the build needs no root.\
This is Docker's
[rootless mode](https://docs.docker.com/engine/security/rootless/).\
The cost: a few more packages, a daemon per user, and the setup below.\
Install the extra packages (the set that was tested; `uidmap` gives `newuidmap`
and `newgidmap`):

```bash
# WHERE: build machine, as an administrator (sudo)
sudo apt-get install rootlesskit uidmap dbus-user-session slirp4netns
```

Let the build user's daemon keep running when that user is not logged in
(the test ran with this on; without it the daemon stops at the user's last
logout):

```bash
# WHERE: build machine, as an administrator (sudo)
sudo loginctl enable-linger <build user>
```

Then set up the daemon of the build user, from a login session of that user (an
SSH or desktop login, so that `XDG_RUNTIME_DIR` is set; the tool stops when it
is not).\
The tool also stops when the user can reach the system daemon, for example as a
member of the `docker` group.\
The path is that of Ubuntu's `docker.io` package; with Docker's own packages the
tool comes with `docker-ce-rootless-extras` (Docker's documentation; not
tested):

```bash
# WHERE: build machine, as a regular user
/usr/share/docker.io/contrib/dockerd-rootless-setuptool.sh install
```

It creates the Docker context `rootless` and makes it the current one, so
`docker` and the script use the user's own daemon.\
Check it:

```bash
# WHERE: build machine, as a regular user
docker info --format '{{.SecurityOptions}}'
```

The output contains `name=rootless`.\
Ubuntu restricts unprivileged user namespaces with AppArmor
(`kernel.apparmor_restrict_unprivileged_userns` is `1`); with these packages no
AppArmor change was needed (Ubuntu's `apparmor` package has a profile
`/etc/apparmor.d/rootlesskit`).

> If nobody on the machine uses the system daemon, Docker's rootless page
> suggests switching it off (not tested):
>
> ```bash
> # WHERE: build machine, as an administrator (sudo)
> sudo systemctl disable --now docker.service docker.socket
> ```

##### Build through the docker group

Use Docker's system daemon, which runs as root.\
Read
[Why the docker group is root on the build machine](#why-the-docker-group-is-root-on-the-build-machine)
first: the group makes the user root-equivalent.\
Add the build user to the group, then log out and in again so the group applies:

```bash
# WHERE: build machine, as an administrator (sudo)
sudo usermod -aG docker <build user>
```

## Preparing the server host

*Create the account that runs the container, get the server's setup out of
the image, prepare the folder for the savegames and, if you want, make the
account harder to misuse.*

### Create the account that runs the server

*A regular user with a locked password runs the container.*

The user ID (UID) and the group ID (GID) of the user on the server host do
not matter for the container: the IDs inside the container come from the
account's subordinate ID range (see
[Why the container user is UID 1000](#why-the-container-user-is-uid-1000)).

This tutorial assumes Fedora Linux and a user called steam with a regular
home and a locked password.

> I choose to name the user **on the server host** steam, this is a random
> name that just happens to be the same as the user **in the container**.\
> You might as well call it qwerty, just make sure you issue all the
> commands as the user qwerty after that.

```bash
# WHERE: server host, as root
useradd -m steam
```

Without `--password`, `useradd` leaves the password locked
([useradd(8)](https://man7.org/linux/man-pages/man8/useradd.8.html#OPTIONS):
"Without this option, the new account will be locked and with no password
defined, i.e. a single exclamation mark in the respective field of
/etc/shadow").\
Tested on 2026-12-05 with Fedora 45's shadow-utils 4.20.0, on a copy of the
account files under `/tmp`: `useradd` wrote `!`, and `passwd --status` showed
`L`.\
Check it:

```bash
# WHERE: server host, as root
passwd --status steam
```

The second field is `L` or `LK` for a locked password (see
[Make the steam account harder to misuse (optional)](#make-the-steam-account-harder-to-misuse-optional)).

`useradd` also creates the lines for the new user in `/etc/subuid` and
`/etc/subgid` when `/etc/subuid` exists, as on Fedora and RHEL.\
Tested: `useradd -m steam` on Fedora 45 gave `steam:589824:65536` in both
files.\
Check them:

```bash
# WHERE: server host, as root
grep "^steam:" /etc/subuid /etc/subgid
```

An account without a line in these files gets one with `usermod
--add-subuids <first>-<last> --add-subgids <first>-<last> <user>`, with a
range that overlaps no other line in the file.

> If that account has used Podman before, Podman then has to pick up the new
> range (not tested here):
>
> ```bash
> # WHERE: server host, as the steam user
> podman system migrate
> ```

For details see the
[rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md).

### Open a shell as the steam user

*Reach the account from an administrator account, also when it has no login
shell.*

The steps below that say "as the steam user" run in a shell of that account.\
An administrator with sudo opens one with `machinectl`, which comes with the
package `systemd-container`.\
That package is often not installed by default.\
It was missing on both test VMs of 2026-12-04, Fedora 45 (cloud image) and
Ubuntu Server 26.10 (see [What was tested](#what-was-tested)).\
Install it first:

```bash
# WHERE: server host, as an administrator (sudo)
sudo dnf install systemd-container
```

Then open the shell:

```bash
# WHERE: server host, as an administrator (sudo)
sudo machinectl shell steam@ /bin/bash
```

Leave the shell with `exit`.\
The shell has the account's systemd user session, so `systemctl --user` and
`podman` work in it.

To run one `systemctl --user` command from the administrator account
without a shell, name the account with `-M`:

```bash
# WHERE: server host, as an administrator (sudo)
sudo systemctl --user -M steam@ status icarus.service
```

Both commands above work with the account's shell set to `nologin` (see
[Make the steam account harder to misuse (optional)](#make-the-steam-account-harder-to-misuse-optional)).\
They were tested as shown, and in the forms used by scripts; the details
are in [What was tested](#what-was-tested).

#### Why machinectl and not sudo su

*A full session of the account, in one line.*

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
  shell is `nologin` (all measured, see [What was tested](#what-was-tested)).
- It is one line.\
  There are no variables to type, so fewer chances for a typo.\
  A `$UID` in such a variable, for example, is expanded by the
  administrator's shell before `su` runs, so it gives the administrator's
  UID, not the steam user's.

### Get the server setup onto the host

*The image carries the quadlet, the compose file and the scripts the server host
needs.\
One command unpacks them.*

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
The first block logs in and pulls the image, the second one runs the image
once with `tar` as its command, writes the folder as a tar stream, and
unpacks it on the host.\
The container runs with the same hardening as the server, and `--rm` removes
it afterwards.\
In the examples the image is
`registry.example.com:5000/library/icarus-dedicated-server:1.29`: use your
registry and tag.

```bash
# WHERE: server host, as the steam user
# Directory: any
podman login registry.example.com:5000
podman pull registry.example.com:5000/library/icarus-dedicated-server:1.29
```

```bash
# WHERE: server host, as the steam user
# Directory: any
mkdir -p $HOME/icarus-files
podman run --rm --userns=nomap --cap-drop=ALL --security-opt=no-new-privileges --entrypoint tar registry.example.com:5000/library/icarus-dedicated-server:1.29 -c -C /opt/icarus/host . | tar -x -C $HOME/icarus-files
```

The files are now in `$HOME/icarus-files`.

The quadlet and the compose file name the example registry in `Image=` and
`image:`: change that to your own (see
[Start at boot with a quadlet](#start-at-boot-with-a-quadlet)).

### Keep the savegames on the host

*A folder in the steam account's home holds the savegames, so that you can
back them up and restore them yourself.*

> Coming from the earlier setup with the folder `$HOME/game` (image 1.25)?\
> Follow [Move from the earlier setup](#move-from-the-earlier-setup) instead
> of the steps here and of
> [Start at boot with a quadlet](#start-at-boot-with-a-quadlet).\
> It prepares the folder, moves your prospects, replaces the old quadlet and
> starts the server.

A prospect is the world you play in the game.\
The game saves its prospects in
`Icarus/Saved/PlayerData/DedicatedServer/Prospects` in the container.\
The quadlet mounts the folder `Prospects` in the home directory of the steam
user on that path.\
`prospects-access.sh` prepares the folder.

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./prospects-access.sh
```

It prints `…/Prospects: read and write for you and for the container's user`
and the host ID of the container's user.\
Run it as the steam user, not as root.\
Run it again after you copy files into the folder, and when you switch
between the quadlet and compose (for compose use `--compose`, see
[Start with compose instead](#start-with-compose-instead)).\
Running it again does no harm.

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
The host ID is the start of your range plus 1000: 590824 for the range that
starts at 589824, the measured value of the test.\
The explanation is in
[Why the container user is UID 1000](#why-the-container-user-is-uid-1000).

The container's user must own the folder.\
Tested on 2026-12-02, joining from the game client: with the folder owned by
the steam account (`nobody` inside the container) and write access only
through an ACL, creating a prospect from the game did nothing.\
Wine could write a file there, so it is not plain write access that was
missing.\
With the container's user as owner it worked.

### Make the steam account harder to misuse (optional)

*Optional: make the account that runs the container harder to use for
anything else.*

This is optional!!\
You could make the steam user more secure if you do the following,
but this makes using the account a bit more difficult.

Modify the user to use the nologin shell (replace steam with the regular
user name you used):

```bash
# WHERE: server host, as root
usermod -s /sbin/nologin steam
```

To undo this:

```bash
# WHERE: server host, as root
usermod -s /bin/bash steam
```

With the nologin shell you reach the account as described in
[Open a shell as the steam user](#open-a-shell-as-the-steam-user): the
commands `machinectl shell` and `systemctl --user -M` work with it (tested).

Do not set a password on the account when you create the user.\
If you did set a password, lock it (as root):

```bash
# WHERE: server host, as root
passwd --lock steam
```

Do not use `passwd --delete`.\
It makes the password empty, not disabled.\
With an empty password the account may be logged in to without one
(depending on the PAM `nullok` option).

Check the state (as root) with `passwd --status steam`:

- `L` or `LK` is locked (good)
- `NP` is an empty password (lock it)
- `P` or `PS` is a usable password

A lock only affects the password: other logins, such as an SSH key, are
blocked by the `nologin` shell above, not by the lock.

By design, rootless Podman, [linger](#keep-it-running-after-you-log-out) and
the systemd user units do not need the password.

And you can set the password back again with the following command; check
the result with `passwd --status steam`:

```bash
# WHERE: server host, as root
passwd steam
```

>***Do NOT add sudo privileges to the account running the container !!!!***\
Every privilege that is added to the regular user account running the
container is a privilege that can potentially be exploited.\
It is best to create a new account for each container so you can be sure it
has no privileges that you might have forgotten.

Files and directories that the account needs:

- `.local/share/containers` (Podman's images and volumes)
- `.config/containers/systemd` (the quadlet and `icarus.env`)
- `Prospects` (the prospects folder)
- `icarus-files` (the host files from the image)
- `backup` (the archives of the prospects)
- `.config/systemd/user` (the timer of the daily restart, when installed)
- `.local/share/icarus` (the script of the daily restart; the installer
  writes it again)

## Running the server

*Start the container at boot with a quadlet, keep it running after logout with
linger and open the ports.\
Or start it with compose.\
Then check that it runs rootless.*

### Start at boot with a quadlet

*A quadlet is the unit file that lets systemd start the container.*

Systemd needs a unit file to autostart a container.\
The unit file for a container is called a quadlet.\
It has a lot of similarities with a docker-compose file.\
For a regular user it needs to be located in the `.config/containers/systemd`
directory of the home directory of the user.\
The quadlet [icarus.container](icarus.container) is in the image; you
unpacked it in
[Get the server setup onto the host](#get-the-server-setup-onto-the-host).

The unit file reads `EnvironmentFile=icarus.env`, a file next to the unit
file (the path is relative to the unit file's directory).\
The file must exist next to the unit file (it may be empty); without it
Podman's `--env-file` most likely fails and the container does not start
(not tested).\
It is the place for `JOINPASSWORD` and `ADMINPASSWORD`, with mode 600.\
The unit file has no password lines.\
An `Environment=` line wins over the same variable in `icarus.env`
(tested: `MAXPLAYERS=2` in `icarus.env` and `Environment=MAXPLAYERS=4` gave
`MaxPlayers 4`).

> Coming from the earlier setup with the folder `$HOME/game` (image 1.25)?\
> Do not copy the quadlet here, because it would overwrite your old one.\
> Follow [Move from the earlier setup](#move-from-the-earlier-setup) instead: it
> keeps a copy of the old quadlet with your values, then replaces it.

Copy the quadlet, and create `icarus.env` from the template with mode 600:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
mkdir -p $HOME/.config/containers/systemd
cp icarus.container $HOME/.config/containers/systemd/
install -m 600 icarus.env.example $HOME/.config/containers/systemd/icarus.env
```

**Where:** server host, as the steam user, in an editor, in
`$HOME/.config/containers/systemd/icarus.container`: the line `Image=`
becomes your image, for example:

```ini
Image=registry.example.com:5000/library/icarus-dedicated-server:1.29
```

Set the session name and the other `Environment=` lines there to your
values, one line per variable, for example:

```ini
Environment="SESSIONNAME=My Icarus Server"
```

A value with spaces needs quotes around the whole `KEY=value`, not around
the value alone, as in the example.\
Without them systemd splits the line at the spaces
([systemd.exec(5), `Environment=`](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html#Environment=)).\
Double and single quotes both work, and systemd removes them
([systemd.syntax(7), Quoting](https://www.freedesktop.org/software/systemd/man/latest/systemd.syntax.html#Quoting)).\
`icarus.env` is the opposite: write values there without quotes, also when
they contain spaces.\
With the quadlet, Podman reads that file as it is, so quotes would become
part of the value
([podman-run(1), `--env-file`](https://docs.podman.io/en/latest/markdown/podman-run.1.html#env-file-file);
not tested).\
Compose tools, which use the same file in `compose.yml`, handle quotes in
their own way; values without quotes work with both.

The variables are listed in
[Environment variables](#environment-variables).

**Where:** server host, as the steam user, in an editor, in
`$HOME/.config/containers/systemd/icarus.env`: the two password lines
become your passwords:

```ini
JOINPASSWORD=<the password players type to join>
```

```ini
ADMINPASSWORD=<the admin password>
```

An empty `JOINPASSWORD` means no password to join; an empty
`ADMINPASSWORD` gives a random one at every start.

Systemd must be made aware of the new unit file:

```bash
# WHERE: server host, as the steam user
systemctl --user daemon-reload
```

The quadlet's `[Install]` section makes the unit start at boot, so no
separate enable step is needed.\
Start it:

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
```

At the first start SteamCMD downloads the game server into the volume
(several GB), which takes a while.\
Follow it with `podman logs -f icarus-dedicated-server` (more in
[Read the logs](#read-the-logs)).

What the quadlet sets:

- `UserNS=nomap`: your own user ID is not mapped into the container, so every
  user in it is a subordinate ID of your account.\
  Without it, root in the container would be your account itself.\
  For this, Podman keeps a copy of the image's files with the IDs changed
  for the user namespace, made when the first container with that setting is
  created, and stored with the image.\
  `podman images` counts that copy, and it uses disk space as well.\
  Measured on 2026-12-05 in an account with only the image 1.27 (581 MB),
  before and after the first container with `--userns=nomap`:
  - `podman images`: 581 MB, then 1.16 GB
  - the storage folder (`podman unshare du -sx
    $HOME/.local/share/containers/storage`): 579,360 KiB, then 1,269,936 KiB
  - the entry `"mapped-layers"` (the copy) in
    `overlay-images/images.json`: 0, then 1
  - in other accounts with `UserNS=nomap`, after `systemctl --user stop`:
    still 1.16 GB; after `podman rmi` and the next start: 1.16 GB again

  The copy is kept per image: an older image you keep next to the new one
  keeps its copy until `podman rmi` of that image.\
  The size doubles here because `build.sh` squashes the image into one
  layer; of an image with several layers, `podman images` adds only the
  size of the top layer.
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
  `STEAMCMD_UPDATE=Fri` means the host's Friday (not tested).
- `Environment=STEAMCMD_UPDATE=Fri`: SteamCMD updates the game only at a start
  on a Friday (see
  [Start without updating the game](#start-without-updating-the-game)).
- `Image=…:1.29`: a fixed tag, without a `Pull=` line.\
  Podman pulls an image only when it is missing, so a restart does not need
  the registry.\
  To update, change the tag (see [Update to a new image](#update-to-a-new-image)).
- The unit waits for the network by itself: its unit gets
  `Wants=` and `After=podman-user-wait-network-online.service` (tested with
Podman 6.1.3 on Fedora 45; not checked on RHEL or Rocky).
- `Restart=always` with `RestartSec=30s`, and `WantedBy=default.target` for the
  start at boot.\
  With systemd's default of 100 ms between tries, five failed starts hit the
  start limit within about 2 seconds, and systemd gives up for good; with 30 s
  the tries go on as long as the cause lasts (DNS or the network at boot, but
  also a cause that does not go away, such as a missing `icarus.env`: read the
  log, see [Read the logs](#read-the-logs)).\
  The 30 s also apply when the game server process ends by itself.\
  With players gone, the server returns to the lobby and keeps running (see
  [Restart the server every day](#restart-the-server-every-day)).

### Keep it running after you log out

*Without linger the container stops when the user logs out.*

To allow the container to run when the user is not logged in, enable linger
for the regular user account.\
If you do not enable linger the container will be shut down as soon as you
log out.\
When linger is enabled for the user it will also ensure that all the
containers that are specified in quadlet/unit files will be started on
boot.

```bash
# WHERE: server host, as root
loginctl enable-linger steam
```

After this command systemd starts the container after a reboot if the unit
file is in the `~/.config/containers/systemd` directory.

> If you need to disable linger:
>
> ```bash
> # WHERE: server host, as root
> loginctl disable-linger steam
> ```

### Let players in through the firewall

*The game port 17777/udp and the query port 27015/udp must be open on the
server host.*

Several servers on one host need their own pair of ports each (for example 27017
and 17779, 27018 and 17780).\
The game's LAN tab only looks for query ports 27015 to 27020; see
[The server does not show on the LAN tab](#the-server-does-not-show-on-the-lan-tab).

To open the ports in firewalld during runtime:

```bash
# WHERE: server host, as root
firewall-cmd --add-port=17777/udp --add-port=27015/udp
```

To open the ports in firewalld on startup

```bash
# WHERE: server host, as root
firewall-cmd --add-port=17777/udp --add-port=27015/udp --permanent
```

To close the ports in firewalld during runtime:

```bash
# WHERE: server host, as root
firewall-cmd --remove-port=17777/udp --remove-port=27015/udp
```

To close the ports in firewalld on startup

```bash
# WHERE: server host, as root
firewall-cmd --remove-port=17777/udp --remove-port=27015/udp --permanent
```

### Start with compose instead

*An alternative to the quadlet, for Docker users and for starting by hand:
[compose.yml](compose.yml) is hardened the same way.*

Compose keeps the configuration the same every time and easy to check or
debug.\
It is the usual way to run a container with Docker; the quadlet is the way
to autostart one with Podman.\
The compose file is in the image; you unpacked it in
[Get the server setup onto the host](#get-the-server-setup-onto-the-host).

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
  999 on the host (590823 for the range that starts at 589824, measured), and
  `prospects-access.sh` needs the option `--compose`.\
  What that costs is in
  [Compose runs without nomap](#compose-runs-without-nomap).

Compose names the volume after the folder it runs in.\
In the test the volume was `icarus-files_icarus-server`, so it was a second
volume next to the quadlet's `icarus-server`, and SteamCMD downloaded the
game server again into it.

Stop the quadlet before you start compose, and the other way round: both use
the container name `icarus-dedicated-server` and the same ports.

**Where:** server host, as the steam user, in an editor: in
`$HOME/icarus-files/compose.yml` the line `image:` becomes your image, for
example:

```yaml
    image: registry.example.com:5000/library/icarus-dedicated-server:1.29
```

Set the `environment:` lines there to your values; the variables are listed
in [Environment variables](#environment-variables).

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
install -m 600 icarus.env.example icarus.env
./prospects-access.sh --compose
```

`prospects-access.sh` uses `podman unshare`, so it needs Podman, also on a
host that runs the server with Docker (`sudo dnf install podman`).\
Rootless Docker takes its ID range from the same `/etc/subuid` line and
maps it the same way as Podman without `nomap`, so the owner the script
sets should fit; that was not tested with Docker.

**Where:** server host, as the steam user, in an editor: in
`$HOME/icarus-files/icarus.env` the two password lines become your
passwords:

```ini
JOINPASSWORD=<the password players type to join>
```

```ini
ADMINPASSWORD=<the admin password>
```

With Podman (needs a compose provider; tested with podman-compose 1.6.0):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
podman compose up -d
```

With Docker (not tested):

```bash
# WHERE: server host, as the account that runs rootless Docker
# Directory: $HOME/icarus-files
docker compose up -d
```

To stop the server (Podman; with Docker use `docker compose down`):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
podman compose down
```

To go back to the quadlet, stop compose, prepare the folder again without
the option, and start the quadlet:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./prospects-access.sh
systemctl --user start icarus.service
```

### Check that it runs rootless

*Three commands show from the host that the container has no root, no
capabilities and no way to gain them.*

Run them while the server runs.

```bash
# WHERE: server host, as the steam user
podman info --format '{{.Host.Security.Rootless}}'
```

It prints `true`.

```bash
# WHERE: server host, as the steam user
podman top icarus-dedicated-server user huser capeff
```

The columns are the user in the container, the user on the host and the
effective capabilities.\
Measured with the quadlet: `steam`, `590824`, `none`.\
`590824` is the host ID of the container's user (a subordinate ID, not the
steam account's own ID), `none` means no capabilities.\
With compose the host ID was `590823`, and the capabilities `none` as well.

```bash
# WHERE: server host, as the steam user
podman inspect icarus-dedicated-server --format '{{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.ProcessLabel}}'
```

Measured, with the quadlet and with compose: the list of dropped
capabilities (`CAP_CHOWN CAP_DAC_OVERRIDE CAP_FOWNER CAP_FSETID CAP_KILL
CAP_NET_BIND_SERVICE CAP_SETFCAP CAP_SETGID CAP_SETPCAP CAP_SETUID
CAP_SYS_CHROOT`), `[no-new-privileges]`, and a label
`system_u:system_r:container_t:s0:` with categories, which is SELinux
confinement of the container.

> The server runs now.\
> If it does not start, or does not show in the game, see
> [Troubleshooting](#troubleshooting).\
> For the upkeep (update, daily restart, backup), see
> [Maintaining the server](#maintaining-the-server).

## Maintaining the server

*Start, stop, update, restart daily, check the health, back up and restore the
savegames, and move from the earlier setup.\
What the server says is in [Read the logs](#read-the-logs), in Troubleshooting.*

### Start, stop and status

*The quadlet's unit is `icarus.service`.*

The quadlet `icarus.container` becomes the systemd user unit
`icarus.service`.

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
systemctl --user stop icarus.service
systemctl --user status icarus.service
```

What the server does after a start: [Read the logs](#read-the-logs).

From an administrator account, see
[Open a shell as the steam user](#open-a-shell-as-the-steam-user).

A stop does not save the game: progress since the last autosave
(`GAMESAVEFREQUENCY`) is lost.\
The quadlet stops the container with `SIGINT` (`StopSignal=SIGINT`); in the
test the server then ended within 2.5 seconds, but without the save that
`SaveGameOnExit` stands for.\
Podman still kills it if it takes longer than its default 10 seconds (left
as it is on purpose: the test needed 2.5); that is a `failed` unit with exit
status `137`, as before.\
After a normal stop the unit is `inactive`: the quadlet counts the exit
status `58` of that end as success (`SuccessExitStatus=58`).\
Any other end of the server, a crash for example, still counts as a
failure; an end with `58` that nobody asked for would show as a success.\
`Restart=always` restarts the server after any end except a stop.

To lose less on a planned stop, stop right after an autosave: wait for the
line `RecordToProspectSaveState complete` in the log (see
[Read the logs](#read-the-logs)).\
The daily restart does that by itself when players are on the server.\
A stop while the server writes a save may leave the prospect file
incomplete (not tested); waiting for that line also avoids that.

Why, from a test VM (one prospect, one player, measured once) and Wine's
source:

- `SIGINT`: the server ended after 2.5 seconds with exit status `58`, the last
  byte of `0xC000013A` (`STATUS_CONTROL_C_EXIT`).\
  Wine 11.0, the version in the image, turns `SIGINT` into a Ctrl-C event for
  the Windows program (`int_handler` in
  [`dlls/ntdll/unix/signal_x86_64.c`](https://gitlab.winehq.org/wine/wine/-/blob/wine-11.0/dlls/ntdll/unix/signal_x86_64.c)).\
  It passes the event to the program's handlers and last to its own default
  handler, which ends the process with exactly that code (`CtrlRoutine` and
  `default_ctrl_handler` in
  [`dlls/kernelbase/console.c`](https://gitlab.winehq.org/wine/wine/-/blob/wine-11.0/dlls/kernelbase/console.c)).\
  So the game has no handler that takes the Ctrl-C and shuts down by
  itself.\
  The prospect file kept its checksum and time, and the log showed no save.\
  The same with a terminal for the container (`--tty`).\
  Wine's source is cited because no Wine documentation describes this.
- Podman's default signal, `SIGTERM`, which the quadlet used before: it had no
  effect, so every stop ended in a kill after 10 seconds (exit status `137`, the
  unit `failed`).\
  Wine 11.0 sets no handler for `SIGTERM` (same file), and the main process of
  a container, PID 1 there, gets only signals it has a handler for
  ([pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html)).\
  All 33 stops in the journal of one production server, August to November
  2026, ended like that.

See also
[CRASH-ANALYSIS-2026-11.md](CRASH-ANALYSIS-2026-11.md).

### Update to a new image

*A new image gets a new tag. Change the tag in `Image=` and restart.*

On the build machine, set `IMAGE_TAG`, build and push the new tag, as in
[Build and push the image](#build-and-push-the-image).\
On the server host, `update-image.sh` does the rest.

> An `icarus-files` folder unpacked from an image before 1.28 has no
> `update-image.sh`.\
> Unpack the files of the new image into `$HOME/icarus-files-new` first (the
> last block of this section), and run the script from there: the directory
> of the two blocks below is then `$HOME/icarus-files-new`.

First see what it would change:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./update-image.sh --dry-run registry.example.com:5000/library/icarus-dedicated-server:1.30
```

Then run it:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./update-image.sh registry.example.com:5000/library/icarus-dedicated-server:1.30
```

What it does:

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
   It shows the change of the unit file; `--dry-run` stops after that.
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
   saved it about 30 s after the last player left (measured, see
   [Restart the server every day](#restart-the-server-every-day)).\
   When the query gets no answer, it waits, to be on the safe side.\
   `--now` restarts at once.\
   A stopped server stays stopped, and starts with the new image at its next
   start.
5. It checks that the container runs the new image, shows the first log line
   about SteamCMD, and removes the old image with `podman rmi`.\
   With `UserNS=nomap` that frees about twice the image size (see
   [Start at boot with a quadlet](#start-at-boot-with-a-quadlet), `UserNS=nomap`);
   `--keep-old` keeps it.

At the end it prints the command that puts the old unit file back; the old
image then comes from the registry again.\
A run that stopped after writing the files (a failed restart, ctrl-c) can be
run again: it goes on with the restart while the server does not run the new
image.

> Without the script: change the tag in the `Image=` line of
> `$HOME/.config/containers/systemd/icarus.container`, then reload and
> restart:
>
> ```bash
> # WHERE: server host, as the steam user
> systemctl --user daemon-reload
> systemctl --user restart icarus.service
> ```

Podman pulls the image when it is missing, so the registry is needed for the
first start with a new tag.\
A restart with an unchanged tag does not need the registry.\
The server's data stays: the game server is in the volume `icarus-server`,
and the prospects are in `$HOME/Prospects`.\
Follow the start in [Read the logs](#read-the-logs).

A new image can bring changed host files.\
To see them, unpack them into a new folder next to your own copies (the
tag in the example is the new tag):

```bash
# WHERE: server host, as the steam user
# Directory: any
mkdir -p $HOME/icarus-files-new
podman run --rm --userns=nomap --cap-drop=ALL --security-opt=no-new-privileges --entrypoint tar registry.example.com:5000/library/icarus-dedicated-server:1.30 -c -C /opt/icarus/host . | tar -x -C $HOME/icarus-files-new
```

> With compose, change `image:` in `compose.yml` and run
> `podman compose up -d` again in `$HOME/icarus-files`.

### Restart the server every day

*A systemd user timer restarts the server every day at 04:00.*

The server can crash now and then; see
[CRASH-ANALYSIS-2026-11.md](CRASH-ANALYSIS-2026-11.md).

A daily restart does two things:

- It installs the latest game version when the container runs SteamCMD at
  that start: with the quadlet's `STEAMCMD_UPDATE=Fri` on Fridays only,
  without that setting at every start (see
  [Start without updating the game](#start-without-updating-the-game)).
- It keeps the server's memory use low.

It may also prevent most crashes (none came within 27 hours of a start).
That is not proven.

Install a systemd user timer that restarts the server every day at 04:00:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./install-daily-restart.sh
```

Before it restarts, it asks the server for its players, with the Steam
server query on the query port of the quadlet (`python3` is needed for
that).\
Without players it restarts at once: a server that had a prospect loaded
saved it about 30 s after the last player left (measured, below).\
With players, or when the query gets no answer, it waits for the server's
next autosave, at most 7 minutes.\
A stop does not save (see [Start, stop and status](#start-stop-and-status)).\
So the restart comes right after a save and loses almost nothing.

The save after the last player leaves, as measured:

- One server's journal, 2026-12-04 to 2026-12-05: 7 times a prospect ended
  because its last player left, every time with the same lines.
  - The last `ServerLeaveProspectSession` (players who left with `Quit` or
    `ReturnToCharacterSelect`; one or two players, one prospect).
  - 30 to 31 s later `RecordToProspectSaveState complete`, not on the
    autosave schedule.
  - Then `Match State Changed from InProgress to LeavingMap`, and the server
    returns to the lobby; the game server process keeps running.
- The 30 s match `SHUTDOWNEMPTYFOR` (30 in the quadlet; the server's comment
  on it: "return to lobby after this time").\
  That this setting makes the save is inferred: no other value was measured.
- Not measured: a last player who loses the connection, three or more
  players, and other prospects.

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

Another time, another name of the server's unit, or another longest wait
(in whole minutes, 1 or more; keep it above `GAMESAVEFREQUENCY`):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
RESTART_TIME=05:30 ICARUS_SERVICE=icarus.service AUTOSAVE_WAIT_MINUTES=12 ./install-daily-restart.sh
```

Good to know:

- The restart also starts a server that you stopped on purpose. Disable the
  timer during maintenance.
- A restart missed while the host was off is not caught up; a boot starts
  the server anyway.
- A restart does not need the registry: the quadlet names a fixed tag, and
  Podman pulls an image only when it is missing (see
  [Update to a new image](#update-to-a-new-image)).
- The timer only runs with
  [linger](#keep-it-running-after-you-log-out) on; the script warns when it
  is off.

Check after the first night what the restart did.\
With players, the journal shows `Players: <n>; waiting for the next
autosave` and then `Autosave done.`; start and end are about one save
interval apart (at most the wait).\
Without players it shows `No players on the server`, and the restart comes
within seconds.

```bash
# WHERE: server host, as the steam user
journalctl --user -u icarus-daily-restart.service --since today
```

What the server itself did at the restart: [Read the logs](#read-the-logs).

Running it again overwrites the timer. To remove it:

```bash
# WHERE: server host, as the steam user
systemctl --user disable --now icarus-daily-restart.timer
rm ~/.config/systemd/user/icarus-daily-restart.{service,timer}
rm ~/.local/share/icarus/daily-restart.sh
systemctl --user daemon-reload
```

### Start without updating the game

*Update the game on Friday only: every other start restarts the installed
server without SteamCMD.*

Without this setting the container runs SteamCMD at every start.\
SteamCMD updates the game server and checks all its files, several GB in the
volume `icarus-server`.\
With `STEAMCMD_UPDATE=Fri` it does so only at a start on a Friday, such as
the [daily restart](#restart-the-server-every-day) on Friday.\
On the other days the installed server starts without SteamCMD.\
A server that is not installed yet, in a new volume, is always downloaded.

The unit file `icarus.container` sets it, with the host's time zone:

```ini
Timezone=local
Environment=STEAMCMD_UPDATE=Fri
```

The weekdays need an image built from this version of the files: an older
image accepts only `true` and `false`, and stops with an error at `Fri`.

> An `icarus.container` from an earlier version may miss one or both lines.\
> An earlier `icarus.env` may still have a `STEAMCMD_UPDATE` line: that was
> the place for it before.\
> See what is there:
>
> ```bash
> # WHERE: server host, as the steam user
> # Directory: $HOME/.config/containers/systemd
> grep -n 'STEAMCMD_UPDATE\|Timezone' icarus.container icarus.env
> ```
>
> **Where:** server host, as the steam user, in an editor, in
> `$HOME/.config/containers/systemd/icarus.container`: add the lines that
> are missing in the `[Container]` section, and remove the `STEAMCMD_UPDATE`
> line from `icarus.env` in the same directory.\
> Then reload the unit files and restart the server:
>
> ```bash
> # WHERE: server host, as the steam user
> systemctl --user daemon-reload
> systemctl --user restart icarus.service
> ```

With compose, `compose.yml` sets `STEAMCMD_UPDATE=Fri` under
`environment:`.\
The day is then the day in UTC: `compose.yml` does not set the time zone.

> A `compose.yml` from an earlier version has no `STEAMCMD_UPDATE` line.\
> **Where:** server host, as the steam user, in an editor, in
> `$HOME/icarus-files/compose.yml`: add `- STEAMCMD_UPDATE=Fri` under
> `environment:`, and remove the `STEAMCMD_UPDATE` line from `icarus.env`
> in the same directory.\
> Then create the container again (with Docker use `docker compose`):
>
> ```bash
> # WHERE: server host, as the steam user
> # Directory: $HOME/icarus-files
> podman compose down
> podman compose up -d
> ```

At a start with a weekday list or `false`, the log says what happened, in a
line that starts with `--> STEAMCMD_UPDATE=` (see
[Read the logs](#read-the-logs)), for example
`--> STEAMCMD_UPDATE=Fri, today is Mon: SteamCMD skipped` on a Monday.\
With `true` there is no such line, only SteamCMD's output.

The values:

| Value | SteamCMD runs |
| --- | --- |
| `Fri` | at every start on a Friday |
| `Fri,Sat` | on Friday and Saturday |
| `true` (also without the line) | at every start |
| `false` | never, except for a server that is not installed yet |

Weekdays are written in English with three letters, `Mon` to `Sun`,
separated by commas without spaces.\
Another value stops the container with an error in the log, and the restart
policy starts it again until you correct the value.

#### Update the game now

*Run SteamCMD at the next start, without waiting for Friday.*

For an emergency patch during the week, a server that does not start, or an
update that was cut off.\
Set `true`, check the line, and restart:

```bash
# WHERE: server host, as the steam user
sed -i 's/^Environment=STEAMCMD_UPDATE=.*/Environment=STEAMCMD_UPDATE=true/' $HOME/.config/containers/systemd/icarus.container
grep -n '^Environment=STEAMCMD_UPDATE=' $HOME/.config/containers/systemd/icarus.container
```

The `grep` must show `Environment=STEAMCMD_UPDATE=true`.\
Without output the unit file has no such line, and the `sed` changed
nothing: add it first (see the start of this section).

```bash
# WHERE: server host, as the steam user
systemctl --user daemon-reload
systemctl --user restart icarus.service
```

Follow the start in the log (see [Read the logs](#read-the-logs)) until it
shows `SteamCMD installation/update completed successfully.`\
Set `Fri` back only then.\
If the start fails, systemd starts it again 30 s later with the value it
has loaded then, and once `Fri` is back and reloaded, that start would skip
SteamCMD (not tested).

```bash
# WHERE: server host, as the steam user
sed -i 's/^Environment=STEAMCMD_UPDATE=.*/Environment=STEAMCMD_UPDATE=Fri/' $HOME/.config/containers/systemd/icarus.container
systemctl --user daemon-reload
```

> If you use another value than `Fri`, put that in this `sed` instead.

The running server is not restarted by this; the next start uses `Fri`
(not tested).

> With compose, edit `$HOME/icarus-files/compose.yml`, and create the
> container again instead of restarting it (with Docker use
> `docker compose`):
>
> ```bash
> # WHERE: server host, as the steam user
> # Directory: $HOME/icarus-files
> sed -i 's/- STEAMCMD_UPDATE=.*/- STEAMCMD_UPDATE=true/' compose.yml
> podman compose down
> podman compose up -d
> ```
>
> After `SteamCMD installation/update completed successfully.` in the log:
>
> ```bash
> # WHERE: server host, as the steam user
> # Directory: $HOME/icarus-files
> sed -i 's/- STEAMCMD_UPDATE=.*/- STEAMCMD_UPDATE=Fri/' compose.yml
> ```
>
> The running container keeps `true`, so every restart runs SteamCMD until
> the container is created again.\
> Run `podman compose down` and `podman compose up -d` at a quiet moment,
> or let the next update day pass with SteamCMD at every restart.

#### Good to know

- The day is the server host's day: the quadlet sets the host's time zone in
  the container (`Timezone=local`; not tested).\
  Podman takes it from the host's `/etc/localtime`; without that file the
  container does not start.
- The weekly game update comes on Thursday night or Friday morning (see
  [CRASH-ANALYSIS-2026-11.md](CRASH-ANALYSIS-2026-11.md)), so the daily
  restart on Friday (04:00 by default) gets it.\
  In the maintainer's five years with this game it was sometimes early, but
  never later than that (RocketWerkz is in New Zealand, about 12 hours ahead
  of Europe).\
  Emergency patches during the week are rare; they need
  [Update the game now](#update-the-game-now), because players whose game has
  the new version may not be able to join a server that does not (not
  tested).
- Only on the update days does SteamCMD check and repair the game files
  (`validate`).
- The start still waits for DNS (`NETWORK_WAIT`), because the game server
  registers with Steam too.\
  Without SteamCMD the server starts after the wait even without DNS, with a
  warning in the log.

### Check the server health

*Memory, memory mappings, uptime and crash dates of the running server.*

While the server runs:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./check-server-health.sh
```

It shows the host's and the container's memory, the memory mappings of the
server process against `vm.max_map_count`, the uptime and the dates of the
crashes still in the journal.\
It changes nothing.

### Back up the savegames

*Archive the prospects (the savegames) from `$HOME/Prospects`, with the owners
and ACLs of the files.*

The prospects are in `$HOME/Prospects` on the host.\
The files belong to the container's user, a subordinate ID; your account
reads and writes them through the ACLs.\
`podman unshare tar --acls` archives them as that owner, keeps the owners and
the ACLs in the archive, and restores them from it, without root.\
`--numeric-owner` stores the owner as a number: without it, tar stores the
name that the host's `/etc/passwd` gives that number inside
`podman unshare`, and on another host the same name can have another
number.

The test ran the backup with the server stopped.
A backup of a running server was not tested.

```bash
# WHERE: server host, as the steam user
# Directory: the home directory of the steam user
mkdir -p $HOME/backup
podman unshare tar --acls --numeric-owner -C $HOME/Prospects -cJf $HOME/backup/prospects.tar.xz .
```

Copy the archive to another machine; `$HOME/backup` is on the same disk as
the prospects.

The game server and the settings are in the volume `icarus-server`, not in
the archive.\
SteamCMD downloads the game server into a new volume at the first start, and
the start writes the settings from the variables again.\
Removing the volume (`podman volume rm`, `podman volume prune`,
`podman system prune --volumes`) deletes the files in it.\
The prospects in `$HOME/Prospects` are not in the volume.

### Restore the savegames

*Stop the server, unpack the archive as the container's user, and start the
server.*

Stop the server first, so that the game does not write while you restore:

```bash
# WHERE: server host, as the steam user
systemctl --user stop icarus.service
```

Then unpack the archive into the prospects folder (tested after the folder
was emptied):

```bash
# WHERE: server host, as the steam user
# Directory: the home directory of the steam user
podman unshare tar --acls --numeric-owner -C $HOME/Prospects -xf $HOME/backup/prospects.tar.xz
```

Then set the owner and the ACLs again, for the case that the archive comes
from the compose setup or from another host:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./prospects-access.sh
```

The owners and ACLs come back from the archive.\
Tested with a prospect saved by the game: backup, delete, restore.\
The checksum of the file was the same, owner and ACLs were back, and the
server loaded it and saved it again.

To load a restored prospect at the start, add this line to
`$HOME/.config/containers/systemd/icarus.env`, with the name of the
prospect file without `.json`:

```ini
LOADPROSPECT=<name of the prospect>
```

Then start the server, and remove the line again once it runs (tested).

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
```

Files that you copy into the folder in another way get their own mode.\
Run `./prospects-access.sh` again from `$HOME/icarus-files` (see
[Keep the savegames on the host](#keep-the-savegames-on-the-host)).

Do not restore as root with `chown -R steam:steam /home/steam`.\
That also changes the owner of `~/.local/share/containers`, whose image files
belong to subordinate IDs.

### Move from the earlier setup

*Take the prospects of the setup with the folder `$HOME/game` (image 1.25)
to the new folder.*

The earlier setup mounted the folder `$HOME/game` with the whole game
server, and its files belonged to UID 1000 of the container (590823 on the
host in the test).\
The new setup keeps the game server in a volume, and SteamCMD downloads it
there at the first start.\
Move the prospects as the steam user:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
systemctl --user stop icarus.service
./prospects-access.sh
podman unshare cp -a $HOME/game/Icarus/Saved/PlayerData/DedicatedServer/Prospects/. $HOME/Prospects/
./prospects-access.sh
```

Replace the old quadlet with the new one, and create `icarus.env`:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
cp $HOME/.config/containers/systemd/icarus.container $HOME/icarus.container.old
cp icarus.container $HOME/.config/containers/systemd/
install -m 600 icarus.env.example $HOME/.config/containers/systemd/icarus.env
```

**Where:** server host, as the steam user, in an editor: set `Image=` and
the `Environment=` lines of the new quadlet to your values, and the
passwords in `icarus.env`, as in
[Start at boot with a quadlet](#start-at-boot-with-a-quadlet); your
old values are in `$HOME/icarus.container.old`.\
Then start the server:

```bash
# WHERE: server host, as the steam user
systemctl --user daemon-reload
systemctl --user start icarus.service
```

After you have checked that the server loads your prospects, remove the old
folder.\
Its files belong to subordinate IDs, so `podman unshare` removes them:

```bash
# WHERE: server host, as the steam user
podman unshare rm -rf $HOME/game
```

## Troubleshooting

*Find out why the server does not start, does not show up in the game, or
does not save: how to read the logs, and the fixes found in testing.*

- [Read the logs](#read-the-logs)
- [The server does not show on the LAN tab](#the-server-does-not-show-on-the-lan-tab)
- [The server is on no list, or DIRECT CONNECT shows nothing](#the-server-is-on-no-list-or-direct-connect-shows-nothing)
- [The container stops when I log out](#the-container-stops-when-i-log-out)
- [The container does not start](#the-container-does-not-start)
- [A new prospect is not saved](#a-new-prospect-is-not-saved)

### Read the logs

*See what the server, its container and systemd report, to find out why it
does not start or does not show up.*

The container's output; `-f` tails the logs, use ctrl-c to stop:

```bash
# WHERE: server host, as the steam user
podman logs -f icarus-dedicated-server
```

The game's log is in the volume `icarus-server`, in the container:

```bash
# WHERE: server host, as the steam user
podman exec icarus-dedicated-server tail -f /home/steam/server/Icarus/Saved/Logs/Icarus.log
```

The startup log prints every setting.\
The passwords show as `[hidden]`.\
When `ADMINPASSWORD` is empty, a random one is generated at every start, and
the log prints the command that reads it.\
`DEBUG=1` traces the script and does print the passwords, see
[Environment variables](#environment-variables).

The unit's journal shows what systemd and Podman say, also when the
container does not start:

```bash
# WHERE: server host, as the steam user
journalctl --user -u icarus.service
```

Where the server keeps its files:

- the game's log, in the container (the volume `icarus-server`):
  `/home/steam/server/Icarus/Saved/Logs/Icarus.log`
- the server settings, in the container:
  `/home/steam/server/Icarus/Saved/Config/WindowsServer/ServerSettings.ini`
- the prospects, on the host: `$HOME/Prospects`
- memory, uptime and crash dates: [Check the server health](#check-the-server-health)

### The server does not show on the LAN tab

*The game PC's firewall drops the server's answer; one rule for the server's
address fixes it.*

Cause, measured on 2026-12-02: the game broadcasts a server query and the server
answers from its own address.\
The firewalld of the game PC (zone `public` with the default services) does not
recognise that answer as a reply and drops it.\
The game only broadcasts to query ports 27015 to 27020, 26900 to 26905, 4242 and
27215 (measured with tcpdump), so choose a query port from 27015 to 27020 for
LAN discovery.

The LAN tab only finds servers on the game PC's own network segment: the
broadcast does not cross a router or NAT.\
A server in a virtual machine behind NAT (for example libvirt's default network)
never shows there, even with port forwards; use
[the favourites](#the-server-is-on-no-list-or-direct-connect-shows-nothing) for
it (tested 2026-12-02).

Fix: use the address of your server host in the rule (the example uses
192.168.1.10), and check the zone first:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --get-active-zones
```

It lists each active zone with its interfaces.\
The commands below use the zone `public`; if the game PC's network interface is
in another zone, put that zone's name after `--zone=` instead.

Add the rule permanently:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --permanent --zone=public --add-rich-rule='rule family="ipv4" source address="192.168.1.10" source-port port="27015-27020" protocol="udp" accept'
sudo firewall-cmd --reload
```

What the rule does to the security of the game PC:

- What the firewall normally does: it drops unsolicited incoming UDP.\
  It lets an answer in when it recognises it as the reply to a packet the game
  PC sent.
- Why the rule opens it: the server's answer to the broadcast is not
  recognised as a reply (measured), so without the rule it is dropped.
- What it means concretely: any UDP port of the game PC is reachable from
  that one address, when the source port is 27015 to 27020.
- What compensates: the rule is limited to one source address, the LAN
  segment is trusted, and a service on the game PC still needs its own
  authentication.
- The residual risk: source ports are trivially spoofed on the LAN, so a
  host on the segment that uses the server's address can reach any UDP
  service of the game PC with such a packet.
- The alternative: without the rule the LAN tab stays empty.\
  The [favourites](#the-server-is-on-no-list-or-direct-connect-shows-nothing)
  need no firewall change at all.

To remove it, use the same command with `--remove-rich-rule`, then reload:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --permanent --zone=public --remove-rich-rule='rule family="ipv4" source address="192.168.1.10" source-port port="27015-27020" protocol="udp" accept'
sudo firewall-cmd --reload
```

### The server is on no list, or DIRECT CONNECT shows nothing

*Add the server in the Steam client (the Steam application, not the Icarus
game); the game's FAVORITES tab then shows it.*

The Steam client has a menu for game servers.\
It is the Steam client that is used here, not the Icarus game.

Measured: after CONFIRM in DIRECT CONNECT the game sent no packet at all to the
address (LAN address and public address, query port; packet capture on the game
PC).\
A player reports the same on the Steam community forum (a player report, not a
fix):
<https://steamcommunity.com/app/1149460/discussions/2/804595528394547088/>.\
Hosting providers' guides say to enter the game port; that was not tested
here.

Workaround, tested on 2026-12-02: add the server to the favourites of the
Steam application.

**Where:** Steam application (the Steam client window, not the Icarus game)

1. Open the menu **View** → **Game Servers**.
2. Select the tab **Favorites**.\
   The window does not always open on that tab (seen on 2026-12-05).
3. Click the **+** button at the bottom.
4. Enter the server's address and query port, for example:

   ```text
   192.168.1.10:27015
   ```

The **Game Servers** window then shows the server with its name, players and
latency.\
Its **Connect** button only starts the game, and does not join the server
(tested).\
Join the server in the game.

**Where:** in the game (the Icarus client)

1. Choose **SELECT CHARACTER** → **JOIN** → **DEDICATED SERVERS** (top
   right; the list opens on **INTERNET**).
2. Open the tab **FAVORITES**.
3. Choose **REFRESH**.

The **INTERNET** and **LAN** lists show a star in front of each server; it
presumably adds the server to the favourites (not tested).

### The container stops when I log out

*Linger is off.*

Without linger the user's containers are stopped at logout (seen in testing,
before the quadlet set `StopSignal=SIGINT`: exit 137; not measured since).\
Enable linger as described in
[Keep it running after you log out](#keep-it-running-after-you-log-out).

### The container does not start

*Causes found so far: the missing `icarus.env`, an image that is missing
while the registry is unreachable, and no DNS at boot.*

- `icarus.env` must exist next to the unit file (it may be empty); without
  it Podman's `--env-file` most likely fails and the container does not
  start (not tested).
- A restart with an unchanged tag does not need the registry:\
  Podman pulls an image only when it is missing.\
  After you change the tag in `Image=`, the registry must be reachable for
  the pull of the new image.
- No DNS yet (at boot): the log shows `Waiting for DNS` and then `does not
  resolve after …s`; with the quadlet, systemd starts the container again 30 s
  later.\
  A unit that stopped trying (`Start request repeated too quickly`, from a
  unit without `RestartSec`) starts again after
  `systemctl --user reset-failed icarus.service` and
  `systemctl --user start icarus.service`.\
  Why the container waits for DNS, and how to switch the wait off
  (`NETWORK_WAIT`): [What this setup does not protect](#what-this-setup-does-not-protect)
  and [Environment variables](#environment-variables).
- SteamCMD fails with state `0x602` when the mount point of the prospects
  folder is missing in the image: it was seen in the test and fixed in the
  image, which has the mount point.

Read what systemd and Podman say:

```bash
# WHERE: server host, as the steam user
journalctl --user -u icarus.service
podman logs icarus-dedicated-server
```

More on the logs: [Read the logs](#read-the-logs).

### A new prospect is not saved

*The folder of the prospects must belong to the container's user.*

When creating a prospect from the game does nothing, the prospects folder
most likely belongs to your account and not to the container's user.\
Tested on 2026-12-02: with the folder owned by the account and write access
only through an ACL, creating a prospect did nothing; with the container's
user as owner it worked.\
Run `./prospects-access.sh` again, as described in
[Keep the savegames on the host](#keep-the-savegames-on-the-host).\
Why the folder must belong to that user:
[Why the container user is UID 1000](#why-the-container-user-is-uid-1000).

## Reference

*Variables, the image, the user ID, the compose variant, the `docker` group,
what this setup does not protect, and what was tested.*

### Environment variables

*Everything the container reads; set them in the unit file, in `icarus.env`
or in `compose.yml`.*

`PORT` and `QUERYPORT` default to the game's ports 17777 and 27015 in
[runsteamcmd.sh](runsteamcmd.sh); set both when you use other ports, and
publish the same ports.

`ADMINPASSWORD` is generated (32 characters, at every start) when it is
empty.\
For the other variables the defaults below apply when the variable is empty
or not set.\
`APP_ID` is set to 2089300 in the image.

| Variable | Default | Meaning |
| --- | --- | --- |
| `SESSIONNAME` | `Icarus Dedicated Server` | Session name in the server browser |
| `JOINPASSWORD` | empty | Password to join; empty means no password |
| `MAXPLAYERS` | `8` | Players at once, minimum 1 |
| `ADMINPASSWORD` | random, 32 characters | Password for admin RCON commands |
| `RESUMEPROSPECT` | `false` | Resume the last prospect on startup |
| `LASTPROSPECTNAME` | empty | The last prospect that was run |
| `LOADPROSPECT` | empty | Prospect name to load on startup |
| `CREATEPROSPECT` | empty | Create and launch a prospect on startup |
| `SHUTDOWNNOTJOINEDFOR` | `40.000000` | Seconds until shutdown when nobody joins |
| `SHUTDOWNEMPTYFOR` | `30.000000` | Seconds until shutdown when empty |
| `ALLOWNONADMINSLAUNCH` | `true` | Non-admins may launch prospects |
| `ALLOWNONADMINSDELETE` | `false` | Non-admins may delete prospects |
| `FIBERFOLIAGERESPAWN` | `true` | Open world only: fibrous plants respawn during load |
| `LARGESTONERESPAWN` | `true` | Open world only: large stones respawn during load |
| `GAMESAVEFREQUENCY` | `10.000000` | Minutes between automatic saves |
| `SAVEGAMEONEXIT` | `true` | Save the game when exiting the server |
| `ASYNCTASKTIMEOUT` | `60` | Seconds, `Engine.ini`, see below |
| `BETA_BRANCH` | empty | Steam beta branch to install |
| `STEAMCMD_UPDATE` | `true` (the unit file and `compose.yml` set `Fri`) | When SteamCMD runs: `true`, `false` or weekdays such as `Fri`, see [Start without updating the game](#start-without-updating-the-game) |
| `DEBUG` | `0` | `1` traces the script |
| `NETWORK_WAIT` | `120` | Seconds to wait for DNS (`0`: no check), see below |
| `PORT` | `17777` | Game port |
| `QUERYPORT` | `27015` | Query port (the Steam server list) |

Publish the same ports in the unit file or `compose.yml`.

The table gives the script's defaults, which are not always the game's:

- `SHUTDOWNNOTJOINEDFOR` and `SHUTDOWNEMPTYFOR` are in seconds.\
  The game's default for both is 300.\
  A value below 0 runs indefinitely, and 0 shuts down as soon as possible.\
  RocketWerkz's wiki says to use low values only if you want to use the
  lobby to start prospects each time.
- `RESUMEPROSPECT` is `true` in the game and `false` in the script.
- `JOINPASSWORD` empty means no password.
- `LASTPROSPECTNAME` is written to `ServerSettings.ini` only when you set
  it; otherwise the name the game recorded stays.
- `LOADPROSPECT`, `RESUMEPROSPECT` and `CREATEPROSPECT` are used in that order
  at startup.\
  `CREATEPROSPECT` is `<ProspectType> <Difficulty 1-4> <Hardcore true/false>
  <SaveName>`, for example `Tier1_Forest_Recon_0 1 false acltest` (the
  test used this value).
- `ADMINPASSWORD` empty: RocketWerkz's wiki says that then just using the RCON
  `/AdminLogin` gives admin privileges to a player (effectively an empty
  password).\
  That is why the script generates one.
- `SESSIONNAME` is also passed as `-SteamServerName`.\
  The wiki says the `SessionName` setting currently does nothing and the
  launch option is to be used.
- `MAXPLAYERS`: the wiki and the script say a maximum of 8.\
  The Icarus week 54 update, v1.2.29.105734
  ([patch notes](https://store.steampowered.com/news/app/1149460/view/5623338145753411881)),
  says dedicated servers "will be opened up to more than 8 players, but at
  the risk of server degradation".\
  More than 8 players was not tested.

How numbers are written: the game stores `SHUTDOWNNOTJOINEDFOR`,
`SHUTDOWNEMPTYFOR` and `GAMESAVEFREQUENCY` as floats.\
A whole number, also a negative one, gets `.000000` (`40` becomes
`40.000000`).\
A decimal number stays as it is.\
Anything else is not a number: the script prints a warning and uses the
default.

The settings and the launch options come from RocketWerkz's wiki
[Server Config & Launch Parameters](https://github.com/RocketWerkz/IcarusDedicatedServer/wiki/Server-Config-&-Launch-Parameters)
(last changed 2024-06-18) and its
[sample ServerSettings.ini](https://github.com/RocketWerkz/IcarusDedicatedServer/blob/main/ServerSettings.ini).\
Five options are not in that documentation:
`GAMESAVEFREQUENCY`, `SAVEGAMEONEXIT`, `FIBERFOLIAGERESPAWN`,
`LARGESTONERESPAWN` and `ASYNCTASKTIMEOUT`.\
They are in use on the servers this container was made for, and
RocketWerkz's documentation does not list them.\
Their names are in the current server executable (checked with `strings`,
2026-12-02).\
The patch notes below are release notes: they are cited because the
documentation does not cover these settings.

- `GAMESAVEFREQUENCY`: the time between automatic saves, in minutes.\
  The Icarus week 196 update, v2.3.7.141824
  ([patch notes](https://store.steampowered.com/news/app/1149460/view/1809869180054391)),
  made it configurable and set the default to 10 minutes (from 1 minute); on
  a dedicated server it has no limits.
- `SAVEGAMEONEXIT`: save the game when the server exits.\
  `true` is the normal value.\
  The author's view: `false` is only for the case of going back to the last
  autosave after dying in the game.\
  A stop does not save, also with this setting `true` (measured, see
  [Start, stop and status](#start-stop-and-status)); whether it saves when
  the server process ends by itself is not tested.\
  When the last player leaves, the process keeps running and the server saves
  the prospect (see
  [Restart the server every day](#restart-the-server-every-day)).
- `FIBERFOLIAGERESPAWN` and `LARGESTONERESPAWN`: open world only, plants and
  large stones respawn during load.\
  The Icarus week 127 update, v2.2.2.122731
  ([patch notes](https://store.steampowered.com/news/app/1149460/view/5768625435398618814)),
  introduced the fibre setting (then named `OpenWorldFibreRespawn`) and made
  both default to true.\
  It says the plants become more optimised imposter objects again, which
  means less save data and less area reloading.\
  The week 131 update, v2.2.6.123616
  ([patch notes](https://store.steampowered.com/news/app/1149460/view/5746109972551349354)),
  names `ServerSettings.ini` > `LargeStonesRespawn=True` for dedicated
  servers.\
  The server executable no longer has the name `OpenWorldFibreRespawn`.\
  The author's explanation, not documented by RocketWerkz and not measured
  here: the game keeps track of the large stones you mine and the foliage you
  weed, and respawning them on load saves memory and CPU on long-running
  prospects.
- `ASYNCTASKTIMEOUT`: in seconds, in `Engine.ini`, section
  `[OnlineSubsystemSteam]`.\
  The Icarus week 59 update, v1.2.34.106680
  ([patch notes](https://store.steampowered.com/news/app/1149460/view/5035621474413347960)),
  says "Exposed Steam AsyncTaskTimeout as an OnlineSubsystemSteam engine
  config, so servers can increase the default 15 second timeout if needed".\
  The patch notes do not say which tasks it covers.\
  The script sets 60.\
  A player on the Steam community forum reports advice from the official
  Discord to set `AsyncTaskTimeout=30` among other timeouts against error 65
  (a player report that "may not work for everyone":
  <https://steamcommunity.com/app/1149460/discussions/0/4703539060904941119/>).

`DEBUG=1` traces the script (`set -x`) and the trace goes to stderr, so it is
in `podman logs` and in the journal.\
The trace prints the passwords: in a test of the script's functions, the
`JOINPASSWORD` value appeared five times.\
Only the value `1` switches it on.\
In a container on the test VM, 37 trace lines appeared in 20 seconds.\
Without `DEBUG` the passwords are hidden in the startup log.

### The image

*What is in it, how big it is and the risk of a rebuild.*

The image (`build.sh`, that is `build-buildah-steamcmd-wine.sh`, tag 1.29)
contains:

- Debian forky (testing), slim, with Debian's Wine 11.0 (a WoW64 build)
- the debug sections of Wine's Windows DLLs stripped (the tools are removed
  again), and the 32-bit Windows DLLs (`i386-windows`) removed
- the package database (`/var/lib/dpkg`), so that an image scanner can see
  the packages
- one squashed layer
- the user `steam` with UID and GID 1000, set explicitly, and
  `runsteamcmd.sh` as entrypoint
- the folder `/home/steam/server/Icarus/Saved/PlayerData/DedicatedServer/Prospects`,
  owned by `steam`: the mount point of the prospects folder
- the host files in `/opt/icarus/host` (see
  [Get the server setup onto the host](#get-the-server-setup-onto-the-host))

The mount point is in the image because Podman otherwise creates the missing
folders in the volume as root, and SteamCMD cannot write there (seen in the
test: state `0x602`).

The contents and the size were checked on tag 1.26 (2026-12-02, see
[What was tested](#what-was-tested)).\
Tag 1.27 is a rebuild with newer Debian packages: `du -x -k` in the image
gave 581,196 KiB against 579,188 KiB for tag 1.26 (2026-12-05).\
The 2 MB are newer libraries, mainly `libcurl4-gnutls` (new) and FFmpeg 9.1
(compared with `dpkg-query` in both images).\
Tag 1.28 adds `update-image.sh` to `/opt/icarus/host` (a first version,
built for the test on a server); tag 1.29 has the current version.\
Neither is measured yet.

Size of tag 1.26, measured with that script:

- 578.8 MB uncompressed (578839262 bytes, `podman image inspect --format
  '{{.Size}}'`)
- compressed: not measured for this image
- the image before (tag 1.25): 572.1 MB uncompressed and 196.2 MB
  compressed (`podman save | gzip -c | wc -c`)
- the image before that (Debian trixie, Wine 10, not stripped): 1034.6 MB
  uncompressed and 327.8 MB compressed

Risk: forky is Debian testing, so a later rebuild can get different package
versions or fail.

Debian trixie (stable) has Wine 10.\
Its amd64 package has no 32-bit Windows DLLs (not a WoW64 build; checked in
the package contents).

### Why the Wine prefix is not kept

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
  This is from the source; a new prefix after a restart was not tested.
- **Compose:** `compose down` removes the container, and the next `compose up`
  gets a new prefix.\
  `compose up -d` after a change to `compose.yml` or the image tag creates the
  container again, so that also gives a new prefix.\
  `compose stop` and `compose restart` keep the container, and with it the old
  prefix.\
  So does a restart by the engine (`restart: unless-stopped` in
  `compose.yml`): after a crash, after the host boots, or after the server
  ends itself.

### Why the container user is UID 1000

#### In short

The problem: in a rootless container the user `steam` is not your account.\
It is a subordinate user ID of your account, and the folder with the
prospects must belong to exactly that ID.

The solution: the image sets the UID and GID of `steam` to 1000 explicitly,
and `prospects-access.sh` uses the host IDs that follow from 1000.

#### Where 1000 comes from

- `useradd` without a number takes the lowest free UID from `UID_MIN` in
  `/etc/login.defs`.\
  In the image's `/etc/login.defs` `UID_MIN` is 1000 (measured).
- The Debian base image has no user at or above that number, so `steam`
  became 1000 without being set.
- The image sets it explicitly now (`groupadd --gid 1000`, `useradd --uid 1000
  --gid 1000`), so a change in the base image cannot move it.\
  `id steam` in the image prints `uid=1000(steam) gid=1000(steam)`
  (measured).

#### Which ID that is on the host

The IDs come from `/etc/subuid` and `/etc/subgid` of your account, not from a
search for free IDs.\
The numbers below are from the test, where the range of the steam account
started at 589824.

- With `UserNS=nomap` (the quadlet), container UID *n* is the start of the range
  plus *n*: 1000 is 590824 on the host (measured: `huser` 590824).\
  In `podman unshare` it is 1001.
- Without `nomap` (compose), container UID *n* is the start plus *n − 1*: 1000
  is 590823 on the host (measured).\
  In `podman unshare` it is 1000.
- `prospects-access.sh` uses 1001, and with `--compose` 1000.

### Compose runs without nomap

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
(590823 with compose, measured), not your account.\
What changes is UID 0 in the container: without `nomap` it is your
account.\
A process in the container that became UID 0 would act on the host with
your account's rights, on what it can reach: the mounted prospects folder,
and after an escape from the container also your account's other files and
its other containers.\
With `nomap` it would be an ID that owns nothing on the host.

**What compensates** (measured with `podman compose`, see
[Check that it runs rootless](#check-that-it-runs-rootless)):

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
same host ID as with the quadlet).\
Not tested with `podman-compose`; Docker refuses the file then.\
Or use the quadlet, which sets it.

### Why the docker group is root on the build machine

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
  [Build with rootless Docker](#build-with-rootless-docker).

### What this setup does not protect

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
    The game server is not in the image (578.8 MB, see [The image](#the-image));
    in the volume it took about 10 GB (measured on the test VM with `du` after
    the first start).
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
  ([Let players in through the firewall](#let-players-in-through-the-firewall)).
- **The steam account owns everything.**\
  Anyone who can use that account can stop, change or delete the server and the
  prospects; protect it like an administrator account.

### What was tested

*What ran on which system, and what did not.*

- Test VM, 2026-12-02 (Fedora 45, Podman 6.1.3, buildah 1.46.1,
  podman-compose 1.6.0, SELinux enforcing):
  - `build.sh` and `podman build -f Dockerfile --squash-all` as a regular user
    without extra flags: both exit 0.\
    The image is 578.8 MB uncompressed (578839262 bytes).\
    The compressed size was not measured.
  - First run: SteamCMD failed with state `0x602` until the mount point was
    created in the image (fixed).
  - The server host files unpacked from the image with the command in
    [Get the server setup onto the host](#get-the-server-setup-onto-the-host)
    (the `podman run … tar` block, as written).\
    The image was not pulled from a registry there: the test copied it with
    `podman save` and `podman load`, so the `podman login` and
    `podman pull` block of that section did not run.\
    `UID_MIN` is 1000 in the image's `/etc/login.defs`, and `id steam`
    in the image prints 1000.
  - `useradd -m steam` gave `steam:589824:65536` in `/etc/subuid` and
    `/etc/subgid`.
  - Joining from a game client on a desktop through the Steam favourites (the
    server on the test VM, reached through port forwards on the KVM host).\
    The Steam client's Connect only starts the game; the join was in the
    game.\
    Creating prospects:
    - failed with the folder owned by the account;
    - worked without the hardening (a comparison);
    - worked with the hardening but without the mount;
    - worked with the hardening and the folder owned by the container's
      user (a prospect saved, 97 KB).
  - Restore with a prospect saved by the game: backup with `podman unshare tar
    --acls`, delete, restore.\
    The checksum was the same, and owner and ACLs were back.\
    The server loaded it with `LOADPROSPECT` and saved again.
  - Migration from the earlier layout `~/game` (files of UID 590823):
    `podman unshare cp -a`, `./prospects-access.sh`, load and save, then
    `podman unshare rm -rf ~/game`.
  - Compose: `podman compose` with `./prospects-access.sh --compose`: load and
    save, `huser` 590823, `capeff` none, `no-new-privileges`, `container_t`.\
    Back to the quadlet with `./prospects-access.sh` worked.
  - The checks of
    [Check that it runs rootless](#check-that-it-runs-rootless) with the
    quadlet: `huser` 590824, `capeff` none, `[no-new-privileges]`,
    `container_t`.
  - The quadlet's unit gets `Wants=` and `After=` of
    `podman-user-wait-network-online.service`.
  - With the shell of the steam account set to `nologin`:
    `sudo machinectl shell -q steam@ /bin/bash -c …` and
    `sudo systemctl --user -M steam@ show icarus.service -p ActiveState`
    worked.
  - `DEBUG=1` traces: 37 lines in 20 seconds in a container.
  - The final image (2026-12-02, after the review; 578,839,774 bytes):
    - `prospects-access.sh` from the image removed a left-over ACL entry of
      the compose mode and set `rwx` on the folder (also as default ACL) and
      `rw` on the file;
    - backup with `--numeric-owner` stored the owner as `1001/1001`, where
      the archive without it stored the name `steam/steam`; delete, restore
      and `./prospects-access.sh`: the same checksum, the container's user
      as owner;
    - with `MAXPLAYERS=2` in `icarus.env` and `Environment=MAXPLAYERS=4` in
      the quadlet, the server got `MaxPlayers=4`;
    - `runsteamcmd.sh` with the image's `awk` (mawk): the floats
      `40.000000`, `30.000000` and `5.000000`, `AsyncTaskTimeout=60` in
      `Engine.ini`, `LoadProspect=testb` loaded and saved again; an INI
      test kept values with `&`, `|`, `\` and `/` as they are, and handled
      a file with Windows line ends.
- Test VM, 2026-12-04 (Fedora 45, Podman 6.1.3, buildah 1.46.1), the image
  built with `build.sh`, the quadlet of this README with `NETWORK_WAIT=30`,
  outgoing DNS blocked with nftables:
  - `/usr/libexec/podman/quadlet -dryrun -user`: `Restart=always`,
    `RestartSec=30s`, no `--pull` on the `podman run` line.
  - DNS blocked, unit started: `Waiting for DNS`, exit after 35 s ("the
    installation is left as it is"), the next start exactly 30 s later, no
    `Start request repeated too quickly`; a test file in the volume stayed.
  - DNS back while the unit was retrying: the next start went on to SteamCMD
    and downloaded.
  - A reboot with DNS blocked from early in the boot until 75 s after it:
    linger started the unit after `network-online.target`; it waited and
    exited, started again 30 s later, DNS came during that wait, and
    SteamCMD verified the existing installation (not deleted, the test file
    still there).
- Test VM, 2026-12-04 (Ubuntu Server 26.10, Docker 29.7.2 from Ubuntu's
  `docker.io`, `docker-buildx` 0.36.1, no Podman),
  `build-docker-steamcmd-wine.sh` of commit fa8ee68 with `IMAGE_NAME=localhost/icarus-dedicated-server`:
  - as a regular user in neither the `docker` group nor rootless mode:
    `permission denied` on `/var/run/docker.sock`; with `docker.io` alone
    Docker also printed the legacy builder's `DEPRECATED` warning;
  - as a user in the `docker` group, with `docker-buildx`: exit 0 in 69 s,
    no warnings;
  - as another user with rootless Docker (`rootlesskit` 2.0.2, `uidmap`,
    `dbus-user-session`, `slirp4netns`, linger on, set up with
    `dockerd-rootless-setuptool.sh install`; the setup and the build ran
    through `sudo -iu <user>` with `XDG_RUNTIME_DIR` set by hand, not from
    a login session; `docker info` showed `name=rootless`): exit 0 in 70 s,
    no warnings;
  - both images: `id` in the image prints `uid=1000(steam)`.\
    The image of the `docker` group build: 5 layers, 204 MB content size
    (203,608,827 bytes; `docker save` 203,625,472 bytes), 803 MB on disk;
    `docker history` layers 91.5 MB (base) and 508 MB (the `RUN`).\
    `docker build --squash` printed that the flag is removed with BuildKit;
    `docker export` and `docker import` gave 1 layer, 203 MB, and no environment
    variables.\
    The server was not started.
- Test VM, 2026-12-04 (Fedora 45, Podman 6.1.3, buildah 1.46.1,
  podman-compose 1.6.0), the image built with `build.sh`, the quadlet with
  `SHUTDOWNNOTJOINEDFOR` and `SHUTDOWNEMPTYFOR` at 3600:
  - the Fedora 45 cloud image had neither `systemd-container` (for
    `machinectl`) nor `acl` (for `setfacl`); both were installed with `dnf`;
  - the quadlet before this change (Podman's default `SIGTERM`):
    `systemctl --user stop` took 10.4 s, `StopSignal SIGTERM failed to stop
    container … resorting to SIGKILL`, exit status `137`, unit `failed`;
  - `StopSignal=SIGINT` (with `StopTimeout=60` in this test;
    `SaveGameOnExit=true` in `ServerSettings.ini`) with a player in the
    prospect `sigtest2`, 2 min 48 s after its last autosave: the stop took
    2.5 s, exit status `58`, the prospect file had the same `sha256sum` and
    time afterwards, and the log had no `RecordToProspectSaveState` line
    after the stop; the same with
    `PodmanArgs=--tty` (a terminal for the container);
  - the quadlet of this README (`StopSignal=SIGINT`,
    `SuccessExitStatus=58`): the stop took 2.3 s, the unit `inactive` with
    `Result=success`;
  - `compose.yml` of this README with `podman compose`: the container's
    stop signal `SIGINT`, `podman compose down` took 2.9 s (saving not
    checked with compose);
  - `CREATEPROSPECT=Tier1_Forest_Recon_0 1 false sigtest` with no player
    created no prospect in 75 minutes, and `LOADPROSPECT=sigtest2` saved for
    the first time only after the player joined, 45 minutes after the start.
- Test VM, 2026-12-04 (Ubuntu Server 26.10, systemd 261), a test account
  with the shell `/usr/sbin/nologin` and linger on:
  - `systemd-container` was not installed; `machinectl` came with it;
  - `sudo machinectl shell <account>@ /bin/bash`, interactive: the shell ran
    as the account, `XDG_RUNTIME_DIR=/run/user/<UID>`, and
    `systemctl --user is-system-running` printed `running`;
  - `sudo systemctl --user -M <account>@ status default.target`: exit 0;
  - `sudo su - <account> -s /bin/bash -c …`: `XDG_RUNTIME_DIR` and
    `DBUS_SESSION_BUS_ADDRESS` empty, `systemctl --user` failed with
    `Failed to connect to user scope bus via local transport`;
  - `sudo su - <account>` without `-s`: `This account is currently not
    available.`
- Production, 2026-12-02: the image runs one of the owner's servers; a
  player logged in and started a prospect.
- Game PC, 2026-12-02 (Fedora 45, Steam with Proton): the firewall rule for
  the LAN tab and the favourites workaround.
- An earlier version of the Dockerfile, 2026-12-02: built and run with
  rootless Docker 29.10.1 on a Fedora 45 VM without Podman: SteamCMD
  installed the server and the server started.
- Dev container, 2026-12-05: `runsteamcmd.sh` with the DNS wait, SteamCMD,
  the settings and the server start replaced by stubs, for
  `STEAMCMD_UPDATE` unset, empty, `true` and `false`, with and without an
  installed server, and with `yes` and `FALSE`.\
  SteamCMD ran in every case except `false` with an installed server.\
  `yes` and `FALSE` stopped the script with the error.\
  The DNS wait itself ran with a stubbed lookup that failed: with `true`, and
  with `false` and no installed server, the script exited with the error;
  with `false` and an installed server, it started the server after the wait.
- Dev container, 2026-12-05, the same stubs with a faked weekday:
  `Fri` on a Friday and `Fri,Sat` on a Saturday ran SteamCMD; `Fri` on a
  Thursday and `Fri,Sat` on a Sunday skipped it; `Fri` without an installed
  server ran it.\
  `fri`, `Fri,`, `Friday` and `yes` stopped the script with the error.
- Server host, 2026-12-05 and 2026-12-06, an account that moved from a
  setup with the whole game server in `$HOME/game` (image 1.19):
  - The prospects moved as in
    [Move from the earlier setup](#move-from-the-earlier-setup); the server
    showed on the LAN tab and loaded the prospect.
  - The image pulled from a registry, and the host files unpacked from it.
  - The copy for `UserNS=nomap` measured (see
    [Start at boot with a quadlet](#start-at-boot-with-a-quadlet)).
  - `update-image.sh` of image 1.28 (its first version), to move from 1.27
    to 1.28: `--dry-run` showed only the `Image=` line.\
    A run that had written the files stopped before the restart; the next
    run with `--now` went on with the restart, the container ran 1.28, and
    the log showed `--> STEAMCMD_UPDATE=Fri, today is Sun: SteamCMD
    skipped`.\
    That rerun did not remove the old image; since 1.29 a rerun takes the old
    image from the running container (tested with stand-ins).

Not tested:

- Running the current image with Docker, and `compose.yml` (rootless
  Docker); an earlier Dockerfile was run, see above.
- The Docker build of the current Dockerfile on another distribution than
  Ubuntu 26.10, and with Docker's own packages; `docker push`; the rootless
  Docker setup from a real SSH or desktop login.
- `build-docker-steamcmd-wine.sh` with Podman.
- More than 8 players.
- DIRECT CONNECT with the game port.
- `SAVEGAMEONEXIT` when the server process ends by itself.
- Whether `SHUTDOWNEMPTYFOR` makes the save when the last player leaves (only
  30 s was measured, see
  [Restart the server every day](#restart-the-server-every-day)), and that
  save after a lost connection.
- `stop_signal` with Docker.
- A stop during a save.
- `STEAMCMD_UPDATE` in a running container (only with stubs, see above), and
  with compose.
- `Timezone=local` in the quadlet: that the container's day is the host's.
- `update-image.sh` and the daily restart on a server: the player query
  (tested against a stand-in that answers like a Steam server), the autosave
  wait, a failed restart, a stopped server and the move of a `STEAMCMD_UPDATE`
  line from `icarus.env` (tested with stand-ins for `podman`, `systemctl` and
  `journalctl` only).
- That Icarus reports its real number of players in the Steam server query
  (the server answers the query: the LAN tab and the favourites find it);
  with a wrong 0 the restart would not wait for the autosave.
- The Steam server query from the host to `127.0.0.1` on the published
  query port (rootless Podman's default network); without an answer the
  scripts wait.
- That `/home/steam/.wine` is new after a restart of the quadlet (see
  [Why the Wine prefix is not kept](#why-the-wine-prefix-is-not-kept)).
