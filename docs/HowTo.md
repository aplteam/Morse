[parm]:title = 'Morse - How-To'
[parm]:toc   = 2 3 4
[parm]:width = 1200


# Morse: how to run it

This document describes how to set up, run, update and watch Morse, either by starting the workspace directly or in a Docker container of its own. Why Morse works the way it does is described in the design document, `docs/Design.md` in [Morse's repository](https://github.com/aplteam/Morse).

Morse runs in an endless loop. Each pass reads the records the application has added to the notifications files since the last pass and hands each one to the Notifier for delivery. Morse then waits `interval` seconds (60 by default; see "The configuration file") and starts the next pass. A notification therefore usually reaches its recipients within `interval` seconds of being written. Morse keeps running until it is stopped. "The loop" in the design document lists everything a pass does.

Running the workspace directly suits trying Morse out, testing it and running it on Windows. The Docker container is meant for production next to an application that runs in Docker itself, such as the Tatin server.

![How a notification travels from the application to its recipients, and what watches Morse](Overview.svg{.landscape})

## What you need

* **The workspace.** `Admin.Make` puts `Morse-<version>.zip` into `Dist/`. It holds `Morse.dws`, `LICENSE`, `NOTICE.md`, this document as `HowTo.html` with its diagram `Overview.svg`, and the folder `Notifiers` with both Notifiers: `Notifiers/Postmark/Notifier.apln`, next to the configuration template `morse.cfg.template`, and `Notifiers/File/Notifier.apln`. `Make` runs under Dyalog 18.2, so the workspace can be loaded by 18.2 and any later version.
* **A Notifier**, the namespace script `Notifier.apln` that delivers a record. There are two in the repository:
  * `Notifiers/Postmark/`: sends email through Postmark. This is the one in the ZIP file.
  * `Notifiers/File/`: writes every record to a file instead of delivering it, for testing Morse without sending anything.

  What a Notifier of your own must look like is described in "The delivery mechanism" in the design document.
* **A configuration file**, described in the next section.
* **The folder with the notifications files** written by the application through MorseWriter. Morse only reads it.

## The configuration file

The configuration is a JSON5 file, so comments and trailing commas are allowed. Morse reads it from `morse.cfg` in the folder of the workspace (see "Running the workspace").

The ZIP file holds `morse.cfg.template`: every key below with its default, and the section of the Postmark Notifier. Copy it to `morse.cfg` next to `Morse.dws`, fill in the empty entries and replace the example addresses in `fallback`; until the empty entries are filled in, Morse refuses to start and says which entry is missing. In the repository, the template is in `Notifiers/Postmark/`.

| Key | Default | Meaning |
|---|---|---|
| `folder` | none, required | The folder with the notifications files. |
| `stem` | `"notifications"` | The first part of their names: Morse reads `<stem>-*.txt`. |
| `stateFolder` | none, required | Morse's own folder; see "The state folder". Created when it does not exist. |
| `notifierFolder` | none, required | The folder holding `Notifier.apln`. |
| `interval` | `60` | Seconds between two passes. |
| `stuckAfter` | `3600` | Seconds after which a record that keeps failing counts as stuck: Morse logs it and stops pinging `pingUrl`. |
| `pingUrl` | `""` | The URL of a dead man's switch, such as healthchecks.io, pinged after every pass. Empty means no ping. |
| `reloadWS` | `1` | `1` loads the workspace again when it has changed on disk. |
| `trapLevel` | `0` | `1` switches off the traps around the Notifier and the one at the top, so that an error suspends Morse where it happens. `2` switches off every trap, including those that turn an invalid line or configuration into a message. Use it in a session, not in a container. |
| `notifier` | `{}` | The Notifier's own section. Morse passes it to the Notifier's `Init` and `Run` without looking inside. |

Morse refuses to start with a configuration that has a key it does not know (a typo, most likely), a required key that is missing or empty, a `folder` that does not exist or that Morse cannot read, an `interval` or `stuckAfter` that is not a number greater than 0, a `reloadWS` other than 0 or 1, or a `trapLevel` other than 0, 1 or 2.

An example, as used in the Docker container:

```json5
{
  folder: "/app/ServerData/Notifications",
  stateFolder: "/state",
  notifierFolder: "/morse/Notifiers/Postmark",
  pingUrl: "https://hc-ping.com/…",
  notifier: {
    tokenFile: "/state/postmark-token",
    from: "notifications@tatin.dev",
    routes: [
      { types: ["crash"], to: ["…"] },
    ],
    fallback: { to: ["…"] },
  },
}
```

### The Postmark Notifier's section

| Key | Meaning |
|---|---|
| `tokenFile` | The file holding the Postmark server token, and nothing else. White space around the token is ignored. |
| `from` | The sender's address. It must belong to a sender signature or domain confirmed in Postmark. |
| `messageStream` | Optional, `"outbound"` by default. |
| `routes` | Optional: a list of routes, each for one or more types of record; see "Routes" below. |
| `fallback` | Optional: the route for every type that no route lists; see "Routes" below. |

How the email is built from a record, and how Postmark's answers are treated, is described in "The Postmark Notifier" in the design document.

#### Routes

Every record has a type, which the application sets when it writes the record: the Tatin server, for example, writes `crash`, `published` and `deleted`. A route says who gets the email for records of the types it lists. It is an object with `types`, a type or a list of types, and `to` and, optionally, `cc` and `bcc`, each an address or a list of addresses. `to` must not be empty; an empty `cc` or `bcc` means no copies. A type may appear in one route only. `fallback` is a route without `types`.

For each record, the Notifier takes the route that lists the record's type. If there is none, it takes `fallback`. If there is no `fallback` either, it gives up on the record, and the record goes to `failed.txt`. The type must match an entry in `types` exactly, including case. There must be at least one route or a `fallback`.

```json5
routes: [
  { types: "crash",     to: ["dev1@example.com", "dev2@example.com"], cc: "boss@example.com" },
  { types: "published", to: "gatekeeper@example.com" },
],
fallback: { to: "admin@example.com" },
```

Here a crash report goes to two developers, with a copy to a third person, and a published package goes to the gatekeeper. Everything else, such as a deleted package, goes to the admin. To send two types to the same people, list both in one route: `types: ["deleted", "published"]`.

A type can be any text, `package-deleted` for example: Morse compares it as text and never turns it into an APL name.

Keep a `fallback`, even when every type you know of has a route of its own, for two reasons:

* A record of a type the application only starts writing later would otherwise go straight to `failed.txt`, and nobody gets told.
* A typo in `types`, such as `Crash` or `crsah` for `crash`, leaves that type without a route. With a `fallback` its records still reach somebody, who can then spot the mistake; without it, they all end up in `failed.txt`.

### The file Notifier's section

It has one key, `folder`: where the Notifier writes `delivered.txt`, one line of JSON per record. The folder is created when it does not exist. Records with a `mode` let you test failures; see "The file Notifier" in the design document.

## The state folder

Morse keeps everything of its own in the state folder:

| File | Content |
|---|---|
| `cursor.json` | The notifications file and the byte offset up to which records have been delivered. Morse may leave `cursor.tmp` instead, and reads that when `cursor.json` is missing. |
| `heartbeat` | The time of the last pass, in UTC. |
| `Morse_<yyyymmdd>.log` | The log, one file per day. |
| `failed.txt` | One line of JSON per record Morse has given up on: `failedAt`, `message`, and the record as `record`, or as `line` when it was not a valid record. |

When Morse cannot start, it writes the reason into `startup-error.txt` next to the configuration file, not into the state folder: without a usable configuration there is no state folder. The file is deleted as soon as Morse has started successfully.

### The first start

Without a cursor, Morse starts with the oldest notifications file and delivers every record in it and in the files after it. To skip what has been written so far, create `cursor.json` before the first start, with the name of the newest file and its size in bytes as the offset:

```json
{"file":"notifications-2026.txt","offset":48213}
```

On Linux, `stat -c %s notifications-2026.txt` gives the size.

## Running the workspace

`⎕LX` starts Morse, which runs until it is stopped. Morse first makes the folder of the workspace the current directory, so relative names in the configuration refer to that folder. It reads its configuration from `morse.cfg` there, so with `C:\Morse\morse.cfg` in place, on Windows:

```
"C:\Program Files\Dyalog\Dyalog APL-64 18.2 Unicode\dyalog.exe" C:\Morse\Morse.dws
```

`MORSE_CONFIG` names another file instead, given either on the command line or as an environment variable:

```
"C:\Program Files\Dyalog\Dyalog APL-64 18.2 Unicode\dyalog.exe" C:\Morse\Morse.dws MORSE_CONFIG=C:/Morse/test.cfg
```

or:

```
set MORSE_CONFIG=C:/Morse/test.cfg
"C:\Program Files\Dyalog\Dyalog APL-64 18.2 Unicode\dyalog.exe" C:\Morse\Morse.dws
```

When Morse ends, the interpreter ends with one of these exit codes:

| Exit code | Meaning |
|---|---|
| 0 | Stopped by a weak interrupt, which is what `docker stop` sends, or, as a Windows service, stopped through the service. |
| 1 | Morse could not start: the configuration or the Notifier cannot be used. The reason is in `startup-error.txt`, and Morse prints it; in a container it shows up in `docker logs`. |
| 2 | An error nobody dealt with. It is in the log. |

To stop Morse on Windows, end the process, for example with the Task Manager. The cursor is saved after every record, so at most the record being delivered at that moment is delivered again after the next start.

When Morse runs as a Windows service, stop the service instead. Morse answers the Service Control Manager through the package ServiceState: it finishes the current pass, logs "Morse stops: the Windows service was asked to stop" and ends with exit code 0. Pausing the service holds Morse between two passes until the service is continued. Every request from the Service Control Manager shows up in the log.

### From a session

To run Morse in a session, for testing or for debugging, load the workspace without running `⎕LX` and call `Run` yourself. Its optional left argument is the number of passes; without it, Morse runs until it is interrupted:

```apl
      )XLOAD C:\Morse\Morse
      3 #.Morse.Run 'C:/Morse/morse.cfg'
```

`Run` returns the exit code instead of ending the interpreter. In the project itself, the function is `#.Morse.Morse.Run`. With `trapLevel` set to 1 or 2 in the configuration, an error suspends Morse where it happens (see the table above). You can also set the variable `#.Morse.TrapLevel` before calling `Run`. The configuration can raise that value while Morse runs but not lower it, and `Run` sets it back when it returns. Only `TrapLevel` reaches the traps that run before the configuration has been read.

## Running in a Docker container

The folder `Docker/` holds:

* `Dockerfile` and `entrypoint`: the image, with Dyalog 18.2, which starts `/morse/Morse.dws`.
* `BuildImage.sh`: builds the image `morse/v1`.
* `CreateMorseDockerContainer.sh`: creates the container `morse` with its mounts and a healthcheck. It does not start it.
* `start-morse.sh`: starts the container and sets its restart policy to `always`, so that Docker restarts it after a crash and after a reboot.
* `morse.cfg`: Morse's configuration for the Tatin server, with the addresses still to be filled in.

The container sees three folders:

| In the container | On the host | Content |
|---|---|---|
| `/morse` | `/var/morse/morse` | `Morse.dws`, `morse.cfg`, the folder `Notifiers` with the Postmark Notifier in `Notifiers/Postmark` and, when Morse cannot start, `startup-error.txt` |
| `/state` | `/var/morse/state` | the state folder, and the Postmark token |
| `/app/ServerData/Notifications` | `/var/tatin/prod/ServerData/Notifications` | Tatin's notifications folder, read-only |

The notifications folder is mounted at the path it has in Tatin's container, so the paths in a crash record's `attachments` work unchanged. For another application, change that mount in `CreateMorseDockerContainer.sh` and `folder` in the configuration.

### Setting up

1. Put the Dyalog installation file into `Docker/`. The Dockerfile expects `linux_64_18.2.45645_unicode.x86_64.deb`.
2. Create the folders, owned by user 1001, the user the container runs as:

   ```bash
   sudo mkdir -p /var/morse/morse /var/morse/state
   sudo chown 1001:1001 /var/morse/morse /var/morse/state
   ```
3. Unzip `Morse-<version>.zip` into `/var/morse/morse`, which puts the Postmark Notifier into `Notifiers/Postmark`, where `Docker/morse.cfg` expects it. Copy `Docker/morse.cfg` there and fill in the addresses, and `pingUrl` if there is a dead man's switch.
4. Put the Postmark server token into `/var/morse/state/postmark-token`, readable by user 1001 only:

   ```bash
   sudo chmod 600 /var/morse/state/postmark-token
   sudo chown 1001:1001 /var/morse/state/postmark-token
   ```
5. To skip the records written so far, create `/var/morse/state/cursor.json` (see "The first start").
6. In `Docker/`, build the image, create the container and start it. When the folder was copied from Windows rather than cloned with Git, the scripts and `entrypoint` have lost their executable bit, so restore it first; without it the image builds but the container cannot start:

   ```bash
   chmod +x *.sh entrypoint
   ./BuildImage.sh
   ./CreateMorseDockerContainer.sh
   ./start-morse.sh
   ```

### Watching it

* `docker ps` shows whether the container is running, and its health.
* `docker inspect --format '{{.State.Health.Status}}' morse` says `healthy` as long as Morse finishes a pass at least every 5 minutes. Keep `interval` well below that.
* `docker logs morse` shows what Morse printed: the reason when it cannot start.
* `/var/morse/state/Morse_<yyyymmdd>.log` is Morse's own log.
* `/var/morse/state/failed.txt` holds the records Morse has given up on.

### Stopping and starting

* `docker stop morse` stops Morse. It logs "Morse stops: interrupted" and ends with exit code 0. Docker does not restart a container that was stopped by hand, but it does start it again after a reboot, because of the restart policy `always`.
* `docker start morse` starts it again.
* `docker restart morse` does both.

### Changing things while Morse runs

At the start of every pass Morse checks whether the configuration file, `Notifier.apln` or the workspace has changed.

* **The configuration:** edit `/var/morse/morse/morse.cfg`. It takes effect with the next pass, except for `folder`, `stem` and `stateFolder`, which need `docker restart morse`; Morse logs that such a change is waiting for a restart.
* **The Notifier:** replace `/var/morse/morse/Notifiers/Postmark/Notifier.apln`. It is fixed again and its `Init` called again with the next pass.
* **The workspace:** replace `/var/morse/morse/Morse.dws`. With `reloadWS` set to 1, Morse loads it between two passes. Copy the new workspace next to the old one under another name first and then rename it, so that Morse never sees half a file.

A changed configuration or Notifier that cannot be used is logged once, and Morse carries on with the old one. It tries again when the file changes again.

### Updating the container

Changes to the configuration, the Notifier and the workspace need no new container; see "Changing things while Morse runs". A new image is needed when something inside it changes: the version of Dyalog, the `Dockerfile` or `entrypoint`. A container keeps the image it was created from, so after building the new image, the container has to be removed and created again.

That loses nothing. Everything Morse keeps lives in the two folders mounted from the host, `/var/morse/morse` and `/var/morse/state`, and those stay where they are. The cursor is saved after every record, so Morse carries on with the first record it has not delivered, including those written while it was down. Only the output of `docker logs` goes away with the container; Morse's own log is in the state folder.

As an example, this is how to move from Dyalog 18.2 to 19.0. Everything happens on the server, in `Docker/`.

1. Put the Dyalog 19.0 installation file for Linux into `Docker/`, for example `linux_64_19.0.<build>_unicode.x86_64.deb`.
2. Change the two lines in the `Dockerfile` that name the version:

   ```
   ARG DYALOG_RELEASE=19.0
   ARG DYALOG_VERSION=${DYALOG_RELEASE}.<build>
   ```

   `entrypoint` needs no change: the `Dockerfile` puts `DYALOG_RELEASE` into its path to the interpreter, `/opt/mdyalog/19.0/64/unicode/`. `dpkg -c` on the `.deb` file shows whether 19.0 installs into that folder.
3. Keep the old image under a name of its own, so that you can go back to it:

   ```bash
   docker tag morse/v1 morse/v1-18.2
   ```
4. Build the new image. It gets the name `morse/v1`, which the old image had until now:

   ```bash
   ./BuildImage.sh
   ```
5. Replace the container:

   ```bash
   docker stop morse
   docker rm morse
   ./CreateMorseDockerContainer.sh
   ./start-morse.sh
   ```
6. Check that it works: `docker logs morse` should show Morse starting, `docker ps` should report the container as `healthy` after the first pass, and the log in `/var/morse/state` should go on where it stopped.

The workspace stays as it is. `Admin.Make` saves it with Dyalog 18.2, and 19.0 can load it. The other way round does not work: a workspace saved by 19.0 cannot be loaded by 18.2. So when `Make` is moved to a later version, the image has to be updated first.

To go back to 18.2, give the old image its name again and replace the container once more:

```bash
docker tag morse/v1-18.2 morse/v1
docker stop morse
docker rm morse
./CreateMorseDockerContainer.sh
./start-morse.sh
```

Once the new version has proved itself, `docker rmi morse/v1-18.2` removes the old image.

## When something goes wrong

* **The container keeps restarting:** Morse cannot start. `docker logs morse` and `/var/morse/morse/startup-error.txt` say why, typically a mistake in the configuration, a missing token file, or a Notifier that does not fix.
* **Records are not delivered:** the log says "Not delivered, trying again on the next pass" together with the Notifier's reason. Morse keeps the order of the records, so the records after that one wait as well. After `stuckAfter` seconds the log says "Stuck" and the pings to `pingUrl` stop, so the dead man's switch raises the alarm. A wrong Postmark token, for example, ends up here.
* **A record is in `failed.txt`:** the Notifier gave up on it, or the line was not a valid record. Morse carries on with the next one. An invalid address in a route sends every record of that type there.
* **The container is unhealthy:** no pass has finished for 5 minutes. Either the loop hangs, or a pass is taking very long, for example because a large backlog is being delivered. The log tells which; when it shows no progress, `docker restart morse`.
* **A change has no effect:** look in the log for "changed but could not be established" or "changed but is invalid", or, for `folder`, `stem` and `stateFolder`, for "takes effect after a restart".






