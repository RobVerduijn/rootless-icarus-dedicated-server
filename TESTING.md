# Testing the rootless Icarus dedicated server

What was tested for [README.md](README.md), on which system, and what was
not.\
The README holds the instructions; the test statements are here.

## Contents

- [What was tested, by test system](#what-was-tested-by-test-system)
  - [Other checks and measurements](#other-checks-and-measurements)
- [Not tested](#not-tested)

## What was tested, by test system

*What ran on which system.*

- Test VM, 2026-12-02 (Fedora 45, Podman 6.1.3, buildah 1.46.1,
  podman-compose 1.6.0, SELinux enforcing):
  - `build.sh` (buildah, the tested way to build) and `podman build -f
    Dockerfile --squash-all` as a regular user without extra flags (no
    `--cap-add`, no `--device /dev/fuse` and no `--security-opt` label
    option): both exit 0.\
    The contents and the size of the image (tag 1.26) were checked: 578.8 MB
    uncompressed (578839262 bytes, measured with `podman image inspect
    --format '{{.Size}}'`).\
    The compressed size was not measured.
  - First run: SteamCMD failed with state `0x602` until the mount point was
    created in the image (fixed).
  - The server host files unpacked from the image with the command in
    [Getting the server setup onto the host](README.md#getting-the-server-setup-onto-the-host)
    (the `podman run … tar` block, as written).\
    The image was not pulled from a registry there: the test copied it with
    `podman save` and `podman load`, so the `podman login` and
    `podman pull` block of that section did not run.\
    `UID_MIN` is 1000 in the image's `/etc/login.defs`, and `id steam`
    in the image prints `uid=1000(steam) gid=1000(steam)` (measured).
  - `useradd -m steam` gave `steam:589824:65536` in `/etc/subuid` and
    `/etc/subgid`.
  - Joining from a game client on a desktop through the Steam favourites (the
    server on the test VM, reached through port forwards on the KVM host).\
    The Steam client's Connect only starts the game and does not join the
    server (tested); the join was in the game.\
    Creating prospects:
    - failed with the folder owned by the account (`nobody` inside the
      container) and write access only through an ACL: creating a prospect
      from the game did nothing, although Wine could write a file there, so
      it is not plain write access that was missing;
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
    In this test the volume was `icarus-files_icarus-server`, so it was a
    second volume next to the quadlet's `icarus-server`, and SteamCMD
    downloaded the game server again into it.\
    Back to the quadlet with `./prospects-access.sh` worked.
  - The checks of
    [Checking that it runs rootless](README.md#checking-that-it-runs-rootless)
    with the quadlet: `podman top` showed `steam`, `590824`, `none` (user, `huser`,
    `capeff`), and `[no-new-privileges]`, `container_t`.\
    The list of dropped capabilities, with the quadlet and with compose, was
    `CAP_CHOWN CAP_DAC_OVERRIDE CAP_FOWNER CAP_FSETID CAP_KILL
    CAP_NET_BIND_SERVICE CAP_SETFCAP CAP_SETGID CAP_SETPCAP CAP_SETUID
    CAP_SYS_CHROOT`, with `[no-new-privileges]` and a label
    `system_u:system_r:container_t:s0:` with categories, which is SELinux
    confinement of the container.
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
    `dbus-user-session`, `slirp4netns`, linger on (without it the daemon stops
    at the user's last logout), set up with
    `dockerd-rootless-setuptool.sh install`; the setup and the build ran
    through `sudo -iu <user>` with `XDG_RUNTIME_DIR` set by hand, not from
    a login session; `docker info` showed `name=rootless`): exit 0 in 70 s,
    no warnings; with these packages no AppArmor change was needed (Ubuntu's
    `apparmor` package has a profile `/etc/apparmor.d/rootlesskit`);
  - both images: `id` in the image prints `uid=1000(steam)`.\
    The image of the `docker` group build: 5 layers, 204 MB content size
    (203,608,827 bytes; `docker save` 203,625,472 bytes), 803 MB on disk;
    `docker history` layers 91.5 MB (base) and 508 MB (the `RUN`), about
    600 MB unpacked in all, against 578.8 MB for the squashed Podman image.\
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
    prospect `sigtest2` (one prospect, one player, measured once), 2 min
    48 s after its last autosave: the stop took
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
  - The cause of the empty LAN tab was measured on 2026-12-02: the game
    broadcasts a server query and the server answers from its own address;
    the firewall of the game PC does not recognise the answer as a reply and
    drops it (measured).
  - The game only broadcasts to query ports 27015 to 27020, 26900 to 26905,
    4242 and 27215 (measured with tcpdump).
  - A server in a virtual machine behind NAT (for example libvirt's default
    network) never shows on the LAN tab, even with port forwards (tested
    2026-12-02).
  - DIRECT CONNECT, measured: after CONFIRM the game sent no packet at all to
    the address (LAN address and public address, query port; packet capture
    on the game PC).
  - The workaround, adding the server to the favourites of the Steam
    application, was tested on 2026-12-02.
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
- Dev container, 2026-12-13, bash 5.3.15, shellcheck 0.11.0:
  `update-image.sh` with the log file, against stand-ins for `podman`,
  `systemctl`, `journalctl` and `python3`:
  - A run without players showed only the log file and one result line; the
    log held every step, the diff and the SteamCMD line; the log had mode
    600. A second run said there was nothing to change.
  - A dry run showed the diff and one result line, also with its output
    redirected to a file (nothing garbled).
  - A failed image inspect, a failed `daemon-reload` and a failed restart
    showed the error and the log file; after the files were changed also the
    command back to the old unit file.
  - SIGTERM and SIGINT during the autosave wait showed "Stopped", the log
    file and, after the files were changed, the command back.
  - Players on the server with no autosave, and no SteamCMD line in the
    server log, showed a warning and "Done, with the warnings above".
  - After 12 runs, 10 logs were left.
  - Not tested: stderr on a socket (a systemd service).
- Server host, 2026-12-05 and 2026-12-06, an account that moved from a
  setup with the whole game server in `$HOME/game` (image 1.19):
  - The prospects moved as in
    [Moving from the earlier setup](README.md#moving-from-the-earlier-setup);
    the server showed on the LAN tab and loaded the prospect.
  - The image pulled from a registry, and the host files unpacked from it.
  - The copy for `UserNS=nomap` measured on 2026-12-05 in an account with
    only the image 1.27 (581 MB), before and after the first container with
    `--userns=nomap`:
    - `podman images`: 581 MB, then 1.16 GB
    - the storage folder (`podman unshare du -sx
      $HOME/.local/share/containers/storage`): 579,360 KiB, then
      1,269,936 KiB
    - the entry `"mapped-layers"` (the copy) in
      `overlay-images/images.json`: 0, then 1
    - in other accounts with `UserNS=nomap`, after `systemctl --user stop`:
      still 1.16 GB; after `podman rmi` and the next start: 1.16 GB again
  - `update-image.sh` of image 1.28 (its first version, built for the test on
    a server), to move from 1.27
    to 1.28: `--dry-run` showed only the `Image=` line.\
    A run that had written the files stopped before the restart; the next
    run with `--now` went on with the restart, the container ran 1.28, and
    the log showed `--> STEAMCMD_UPDATE=Fri, today is Sun: SteamCMD
    skipped`.\
    That rerun did not remove the old image; since 1.29 a rerun takes the old
    image from the running container (tested with stand-ins).
- Test VM, 2026-12-10 (Fedora 45, Podman 6.1.3), an account with linger,
  the image built from this version's Dockerfile, the quadlet of this
  repository with only `Image=` (the local test image) and
  `STEAMCMD_UPDATE=false` changed, the prospects folder prepared with
  `prospects-access.sh`, each command in a `machinectl shell`:
  - First start: the server was not installed, SteamCMD ran, the server
    started.
  - `systemctl --user restart icarus`: SteamCMD skipped.
  - `podman unshare touch ~/Prospects/U && systemctl --user restart icarus`:
    the log showed the forced update, SteamCMD completed, the server started,
    and `U` was gone from the folder.
  - A restart after that: SteamCMD skipped.
  - The server stayed active, with no restarts by systemd; no line of the
    game's own log named `U`.
  - A plain `touch ~/Prospects/X` (without `podman unshare`) created a file
    too.
  - `U` created, then the command that cancels a forced update (see
    [Force game update](README.md#force-game-update)): the start
    skipped SteamCMD.
  - After the last change of `runsteamcmd.sh` (a marker that cannot be
    removed gives a warning instead of stopping the start), the image was
    built again and the forced update repeated, with the same result.

### Other checks and measurements

*Checks that are not a test system: journals, a binary, a package, a copy of
files.*

- Tag 1.33 (WineHQ `wine-devel`), 2026-12-22, on a KVM test host (Fedora 45,
  Podman 6.1.4, buildah 1.45.2, rootless as a regular user; base image
  `debian:forky-slim` of 2026-12-18):
  - Built with `build.sh` (buildah) and with `podman build -f Dockerfile
    --squash-all`.\
    Both logs show "Wine: wine-devel 11.23~forky-1 from WineHQ"; WineHQ's
    forky repository also had 12.0~rc3~forky-1 that day.\
    Both images are 802.4 MB (802399474 and 802403145 bytes, `podman image
    inspect`), before the placeholder package.
  - Run hardened (`--userns=nomap --cap-drop=ALL
    --security-opt=no-new-privileges --network=none`) as `steam`:
    `wine --version` printed `wine-11.23`, `wine cmd /c ver` printed
    "Microsoft Windows 10.0.19045", and `wineboot -i` ended with exit 0.
  - No `*.a` files were left.\
    The PE files have no debug sections (`objdump -h`, 0 debug sections).
  - The key part of `install-wine.sh`, in the dev container with gpg: the
    real key file passed and became the keyring with WineHQ's key only; the
    same file with a second key appended, and a file with only another key,
    stopped with the ERROR line.
  - After that change, both builds again (same results, 802.4 MB); the
    keyring in the image is `/etc/apt/keyrings/winehq-archive.gpg`.
  - The version selection with sample `apt-cache madison` lines: 11.23 over
    11.10 and 11.9 and 12.0~rc3; 12.0~forky-1 over 11.23~forky-2; only an rc,
    or nothing: an empty result, so the script stops with its ERROR line.
  - The game server on the same host, in a hardened container
    (`--userns=nomap --cap-drop=ALL --security-opt=no-new-privileges`,
    `--stop-signal=SIGINT`, a volume for the server) with the full image
    (802.4 MB):
    - SteamCMD installed app 2089300 (10.5 GB).
    - The log reached "LogInit: Display: Starting Game." and "No player
      found".
    - `podman stop` ended with exit 58, the status the unit file counts as
      success.
  - Then `install-wine.sh` with the placeholder package (no scanner, media,
    audio or display libraries): 459 MB.\
    The server started from the same volume with `STEAMCMD_UPDATE=false` and
    reached "Starting Game.".\
    Its Wine errors, compared with the full image: the same
    `nodrv_CreateWindow`, `setupapi` and `rundll32` lines, plus "Failed to
    load libgnutls" and a `wineusb` line.
  - `objdump -p` on the game files:
    - `IcarusServer-Win64-Shipping.exe`, `EOSSDK-Win64-Shipping.dll`,
      `sentry.dll`, `crashpad_handler.exe` and `CrashReportClient.exe` import
      `winhttp.dll`.
    - `steamclient64.dll` imports `crypt32.dll` and `secur32.dll`.
  - With `libgnutls30t64` added, both builds again: 464311538 bytes (buildah)
    and 464315208 bytes (Dockerfile).
    - Both logs show "Wine: wine-devel 11.23~forky-1 from WineHQ".
    - `gpg` is not in the image.
    - `wine --version` printed `wine-11.23` in a hardened run.
    - The server started with the buildah image and reached "Starting Game."
      and "No player found".\
      No line about GnuTLS; the `wineusb` line remains.\
      `podman stop` ended with exit 58.
  - The server's network traffic, with the slim image of 374083a: a capture
    with pasta's own option (`--network pasta:--pcap,<file>`, the container
    otherwise hardened as above, `STEAMCMD_UPDATE=false`), read with
    `tshark`.
    - The capture holds the first 107 s after the start (498 packets); pasta
      wrote nothing after that, so a Steam client's query and a player
      connection are not in it.
    - TLS connections (11 handshakes, 10 of them TLS 1.3): to
      `o879863.ingest.sentry.io:443` (Sentry), `api.steampowered.com:443`
      and to Steam servers (`cmp1-ams1.steamserver.net` on 443 and 27018,
      `cmp2-ams1` on 27018, `cmp1-fra1` on 27020).
    - Plain HTTP: `test.steampowered.com/204` and certificate revocation
      lists from Let's Encrypt (`*.c.lencr.org`, about 750 kB), which Windows
      certificate checking (crypt32) fetches.
    - No connection to Epic Online Services in that time.
  - The server executable's imports (`objdump -p`): among others `d3d9.dll`,
    `d3d11.dll`, `dxgi.dll`, `D3DCOMPILER_43.dll`, `OPENGL32.dll`,
    `DSOUND.dll`, `WINHTTP.dll`, `CRYPT32.dll`, `bcrypt.dll`.
  - `apt-get install -s --no-install-recommends libsane1` in
    `debian:forky-slim`: 134 packages, among them `perl-modules-5.44`,
    `systemd`, `udev`, `libpoppler166`, `gpg` and `gpg-agent`.
  - The leak check at the end of `install-wine.sh`, run on its own in both
    images:
    - In the full image (without the placeholder) it stopped with exit 1 and
      listed `libasound2t64`, `libavcodec63` and others.
    - In the slim image it passed.
  - In the slim image as root, `apt-get install -s libx11-6` would install
    the real `libx11-6` with `libxcb1`, `libxau6`, `libxdmcp6` and
    `libx11-data`.\
    A derived image can therefore install a covered library by name.
  - After the review fixes (leak check, temp file clean-up), both builds once
    more: 464311538 bytes (buildah) and 464315209 bytes (Dockerfile), both
    with `wine-11.23`, the placeholder and `libgnutls30t64`, no `gpg`, an
    empty `/tmp`.\
    The game server was not started again with these builds: the changes
    touch only the build.

- Restore (date not recorded): the restore was tested after the folder was
  emptied; removing the `LOADPROSPECT` line again once the server ran was
  tested.
- Fedora 45, 2026-12-05 (shadow-utils 4.20.0), on a copy of the account files
  under `/tmp`: `useradd` wrote `!`, and `passwd --status` showed `L`.
- One production server's journal, August to November 2026: all 33 stops ended
  in a kill after 10 seconds with the quadlet's earlier `SIGTERM` (also in
  [CRASH-ANALYSIS-2026-11.md](CRASH-ANALYSIS-2026-11.md)); no crash came
  within 27 hours of a start (also there; that this prevents most crashes is
  not proven).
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
    That this setting makes the save is inferred: no other value was
    measured.
  - After the last player left (2026-12-04, `Quit` at 12:16:11):
    `RecordToProspectSaveState complete` 31 s later, then `LeavingMap`,
    `EnteringMap to WaitingToStart` and `ResetActiveProspect - ProspectID:
    NULL` in the same second.\
    The game wrote no further line until the next player joined (14:16:07).
  - A server that nobody joined since its start (2026-12-04, 10:33:21, server
    host): `ResetActiveProspect - ProspectID: NULL`, then `OnResUserTicket :
    No player found` as the last game lines.\
    The same pair appeared at each start on the test VM (2026-12-02).
- Steam client, 2026-12-05: the **Game Servers** window does not always open
  on the tab **Favorites** (seen on 2026-12-05).
- A test of the script's functions (date not recorded): with `DEBUG=1` the
  `JOINPASSWORD` value appeared five times in the trace.
- The server executable, 2026-12-02 (`strings`): the names of the five options
  that RocketWerkz's documentation does not list are in it.
- Image 1.27 against 1.26, 2026-12-05: `du -x -k` in the image gave 581,196
  KiB against 579,188 KiB for tag 1.26; the 2 MB are newer libraries, mainly
  `libcurl4-gnutls` (new) and FFmpeg 9.1 (compared with `dpkg-query` in both
  images).
- The package contents of Debian trixie's amd64 Wine package (checked): no
  32-bit Windows DLLs.
- After the first start of a server (a test VM, date not recorded): the game
  server in the volume took about 10 GB (measured with `du`).
- Linger off (date not recorded): the user's containers were stopped at
  logout (seen in testing, before the quadlet set `StopSignal=SIGINT`: exit
  137; not measured since).

## Not tested

*What did not run.*

- Running the current image with Docker, and `compose.yml` (rootless
  Docker); an earlier Dockerfile was run, see above.
- `docker compose up -d` was not tested.
- The Docker build of the current Dockerfile on another distribution than
  Ubuntu 26.10, and with Docker's own packages; the rootless
  Docker setup from a real SSH or desktop login.
- `build-docker-steamcmd-wine.sh` with Podman.
- A build with Docker's legacy builder (used without `docker-buildx`).
- The push of the image to a registry, with Podman and with Docker (the test
  did not push; it moved the image with `podman save` and `podman load`).
- The setup tool of Docker's own packages (`docker-ce-rootless-extras`), and
  switching off Docker's system daemon, which Docker's rootless page suggests
  when nobody uses it.
- `podman system migrate` for an account that has used Podman before.
- A missing `icarus.env`: that Podman's `--env-file` then fails and the
  container does not start.
- That Podman reads `icarus.env` as it is, so that quotes would become part of
  the value
  ([podman-run(1), `--env-file`](https://docs.podman.io/en/latest/markdown/podman-run.1.html#env-file-file)).
- The unit's `Wants=` and `After=podman-user-wait-network-online.service` on
  RHEL or Rocky (tested with Podman 6.1.3 on Fedora 45 only).
- That rootless Docker maps the range of `/etc/subuid` the same way as Podman
  without `nomap`, so that the owner `prospects-access.sh` sets fits.
- `userns_mode: nomap` with `podman-compose`.
- Tags 1.28, 1.29, 1.30, 1.31 and 1.32: their contents and sizes are not
  measured yet.
- The RCON command `ReturnToLobby`: whether the server saves the prospect
  before it returns to the lobby, and how long that takes.
- A backup of a running server (the test ran the backup with the server
  stopped).
- A stop while the server writes a save may leave the prospect file
  incomplete.
- That an image without the file `U` (1.29 and earlier) ignores it and leaves
  the file in the folder.
- That players whose game has the new version may not be able to join a
  server that does not.
- DIRECT CONNECT with the game port (hosting providers' guides say to enter
  the game port).
- The star in front of each server in the **INTERNET** and **LAN** lists
  presumably adds the server to the favourites.
- The explanation of `FIBERFOLIAGERESPAWN` and `LARGESTONERESPAWN` (the
  author's, not documented by RocketWerkz) is not measured.
- More than 8 players.
- `SAVEGAMEONEXIT` when the server process ends by itself.
- Whether `SHUTDOWNEMPTYFOR` makes the save when the last player leaves (only
  30 s was measured, see
  [How the daily restart works](REFERENCE.md#how-the-daily-restart-works)),
  and that
  save after a lost connection, with three or more players, and with other
  prospects.
- `stop_signal` with Docker.
- `STEAMCMD_UPDATE` with weekdays and `true` in a running container (only
  with stubs, see above; `false` ran on the test VM), and with compose.
- The file `U` when SteamCMD fails: that the start that systemd tries 30 s
  later runs SteamCMD again (only with stubs: `U` stayed), and with compose.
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
  [Why the Wine prefix is not kept](REFERENCE.md#why-the-wine-prefix-is-not-kept));
  that a restart gives a new prefix comes from the source (`ConvertContainer`
  in Podman 6.1.3).
