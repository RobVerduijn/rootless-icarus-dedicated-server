# Crash analysis, November 2026

Root cause analysis of the crashes of one production Icarus dedicated server
(rootless Podman, user `icarus`, quadlet `icarus.service`).

## Summary

The server crashed three times between 2026-07-24 and 2026-11-30 (the
whole journal), all in November. All three are the same kind of fault: an
access violation inside Unreal Engine's garbage collector, at a different
address each time, and each after more than a day of uptime. Host memory, memory
limits and the memory mapping limit were measured and were far from their
limits. Wine was not ruled out, but nothing points to it either.

**Conclusion: most likely a bug in the Icarus server itself.** The crashes
suggest a reference to an object that no longer exists. This cannot be
proven without the game's source code or a crash dump, but none of the
measured causes on our side remain. The server also sends its crash reports
to the developer: the process list (`podman top`) shows a `crashpad_handler`
that uploads to Sentry.

**Mitigation:** the server restarts by itself after a crash. It also
restarts every day shortly after 04:00, after the next autosave, which installs the
weekly update and keeps the uptime under a day (see
[Mitigation](#mitigation)).

**Found on the way:** the server never shut down cleanly. Every stop in the
journal ended in a kill after 10 seconds; most likely Podman's stop signal
does not reach the server
(see [Stopping the server](#stopping-the-server)).

## The crashes

From the user journal of `icarus` on the host (2026-07-24 to
2026-11-30). Uptime and memory peak are from systemd's `Consumed …` line:

| Crash | Started | Uptime | Memory peak |
| --- | --- | --- | --- |
| 2026-11-04 (Wed) 19:16:30 | 2026-11-03 15:28 | 1 d 3 h 48 min | 14.2G |
| 2026-11-12 (Thu) 21:12:48 | 2026-11-10 12:23 | 2 d 8 h 49 min | 16.1G |
| 2026-11-30 (Mon) 17:51:08 | 2026-11-27 10:53 | 3 d 6 h 57 min | 11.4G |

### 2026-11-04

```text
Unhandled Exception: EXCEPTION_ACCESS_VIOLATION reading address 0x0000003700000078
[Callstack] UPackage::`scalar deleting destructor'()
[Callstack] FAsyncPurge::TickPurge()
[Callstack] IncrementalDestroyGarbage()
[Callstack] IncrementalPurgeGarbage()
[Callstack] CollectGarbageInternal()
[Callstack] CollectGarbage()
[Callstack] UEngine::LoadMap()
```

The garbage collector ran during a map load.

### 2026-11-12

```text
Unhandled Exception: EXCEPTION_ACCESS_VIOLATION reading address 0x00007f0e67dc2900
[Callstack] FGCCollector<8>::HandleObjectReference()        GarbageCollection.cpp
[Callstack] FPersistentFrameCollectorArchive::operator<<()  UObjectGlobals.cpp
[Callstack] FObjectProperty::SerializeItem()                PropertyObject.cpp:98
[Callstack] FArrayProperty::SerializeItem()                 PropertyArray.cpp:326
[Callstack] UStruct::SerializeBin()                         Class.cpp:1094
```

systemd reported for the stopped unit: `Consumed 9h 49min 52.598s CPU time
over 2d 8h 49min 35.777s wall clock time, 16.1G memory peak, 4K memory swap
peak`, exit status `3/NOTIMPLEMENTED`, then `Scheduled restart job, restart
counter is at 1`. In the log, the new container started at 21:12:50.

### 2026-11-30

```text
Unhandled Exception: EXCEPTION_ACCESS_VIOLATION reading address 0xffffffffffffffff
[Callstack] TFastReferenceCollector<FGCReferenceProcessor<8>,FGCCollector<8>,FGCArrayPool,8>::ProcessObjectArray()
            FastReferenceCollector.h:751
```

In the log, the container died at 17:51:08; the kernel log shows the next
container's start at 17:51:09.

### What the three have in common

- **The same component.** All three crashes are in the garbage collector
  (`FGCCollector`, `FastReferenceCollector`, `IncrementalPurgeGarbage`),
  which follows and frees game objects. It read an invalid address each
  time (once `-1`). That suggests a reference to an object that was freed
  or never created.
- **More than a day of uptime.** No crash came within the first 27 hours
  after a start, in four months of runs (the number of shorter runs was
  not counted).
- **No lead: a boss fight.** Before the two later crashes the log shows the warning
  `Attempted to access index 0 from array 'CallFunc_GetMontageSections_ReturnValue'
  of length 0 in '/Game/BP/AI/Bosses/BT/BTTask_PlayMontage…'`: on 2026-11-12
  repeatedly from 20:53, minutes before the crash; on 2026-11-30 at
  17:50:05, 63 s before it. But the whole journal has it on almost every
  day of play (up to 187 times a day), so it says nothing about crashes.
- **The same prospect:** `Hardia` on `OpenWorld_Styx`, on 2026-11-12 and
  2026-11-30 (the 2026-11-04 crash was not checked for it).

## Ruled out

Measured on 2026-11-30 about an hour after the restart (`podman ps`:
"About an hour ago"), as the user `icarus` unless noted. The commands are
in `check-server-health.sh`. These are values after a restart, not at the
moment of a crash; memory grows with uptime (16.1 GB peak after 2 days 8
hours on 2026-11-12, against 5.4 GB after an hour).

- **Memory mapping limit** (`vm.max_map_count`): the limit is `1048576`, the
  server process used `54348` mappings. Checked because Windows games under
  Wine can need more than the old kernel default of 65530; Fedora 39 raised
  its default to 1048576 for that reason
  ([Fedora change](https://fedoraproject.org/wiki/Changes/IncreaseVmMaxMapCount)).
  Even with growth over a longer uptime, the count would have to grow about
  19 times to reach the limit.
- **Host memory:** 30 GiB total, 21 GiB available, 18 MiB of 8 GiB swap
  used. The 2026-11-12 peak of 16.1 GB also fitted, with a swap peak of 4K.
- **Container memory limit:** `HostConfig.Memory` is `0`, the unit has
  `MemoryMax=infinity` and `MemoryHigh=infinity`; the container used
  5.452 GB. No limit.
- **Out-of-memory kill:** 2026-11-30: the kernel log from 17:45 to 17:52
  (read as root) has no out-of-memory message. 2026-11-12: no kernel log
  was read, but the process exited with status `3` after its own crash
  report, not with a kill signal (`9/KILL`).

**Not ruled out:**

- **Wine.** All three call stacks are in game code, but a fault that only shows
  under Wine's memory handling cannot be excluded. Settling it would take
  the same prospect on a Windows server, or another Wine version.
- **Hardware** (memory or CPU faults on the host). No other service on
  the host was reported to fail; not checked further.

## Messages that are probably not the cause

- `ntlm_auth was not found` / `no NTLM support`: Wine looks for Samba's
  `ntlm_auth` when something first uses Windows network authentication.
  It appeared 23 s (2026-11-30) and 21 s (2026-11-12) before the crash,
  but the whole journal has it 35 times on 19 days, mostly without a crash.
- `PHYSX: … Foundation destruction failed due to pending module references`:
  in the log after the crash report, while the crashed process shuts down.
- `x86/split lock detection: #AC: CHTTPClientThre/… took a split_lock trap`
  (kernel log, from 17:51:14): from the new server process after the
  restart (Steam's HTTP thread). In the kernel's default mode this slows
  the thread down and logs; it does not stop the process. It is left on: a
  split lock locks the memory bus for all cores, and the slowdown keeps one
  process from slowing down the whole host and its other services.
- `SELinux: mount invalid. Same superblock, different security settings for
  (dev cgroup2, type cgroup2)` (kernel log, 17:51:09): at the start of the
  new container.

## Mitigation

- **Restart after a crash:** `Restart=always` in the quadlet
  ([icarus.container](icarus.container)); seen working after all three
  crashes.
- **Daily restart at 04:00:** [install-daily-restart.sh](install-daily-restart.sh)
  installs a systemd user timer.
  - It keeps the uptime under a day. No crash came within the first 27
    hours after a start, so this may prevent most of them; if crashes
    still come within a day of a start, uptime is not the cause.
  - It installs the weekly game update (Thursday night or Friday morning),
    because the entrypoint runs SteamCMD at every start, and replaces the
    manual restart after an update. An update released after 04:00 on
    Friday arrives on Saturday at 04:00, or with a manual restart.
  - It waits for the next autosave (`RecordToProspectSaveState complete`
    in the log, at most 7 minutes) before restarting, because a stop is a
    kill (next section). With no prospect running (the server returned to
    the lobby), there is presumably no autosave and nothing to lose: it
    restarts after the wait.
  - It also starts a server that was stopped on purpose, and revives one
    that is in the `failed` state.
- **Little lost progress:** the server saves every 5 minutes
  (`GAMESAVEFREQUENCY=5`), so a crash loses at most 5 minutes.

## Stopping the server

Every stop in the journal is a kill: all 33 stops from 2026-08-12 to
2026-11-27 show `StopSignal SIGTERM failed to stop container
icarus-dedicated-server in 10 seconds`, and the unit exits with `137` (the
kill signal). `SaveGameOnExit` therefore presumably never runs, and a kill
during a save could damage the prospect.

The most likely cause (not verified): the entrypoint ends with
`exec wine …`, so Wine is the container's main process (PID 1). Either Wine
does not turn `SIGTERM` into anything the Windows program sees, or, as PID 1
in the container, it has no handler for it and the kernel drops the signal.

**Candidate fix, to test once:** stop with `SIGINT` instead. Wine turns
`SIGINT` into a Ctrl+C event for the Windows program, and Unreal Engine
servers on Windows normally react to Ctrl+C by saving and exiting. Neither
is verified for this server and Wine version. Test at a quiet time, with
players off, as the user `icarus` on the host:

```bash
podman kill --signal SIGINT icarus-dedicated-server
journalctl --user -u icarus.service -f
```

- **Works** when the log shows a save and the server's own exit within a
  minute, and the unit exits without `137`. Then set the stop signal in
  the quadlet (`[Container]`: `PodmanArgs=--stop-signal=SIGINT
  --stop-timeout=120`; `[Service]`: `TimeoutStopSec=150`) and check the next
  stop in the log.
- **Does not work** when nothing happens: `systemctl --user restart
  icarus.service` then kills it as before; the daily restart's wait for an
  autosave keeps the loss small.

## Open items

- **Passwords in the startup log (accepted risk).** `runsteamcmd.sh`
  (`update_ini_settings`) prints every setting at start, the join and admin
  passwords included, so they end up in the journal. The server's ini file
  stores them as plain keys anyway
  ([Rocketwerkz's ServerSettings.ini](https://github.com/RocketWerkz/IcarusDedicatedServer/blob/main/ServerSettings.ini)),
  and the container runs under a dedicated user with the `nologin` shell
  (`/sbin/nologin`) and a locked password. On the host, the ini file
  is readable by root and the service account; the journal also by members
  of `wheel` (who can become root anyway), `adm` and `systemd-journal`.
  Keep those last two groups empty or limited to administrators, and check
  what forwards or backs up the journal. Logs that leave the host (pasted,
  forwarded, backed up) are the real exposure: remove or mask the passwords
  before sharing a startup log.
  - On 2026-11-30 they did leave the host: the startup log was pasted into
    the analysis session (an external AI service, whose session files keep
    it). Rotating the admin and join passwords is the owner's decision.
  - During this analysis the account turned out to have an empty password
    (`passwd --status`: `NP`); it was locked on 2026-11-30.
- **Restarts depend on the registry and Steam.** With `Pull=always`, every
  start needs the registry; with `Restart=always` and the default restart
  limits, an unreachable registry can leave the server down. After two
  failed SteamCMD runs, `runsteamcmd.sh` deletes the installation (keeping
  the prospects) and downloads it again. A daily restart makes both more
  likely to happen.
- **The `SIGINT` test** in [Stopping the server](#stopping-the-server).
- When the crashes become frequent, or come within a day of a start:
  compare with other Icarus server operators' reports for that game
  version before changing anything on the host.
