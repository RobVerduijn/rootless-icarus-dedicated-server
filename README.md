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

The steps:

1. [Building the image](#building-the-image) on a build machine with
   `build.sh`, and push it to your registry.
2. [Preparing the server host](#preparing-the-server-host): the account, the
   server setup from the image, the save games folder, and optionally a
   harder account.
3. [Running the server](#running-the-server): quadlet, linger, firewall, and a
   check that it runs rootless.

## Contents

- [Where each step runs](#where-each-step-runs)
- [Building the image](#building-the-image)
  - [Preparing the build](#preparing-the-build)
  - [Building and pushing the image](#building-and-pushing-the-image)
  - [Building another way](#building-another-way)
- [Preparing the server host](#preparing-the-server-host)
  - [Creating the account that runs the server](#creating-the-account-that-runs-the-server)
  - [Opening a shell as the steam user](#opening-a-shell-as-the-steam-user)
  - [Getting the server setup onto the host](#getting-the-server-setup-onto-the-host)
  - [Keeping the save games on the host](#keeping-the-save-games-on-the-host)
  - [Making the steam account harder to misuse (optional)](#making-the-steam-account-harder-to-misuse-optional)
- [Running the server](#running-the-server)
  - [Starting at boot with a quadlet](#starting-at-boot-with-a-quadlet)
  - [Keeping it running after you log out](#keeping-it-running-after-you-log-out)
  - [Letting players in through the firewall](#letting-players-in-through-the-firewall)
  - [Starting with compose instead](#starting-with-compose-instead)
  - [Checking that it runs rootless](#checking-that-it-runs-rootless)
- [Maintaining the server](#maintaining-the-server)
  - [Starting, stopping and status](#starting-stopping-and-status)
  - [Updating the image](#updating-the-image)
  - [Restarting the server](#restarting-the-server)
  - [Setting the game update day](#setting-the-game-update-day)
  - [Force game update](#force-game-update)
  - [Checking the server health](#checking-the-server-health)
  - [Backing up the save games](#backing-up-the-save-games)
  - [Restoring the save games](#restoring-the-save-games)
  - [Moving from the earlier setup](#moving-from-the-earlier-setup)
- [Environment variables](#environment-variables)
- [Troubleshooting](#troubleshooting)
  - [Reading the logs](#reading-the-logs)
  - [The server does not show on the LAN tab](#the-server-does-not-show-on-the-lan-tab)
  - [The server is on no list, or DIRECT CONNECT shows nothing](#the-server-is-on-no-list-or-direct-connect-shows-nothing)
  - [The container stops when I log out](#the-container-stops-when-i-log-out)
  - [The container does not start](#the-container-does-not-start)
  - [A new prospect is not saved](#a-new-prospect-is-not-saved)
  - [The image is twice its size](#the-image-is-twice-its-size)

Explanations and reference: [REFERENCE.md](REFERENCE.md)

## Where each step runs

*Every command and action names the machine and the account it runs as.*

Every command and action says where it is done: a first line `# WHERE: <place>`
in a shell block, or a line `**Where:** <place>` before a step that is not a
shell command.\
The places are:

- server host, as root
- server host, as an administrator (sudo)
- server host, as the steam user (the account that runs the container; see
  [Opening a shell as the steam user](#opening-a-shell-as-the-steam-user))
- server host, as the account that runs rootless Docker (compose with Docker
  only)
- build machine, as a regular user
- build machine, as an administrator (sudo) (Docker only)
- game PC, as root, or with sudo (the Linux PC that runs the game client)
- Steam application (the Steam client window on the game PC, not the Icarus
  game)
- in the game (the Icarus client)

## Building the image

How it works: [How the build works](REFERENCE.md#how-the-build-works).

> If you must build on the server host, use a different account than the one
> that runs the container, with Podman or rootless Docker, never the `docker`
> group.

### Preparing the build

- buildah, to build with `build.sh`
- Podman, to push the image to the registry
- Podman or Docker, for the alternatives under
  [Building another way](#building-another-way) (Docker also needs
  `docker-buildx`, and rootless Docker or the `docker` group, see there)
- enough space to build the image
- a regular user with subordinate IDs (`/etc/subuid` and `/etc/subgid`):
  `useradd` creates them for a new user, see
  [Creating the account that runs the server](#creating-the-account-that-runs-the-server)

Check the user's lines (for more, see the
[rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md)):

```bash
# WHERE: build machine, as a regular user
grep "^$USER:" /etc/subuid /etc/subgid
```

### Building and pushing the image

`build.sh` is a symlink to `build-buildah-steamcmd-wine.sh`.\
Edit `build-buildah-steamcmd-wine.sh` itself, or use an editor that keeps
the symlink.\
An editor or `sed -i` that writes a new file replaces the symlink with a
regular file.\
In the examples the registry is `registry.example.com:5000`, the image is
`library/icarus-dedicated-server` and the tag is `1.33`.\
Use your own registry and tag.

**Step 1: set the image name and the tag.**

**Where:** build machine, as a regular user, in an editor: at the top of
`build-buildah-steamcmd-wine.sh` (`build.sh`), the line with `IMAGE_TAG`
becomes (your new tag):

```bash
IMAGE_TAG="1.33"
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

The build takes the newest Wine development release from WineHQ, without
release candidates.\
Why: [The image](REFERENCE.md#the-image).

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
./build.sh
```

> To build a fixed Wine version instead, set `WINE_VERSION`:
>
> ```bash
> # WHERE: build machine, as a regular user
> # Directory: this project directory
> WINE_VERSION=11.23~forky-1 ./build.sh
> ```

**Step 3: push the tag.**

Log in to your registry, then push the image under its tag.\
The server host takes it when you change the tag in its `Image=` line (see
[Updating the image](#updating-the-image)).

```bash
# WHERE: build machine, as a regular user
podman login registry.example.com:5000
podman push registry.example.com:5000/library/icarus-dedicated-server:1.33
```

### Building another way

#### Building with Podman from the Dockerfile

This build also takes the newest Wine development release from WineHQ,
without release candidates.

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
podman build --no-cache -t registry.example.com:5000/library/icarus-dedicated-server:1.33 -f Dockerfile --squash-all .
```

> To build a fixed Wine version instead, add `--build-arg`:
>
> ```bash
> # WHERE: build machine, as a regular user
> # Directory: this project directory
> podman build --no-cache --build-arg WINE_VERSION=11.23~forky-1 -t registry.example.com:5000/library/icarus-dedicated-server:1.33 -f Dockerfile --squash-all .
> ```

#### Building with Docker

A regular user cannot use Docker by default: the script then stops with
`permission denied while trying to connect to the docker API at
unix:///var/run/docker.sock`.\
There are two ways:
[Building with rootless Docker](#building-with-rootless-docker) (recommended) and
[Building through the docker group](#building-through-the-docker-group).

Install Docker and BuildKit first.

```bash
# WHERE: build machine, as an administrator (sudo)
sudo apt-get install docker.io docker-buildx
```

The script `build-docker-steamcmd-wine.sh` builds with Podman or, when Podman is
not installed, with Docker.\
It has no switch: on a machine with Podman installed it always builds with
Podman, so to build with Docker use a machine without Podman, and check that the
script's first line of output is `Using container engine: docker`.\
Set up one of the two ways below first.\
Set `IMAGE_TAG` at the top first, and `IMAGE_NAME` as for the buildah script
(the default at the top, or in the environment).\
It tags only the tag you set.\
It takes the newest Wine development release from WineHQ, without release
candidates, and has no way to pin a version: use `build.sh` or `podman build`
for that.

```bash
# WHERE: build machine, as a regular user
# Directory: this project directory
./build-docker-steamcmd-wine.sh
```

With Podman, push the image as in step 3 above.\
With Docker, log in to your registry and push the tag:

```bash
# WHERE: build machine, as a regular user
docker login registry.example.com:5000
```

```bash
# WHERE: build machine, as a regular user
docker push registry.example.com:5000/library/icarus-dedicated-server:1.33
```

##### Building with rootless Docker

Install the extra packages (`uidmap` gives `newuidmap` and `newgidmap`):

```bash
# WHERE: build machine, as an administrator (sudo)
sudo apt-get install rootlesskit uidmap dbus-user-session slirp4netns
```

Let the build user's daemon keep running when that user is not logged in
(without it the daemon stops at the user's last logout):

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
tool comes with `docker-ce-rootless-extras` (Docker's documentation):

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

The output contains `name=rootless`.

> If nobody on the machine uses the system daemon, Docker's rootless page
> suggests switching it off:
>
> ```bash
> # WHERE: build machine, as an administrator (sudo)
> sudo systemctl disable --now docker.service docker.socket
> ```

##### Building through the docker group

Use Docker's system daemon, which runs as root.\
Read
[Why the docker group is root on the build machine](REFERENCE.md#why-the-docker-group-is-root-on-the-build-machine)
first: the group makes the user root-equivalent.\
Add the build user to the group, then log out and in again so the group applies:

```bash
# WHERE: build machine, as an administrator (sudo)
sudo usermod -aG docker <build user>
```

How it works: [How the other builds work](REFERENCE.md#how-the-other-builds-work).

## Preparing the server host

### Creating the account that runs the server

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

Check that the password is locked:

```bash
# WHERE: server host, as root
passwd --status steam
```

The second field is `L` or `LK` for a locked password (see
[Making the steam account harder to misuse (optional)](#making-the-steam-account-harder-to-misuse-optional)).

Check the subordinate IDs of the account:

```bash
# WHERE: server host, as root
grep "^steam:" /etc/subuid /etc/subgid
```

An account without a line in these files gets one with `usermod
--add-subuids <first>-<last> --add-subgids <first>-<last> <user>`, with a
range that overlaps no other line in the file.

> If that account has used Podman before, Podman then has to pick up the new
> range:
>
> ```bash
> # WHERE: server host, as the steam user
> podman system migrate
> ```

How it works: [How the steam account is created](REFERENCE.md#how-the-steam-account-is-created).

### Opening a shell as the steam user

The steps below that say "as the steam user" run in a shell of that account.\
An administrator with sudo opens one with `machinectl`, which comes with the
package `systemd-container`.\
That package is often not installed by default.\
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
[Making the steam account harder to misuse (optional)](#making-the-steam-account-harder-to-misuse-optional)).

Why: [Why machinectl and not sudo su](REFERENCE.md#why-machinectl-and-not-sudo-su).

### Getting the server setup onto the host

In the examples the image is
`registry.example.com:5000/library/icarus-dedicated-server:1.33`: use your
registry and tag.

```bash
# WHERE: server host, as the steam user
# Directory: any
podman login registry.example.com:5000
podman pull registry.example.com:5000/library/icarus-dedicated-server:1.33
```

```bash
# WHERE: server host, as the steam user
# Directory: any
mkdir -p $HOME/icarus-files
podman run --rm --userns=nomap --cap-drop=ALL --security-opt=no-new-privileges --entrypoint tar registry.example.com:5000/library/icarus-dedicated-server:1.33 -c -C /opt/icarus/host . | tar -x -C $HOME/icarus-files
```

The files are now in `$HOME/icarus-files`.

The quadlet and the compose file name the example registry in `Image=` and
`image:`: change that to your own (see
[Starting at boot with a quadlet](#starting-at-boot-with-a-quadlet)).

How it works: [How the server setup gets onto the host](REFERENCE.md#how-the-server-setup-gets-onto-the-host).

### Keeping the save games on the host

> Coming from the earlier setup with the folder `$HOME/game` (image 1.25)?\
> Follow [Moving from the earlier setup](#moving-from-the-earlier-setup) instead
> of the steps here and of
> [Starting at boot with a quadlet](#starting-at-boot-with-a-quadlet).\
> It prepares the folder, moves your prospects, replaces the old quadlet and
> starts the server.

Prepare the prospects folder:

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
[Starting with compose instead](#starting-with-compose-instead)).\
Running it again does no harm.

How it works: [How the prospects folder is prepared](REFERENCE.md#how-the-prospects-folder-is-prepared).

### Making the steam account harder to misuse (optional)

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

How it works: [How the hardened account works](REFERENCE.md#how-the-hardened-account-works).

What the account needs: [What the steam account needs](REFERENCE.md#what-the-steam-account-needs).

## Running the server

### Starting at boot with a quadlet

For a regular user it needs to be located in the `.config/containers/systemd`
directory of the home directory of the user.\
The quadlet [icarus.container](icarus.container) is in the image; you
unpacked it in
[Getting the server setup onto the host](#getting-the-server-setup-onto-the-host).

> Coming from the earlier setup with the folder `$HOME/game` (image 1.25)?\
> Do not copy the quadlet here, because it would overwrite your old one.\
> Follow [Moving from the earlier setup](#moving-from-the-earlier-setup)
> instead: it keeps a copy of the old quadlet with your values, then replaces it.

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
Image=registry.example.com:5000/library/icarus-dedicated-server:1.33
```

Set the session name and the other `Environment=` lines there to your
values, one line per variable, for example:

```ini
Environment="SESSIONNAME=My Icarus Server"
```

A value with spaces needs quotes around the whole `KEY=value`, not around
the value alone, as in the example.\
`icarus.env` is the opposite: write values there without quotes, also when
they contain spaces.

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

Start it:

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
```

At the first start SteamCMD downloads the game server into the volume
(several GB), which takes a while.\
Follow it with `podman logs -f icarus-dedicated-server` (more in
[Reading the logs](#reading-the-logs)).

How it works: [How the quadlet reads its settings](REFERENCE.md#how-the-quadlet-reads-its-settings).

What it sets: [What the quadlet sets](REFERENCE.md#what-the-quadlet-sets).

### Keeping it running after you log out

To allow the container to run when the user is not logged in, enable linger
for the regular user account.

```bash
# WHERE: server host, as root
loginctl enable-linger steam
```

> If you need to disable linger:
>
> ```bash
> # WHERE: server host, as root
> loginctl disable-linger steam
> ```

How it works: [How linger works](REFERENCE.md#how-linger-works).

### Letting players in through the firewall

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

Several servers on one host: [Ports for several servers](REFERENCE.md#ports-for-several-servers).

### Starting with compose instead

The compose file is in the image; you unpacked it in
[Getting the server setup onto the host](#getting-the-server-setup-onto-the-host).

Stop the quadlet before you start compose, and the other way round: both use
the container name `icarus-dedicated-server` and the same ports.

Compose uses a second volume next to the quadlet's `icarus-server`, so SteamCMD
downloads the game server again (several GB).\
With compose the day for `STEAMCMD_UPDATE=Fri` is the day in UTC.

**Where:** server host, as the steam user, in an editor: in
`$HOME/icarus-files/compose.yml` the line `image:` becomes your image, for
example:

```yaml
    image: registry.example.com:5000/library/icarus-dedicated-server:1.33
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
When creating a prospect does nothing, see
[A new prospect is not saved](#a-new-prospect-is-not-saved).

**Where:** server host, as the steam user, in an editor: in
`$HOME/icarus-files/icarus.env` the two password lines become your
passwords:

```ini
JOINPASSWORD=<the password players type to join>
```

```ini
ADMINPASSWORD=<the admin password>
```

With Podman (needs a compose provider, such as podman-compose):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
podman compose up -d
```

With Docker:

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

How it works: [How compose differs from the quadlet](REFERENCE.md#how-compose-differs-from-the-quadlet).

### Checking that it runs rootless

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
With the quadlet it prints `steam`, `590824` and `none` (for a range that
starts at 589824).\
`590824` is the host ID of the container's user (a subordinate ID, not the
steam account's own ID), `none` means no capabilities.\
With compose the host ID is `590823`, and the capabilities `none` as well.

```bash
# WHERE: server host, as the steam user
podman inspect icarus-dedicated-server --format '{{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}} {{.ProcessLabel}}'
```

It prints, with the quadlet and with compose: the list of dropped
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

*Start, stop, update, restart, check, back up, restore and move.*

### Starting, stopping and status

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
systemctl --user stop icarus.service
systemctl --user status icarus.service
```

What the server does after a start: [Reading the logs](#reading-the-logs).

From an administrator account, see
[Opening a shell as the steam user](#opening-a-shell-as-the-steam-user).

A stop does not save the game: progress since the last autosave
(`GAMESAVEFREQUENCY`) is lost.

To lose less on a planned stop, make sure all players have left the prospect
(or kick them all as [admin](#environment-variables) in the game chat:
[`/ReturnToLobby`](https://github.com/RocketWerkz/IcarusDedicatedServer/wiki/Console---RCON-Commands)),
then wait until the server has torn down the prospect
([logs](#reading-the-logs)): the last lines of the log show
`ResetActiveProspect - ProspectID: NULL`; on a server that nobody joined, the
last line is `OnResUserTicket : No player found`.\
After players leave on their own, that takes about 30 s (`SHUTDOWNEMPTYFOR`).

Check the log:

```bash
# WHERE: server host, as the steam user
podman logs --tail 5 icarus-dedicated-server
```

Then stop the server:

```bash
# WHERE: server host, as the steam user
systemctl --user stop icarus.service
```

Details: [Why a stop does not save](REFERENCE.md#why-a-stop-does-not-save).

How it works: [How the quadlet becomes a unit](REFERENCE.md#how-the-quadlet-becomes-a-unit).

### Updating the image

On the build machine, set `IMAGE_TAG`, build and push the new tag, as in
[Building and pushing the image](#building-and-pushing-the-image).\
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
./update-image.sh --dry-run registry.example.com:5000/library/icarus-dedicated-server:1.34
```

Then run it:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./update-image.sh registry.example.com:5000/library/icarus-dedicated-server:1.34
```

How it works: [How the image update works](REFERENCE.md#how-the-image-update-works).

> Without the script: change the tag in the `Image=` line of
> `$HOME/.config/containers/systemd/icarus.container`, then reload and
> restart:
>
> ```bash
> # WHERE: server host, as the steam user
> systemctl --user daemon-reload
> systemctl --user restart icarus.service
> ```

Follow the start in [Reading the logs](#reading-the-logs).

A new image can bring changed host files.\
To see them, unpack them into a new folder next to your own copies (the
tag in the example is the new tag):

```bash
# WHERE: server host, as the steam user
# Directory: any
mkdir -p $HOME/icarus-files-new
podman run --rm --userns=nomap --cap-drop=ALL --security-opt=no-new-privileges --entrypoint tar registry.example.com:5000/library/icarus-dedicated-server:1.34 -c -C /opt/icarus/host . | tar -x -C $HOME/icarus-files-new
```

> With compose, change `image:` in `compose.yml` and run
> `podman compose up -d` again in `$HOME/icarus-files`.

### Restarting the server

Install a systemd user timer that restarts the server every day at 04:00:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./install-daily-restart.sh
```

Another time, another name of the server's unit, or another longest wait
(in whole minutes, 1 or more; keep it above `GAMESAVEFREQUENCY`):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
RESTART_TIME=05:30 ICARUS_SERVICE=icarus.service AUTOSAVE_WAIT_MINUTES=12 ./install-daily-restart.sh
```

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

What the server itself did at the restart: [Reading the logs](#reading-the-logs).

The restart also starts a server that you stopped on purpose.\
Disable the timer during maintenance, with the first command of the removal
below; to switch it on again, run `./install-daily-restart.sh` again in
`$HOME/icarus-files`.

Running it again overwrites the timer. To remove it:

```bash
# WHERE: server host, as the steam user
systemctl --user disable --now icarus-daily-restart.timer
rm ~/.config/systemd/user/icarus-daily-restart.{service,timer}
rm ~/.local/share/icarus/daily-restart.sh
systemctl --user daemon-reload
```

How it works: [How the daily restart works](REFERENCE.md#how-the-daily-restart-works).

### Setting the game update day

`STEAMCMD_UPDATE` sets on which days a start of the server runs SteamCMD,
which updates the game:

| Value | SteamCMD runs |
| --- | --- |
| `Fri` | at every start on a Friday |
| `Fri,Sat` | on Friday and Saturday |
| `true` (also without the line) | at every start |
| `false` | never, except for a server that is not installed yet |

Weekdays are written in English with three letters, `Mon` to `Sun`,
separated by commas without spaces.\
Another value stops the container with an error in the log, and the restart
policy starts it again until you correct the value.\
Weekdays need an image built from this version of the files: an older image
accepts only `true` and `false`, and stops with an error at `Fri`.

With the quadlet, first see what is there (a file from an earlier version may
miss the lines, and an older `icarus.env` may still have a `STEAMCMD_UPDATE`
line):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/.config/containers/systemd
grep -n 'STEAMCMD_UPDATE\|Timezone' icarus.container icarus.env
```

**Where:** server host, as the steam user, in an editor, in
`$HOME/.config/containers/systemd/icarus.container`, section `[Container]`:
change the value of the existing `Environment=STEAMCMD_UPDATE=` line (for
example `Fri` to `Sat`), and add these lines when they are missing
(`Timezone=local` makes it the host's day):

```ini
Timezone=local
Environment=STEAMCMD_UPDATE=Fri
```

Remove a `STEAMCMD_UPDATE` line from `icarus.env` in the same directory.\
Then reload the unit files and restart the server:

```bash
# WHERE: server host, as the steam user
systemctl --user daemon-reload
systemctl --user restart icarus.service
```

With compose, first see what is there:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
grep -n 'STEAMCMD_UPDATE' compose.yml icarus.env
```

**Where:** server host, as the steam user, in an editor, in
`$HOME/icarus-files/compose.yml`, under `environment:`: change the value of
the existing line, or add it when it is missing (the day is the day in UTC):

```yaml
      - STEAMCMD_UPDATE=Fri
```

Remove a `STEAMCMD_UPDATE` line from `icarus.env` in the same directory.\
Then create the container again (with Docker use `docker compose`):

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
podman compose down
podman compose up -d
```

How it works: [How the game update works](REFERENCE.md#how-the-game-update-works).

### Force game update

Put an empty file `U` in the prospects folder and restart:

```bash
# WHERE: server host, as the steam user
podman unshare touch ~/Prospects/U && systemctl --user restart icarus
```

How it works: [How the forced update works](REFERENCE.md#how-the-forced-update-works).

Follow the start in the log (see [Reading the logs](#reading-the-logs)): it shows
`Prospects/U exists: running SteamCMD (forced update)`, and then
`SteamCMD installation/update completed successfully.`

A forced update that keeps failing (Steam down, a full disk) repeats every
30 s.\
Each failed try also cleans the installation, so the next one downloads the
whole game server again.\
To cancel it, stop the server, remove `U`, and start it again without
SteamCMD:

```bash
# WHERE: server host, as the steam user
systemctl --user stop icarus && podman unshare rm ~/Prospects/U && systemctl --user start icarus
```

> An image without this change (1.29 and earlier) ignores `U`: the start
> then follows `STEAMCMD_UPDATE`, and the file stays in the folder.\
> Remove it with `podman unshare rm ~/Prospects/U`, or move to a new image
> (see [Updating the image](#updating-the-image)).
>
> With compose, set `true` in `$HOME/icarus-files/compose.yml` instead of
> using the file `U`, and create the container again (with Docker use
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

### Checking the server health

While the server runs:

```bash
# WHERE: server host, as the steam user
# Directory: $HOME/icarus-files
./check-server-health.sh
```

How it works: [How the health check works](REFERENCE.md#how-the-health-check-works).

### Backing up the save games

Make sure all players have left and the server has torn down the prospect
([how](#starting-stopping-and-status)), then stop the server:

```bash
# WHERE: server host, as the steam user
systemctl --user stop icarus.service
```

Then archive the prospects:

```bash
# WHERE: server host, as the steam user
# Directory: the home directory of the steam user
mkdir -p $HOME/backup
podman unshare tar --acls --numeric-owner -C $HOME/Prospects -cJf $HOME/backup/prospects.tar.xz .
```

Then start the server:

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
```

Copy the archive to another machine; `$HOME/backup` is on the same disk as
the prospects.

How it works: [How the backup and restore work](REFERENCE.md#how-the-backup-and-restore-work).

### Restoring the save games

Stop the server first, so that the game does not write while you restore:

```bash
# WHERE: server host, as the steam user
systemctl --user stop icarus.service
```

Then unpack the archive into the prospects folder:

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

To load a restored prospect at the start, add this line to
`$HOME/.config/containers/systemd/icarus.env`, with the name of the
prospect file without `.json`:

```ini
LOADPROSPECT=<name of the prospect>
```

Then start the server, and remove the line again once it runs.

```bash
# WHERE: server host, as the steam user
systemctl --user start icarus.service
```

Files that you copy into the folder in another way get their own mode.\
Run `./prospects-access.sh` again from `$HOME/icarus-files` (see
[Keeping the save games on the host](#keeping-the-save-games-on-the-host)).

Do not restore as root with `chown -R steam:steam /home/steam`.\
That also changes the owner of `~/.local/share/containers`, whose image files
belong to subordinate IDs.

How it works: [How the backup and restore work](REFERENCE.md#how-the-backup-and-restore-work).

### Moving from the earlier setup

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
[Starting at boot with a quadlet](#starting-at-boot-with-a-quadlet); your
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

How it works: [How the move works](REFERENCE.md#how-the-move-works).

## Environment variables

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
| `STEAMCMD_UPDATE` | `true` (the unit file and `compose.yml` set `Fri`) | When SteamCMD runs: `true`, `false` or weekdays such as `Fri`, see [Setting the game update day](#setting-the-game-update-day) |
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
  <SaveName>`, for example `Tier1_Forest_Recon_0 1 false MyProspect`.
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
  the risk of server degradation".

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
  A stop does not save, also with this setting `true` (see
  [Starting, stopping and status](#starting-stopping-and-status)).\
  Do not count on a save when the server process ends by itself.\
  When the last player leaves, the process keeps running and the server saves
  the prospect (see
  [How the daily restart works](REFERENCE.md#how-the-daily-restart-works)).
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
  The author's explanation, not documented by RocketWerkz: the game keeps
  track of the large stones you mine and the foliage you weed, and
  respawning them on load saves memory and CPU on long-running prospects.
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
The trace prints the passwords.\
Only the value `1` switches it on.\
Without `DEBUG` the passwords are hidden in the startup log.

## Troubleshooting

- [Reading the logs](#reading-the-logs)
- [The server does not show on the LAN tab](#the-server-does-not-show-on-the-lan-tab)
- [The server is on no list, or DIRECT CONNECT shows nothing](#the-server-is-on-no-list-or-direct-connect-shows-nothing)
- [The container stops when I log out](#the-container-stops-when-i-log-out)
- [The container does not start](#the-container-does-not-start)
- [A new prospect is not saved](#a-new-prospect-is-not-saved)
- [The image is twice its size](#the-image-is-twice-its-size)

### Reading the logs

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
- memory, uptime and crash dates: [Checking the server health](#checking-the-server-health)

### The server does not show on the LAN tab

Why: [Why the LAN tab stays empty](REFERENCE.md#why-the-lan-tab-stays-empty).

Fix: use the address of your server host in the rule (the example uses
192.168.1.10), and check the zone first:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --get-active-zones
```

It lists each active zone with its interfaces.\
The commands below use the zone `public`; if the game PC's network interface is
in another zone, put that zone's name after `--zone=` instead.

Before you add the rule, read what it does to the security of the game PC:
[What the LAN rule does to the security of the game PC](REFERENCE.md#what-the-lan-rule-does-to-the-security-of-the-game-pc)

Add the rule permanently:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --permanent --zone=public --add-rich-rule='rule family="ipv4" source address="192.168.1.10" source-port port="27015-27020" protocol="udp" accept'
sudo firewall-cmd --reload
```

To remove it, use the same command with `--remove-rich-rule`, then reload:

```bash
# WHERE: game PC, with sudo (or as root without sudo)
sudo firewall-cmd --permanent --zone=public --remove-rich-rule='rule family="ipv4" source address="192.168.1.10" source-port port="27015-27020" protocol="udp" accept'
sudo firewall-cmd --reload
```

### The server is on no list, or DIRECT CONNECT shows nothing

The Steam client has a menu for game servers.\
It is the Steam client that is used here, not the Icarus game.

Why: [Why DIRECT CONNECT shows nothing](REFERENCE.md#why-direct-connect-shows-nothing).

Workaround: add the server to the favourites of the Steam application.

**Where:** Steam application (the Steam client window, not the Icarus game)

1. Open the menu **View** → **Game Servers**.
2. Select the tab **Favorites**.\
   The window does not always open on that tab.
3. Click the **+** button at the bottom.
4. Enter the server's address and query port, for example:

   ```text
   192.168.1.10:27015
   ```

The **Game Servers** window then shows the server with its name, players and
latency.\
Its **Connect** button only starts the game, and does not join the server.\
Join the server in the game.

**Where:** in the game (the Icarus client)

1. Choose **SELECT CHARACTER** → **JOIN** → **DEDICATED SERVERS** (top
   right; the list opens on **INTERNET**).
2. Open the tab **FAVORITES**.
3. Choose **REFRESH**.

### The container stops when I log out

Without linger the user's containers are stopped at logout.\
Enable linger as described in
[Keeping it running after you log out](#keeping-it-running-after-you-log-out).

### The container does not start

- `icarus.env` must exist next to the unit file (it may be empty); without
  it Podman's `--env-file` most likely fails and the container does not
  start.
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
  (`NETWORK_WAIT`): [What this setup does not protect](REFERENCE.md#what-this-setup-does-not-protect)
  and [Environment variables](#environment-variables).
- SteamCMD fails with state `0x602` when the mount point of the prospects
  folder is missing in the image; the image of this project has the mount
  point.

Read what systemd and Podman say:

```bash
# WHERE: server host, as the steam user
journalctl --user -u icarus.service
podman logs icarus-dedicated-server
```

More on the logs: [Reading the logs](#reading-the-logs).

### A new prospect is not saved

When creating a prospect from the game does nothing, the prospects folder
most likely belongs to your account and not to the container's user.\
Run `./prospects-access.sh` again, as described in
[Keeping the save games on the host](#keeping-the-save-games-on-the-host).\
Why the folder must belong to that user:
[Why the container user is UID 1000](REFERENCE.md#why-the-container-user-is-uid-1000).

### The image is twice its size

Podman keeps a second copy of the image for `UserNS=nomap`; why:
[Why the image is twice its size](REFERENCE.md#why-the-image-is-twice-its-size).

Nothing is wrong.\
The copy of an image you no longer use goes with that image: list the images
and remove the old one (the examples name the image
`registry.example.com:5000/library/icarus-dedicated-server`; use your
own name and the old tag):

```bash
# WHERE: server host, as the steam user
podman images
podman rmi registry.example.com:5000/library/icarus-dedicated-server:<old tag>
```
