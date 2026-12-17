# Morse

Morse decouples an application from the way its notifications reach people. The application writes a record to a file and carries on. A separate program, Morse, reads the file and hands each record to a delivery function of its own configuration: one that sends an email, an SMS, a TCP message or anything else.

This document records the design as it stands.

Morse comes with a How-to document, `HowTo.html` in the ZIP file that `Admin.Make` creates. It describes how to set up, run, watch and update Morse, directly or in a Docker container.

## Background

The Tatin server sends three kinds of notification: a crash report, a published package and a deleted package. Until recently they went out by SMTP through a Gmail account. That account has been cancelled, so the notifications have stopped.

Sending from inside the server had problems beyond the account:

* An SMTP conversation can take tens of seconds or never finish. A crash report is sent inside HandleError's `:Hold`, so a slow mail server delays the handling of the next crash, and a notification sent inside an HTTP request leaves the client waiting.
* There was no guard against a flood of crash reports: a recurring fault sent one email per occurrence, and any guard would have had to share the crash handler with the SMTP code.
* Credentials for the mail account lived in the server's INI file.
* The application had to know how a notification is delivered.

Writing a record to a file takes milliseconds and does not depend on anything outside the machine. Everything slow or fragile moves into a program of its own. None of this is specific to Tatin, hence a separate project.

## The two parts

* **MorseWriter** is a Tatin package the application calls. It appends one record to the notifications file and returns. It does not know how, or whether, the record will be delivered.
* **Morse** is a separate APL program that runs permanently (see "Running Morse"). It reads the records that have not been delivered yet and hands each one to the delivery function.

![How a notification travels from the application to its recipients, and what watches Morse](Overview.svg)

They live in two projects and two repositories: MorseWriter in `aplteam/MorseWriter`, Morse in `aplteam/Morse`. MorseWriter's README describes the file format in full, because that format is the contract between the two, and points to this document.

One repository for both would have been natural, since the reader and the writer have to agree on the format. It does not fit the tools, though:

* A Cider project produces one thing: one source tree, one set of dependencies, one `Make`. Here there are two products with different dependencies, and the application's dependencies must never end up in the package.
* Two Cider projects in subfolders of one repository would do for Cider, which pays no attention to Git. APLGit2, however, takes the folder of a project to be the root of its repository, and the GitHub user command tags every release `v<version>`, which two projects in one repository would share.
* Releasing one would merge the other's unfinished work into `main`.

Morse does not need MorseWriter at run time (see "Finding the files"). Its test cases use it, as a development dependency, to write realistic files.

## The notifications file

* **A single file per period, not a folder of files.** A human can open the file and read everything that was reported, for example when the delivery service is down for external reasons. A folder with one file per record would be harder to read.
* **Append-only.** Only the writer writes to the file, and it never changes or removes what is already there. Morse only reads. Nobody truncates or rewrites the file, so neither side needs a lock.
* **The file is the complete history** of what the application reported, whether or not it was delivered.

### One file per period

A new file is started each period. The period is configurable and defaults to a year; month, week and day are the alternatives. The stem is configurable as well:

| Period | File name |
|---|---|
| year (default) | `notifications-2026.txt` |
| month | `notifications-2026-11.txt` |
| week | `notifications-2026-W47.txt` |
| day | `notifications-2026-11-22.txt` |

Weeks are ISO 8601 weeks, so around New Year the ISO year can differ from the calendar year: 31 December 2026 falls into `2026-W53`, and so does 1 January 2027.

The writer picks the file from the time of writing, so nothing has to "rotate" anything: the first record of a new period simply creates a new file. Old files stay where they are until somebody deletes them.

### Records

One record per line, written as JSON (`⎕JSON` with `Compact←1`). JSON escapes line breaks, so a multi-line body of, say, a crash report still occupies a single line, and the file remains readable for a human.

The records are plain JSON, not JSON5. JSON5 allows comments and strings that continue over several lines, so a record could take up more than one line, and Morse, which splits the file at LF, could no longer rely on one record per line. Plain JSON also means any tool or language can read the file.

```json
{"type":"published","created":"2026-11-22T14:03:11","subject":"Package was published: aplteam-Foo-1.2.0","body":"…"}
{"type":"crash","created":"2026-11-22T14:05:40","signature":"DOMAIN ERROR|Foo[6]","attachments":["…/Errors/2026-11-22-140540.html"],"body":"…"}
```

* `type` is mandatory. It lets the delivery function decide who gets what; the application is not involved.
* `created` is added by the writer, in UTC, unless the record has one already.
* The application may add further fields. Morse passes the record on to the delivery function unchanged.

### Writing

* `⎕NTIE`, `⎕NAPPEND` with an explicit LF, `⎕NUNTIE`, per record. Not `⎕NPUT`, which writes CRLF on Windows: the bytes on disk should be the same on every platform, because Morse reads by byte offset.
* UTF-8. Records will contain non-ASCII characters (package names, descriptions).
* Threads within the application are serialised with a `:Hold`. The file name is computed inside the hold, so records arrive in time order even at the boundary between two periods.

## Reading

### Finding the files

Morse's configuration names the folder and the stem, not the period. Morse lists the files `<stem>-*.txt` in that folder and sorts them by name, which within one kind of period is also their order in time.

A change of period while files exist breaks that order: `notifications-2026-11.txt` sorts before `notifications-2026.txt`. Changing the period is therefore a manual step: let Morse deliver everything, stop it, then change the writer's period.

### The cursor

* Morse keeps a cursor in `cursor.json` in its state folder: the name of the notifications file and the **byte** offset up to which records have been delivered.
* The cursor is first written to `cursor.tmp`. Then `cursor.json` is deleted and `cursor.tmp` renamed to `cursor.json`: `⎕NMOVE` cannot replace an existing file, neither in 18.2 nor in 20.0. A crash can therefore leave only `cursor.tmp` behind, never half a cursor, and Morse reads `cursor.tmp` when `cursor.json` is missing.
* Each pass reads raw bytes from the cursor to the last LF and decodes them with `'UTF-8'⎕UCS`.
* An incomplete last line is a record still being written: it is picked up next time.
* The cursor moves forward after each record that the delivery function has dealt with, so delivery is at least once: if Morse dies between delivering and saving, it delivers that record again.
* When Morse reaches the end of its file and a later file exists, it reads the old file once more, to catch anything appended at the last moment, and then moves on to the beginning of the next one. An incomplete last line left behind in the old file can then never be delivered; Morse logs it as an error. MorseWriter writes each record with a single `⎕NAPPEND`, so this should not happen.
* When the cursor's file has gone, because somebody deleted it, Morse carries on with the next file and logs that.
* When the cursor does not point to the start of a line, its file has been rewritten since the cursor was saved: the offset is past the end of the file, or the byte before it is not an LF. That breaks the rule that the file is append-only, which can happen on a test server when somebody removes the test records. Morse logs it as an error and delivers the file again from the beginning, so records may arrive twice but none is lost. A rewritten file in which the old offset happens to fall on a line start goes unnoticed.

### The first start

Without a cursor, Morse starts at the beginning of the oldest file in the folder and delivers everything. MorseWriter has been writing records in production before Morse existed, and those are meant to be delivered.

To skip history, write `cursor.json` by hand before the first start.

## The delivery mechanism

The delivery code is a namespace script `Notifier.apln` in the folder named by `notifierFolder` in Morse's configuration. That is what makes Morse independent of the delivery channel: email through Postmark, SMS, a TCP message or anything else is a matter of writing a `Notifier`.

* The script must have a function `Run` (convention over configuration) that delivers a single record.
* The script may have a function `Init`.

Morse reads the file and fixes it in its own parent namespace, `##`: that is `#.Morse.Notifier` in the project and `#.Notifier` in the application. In both, that is the namespace holding Morse's packages, so the Notifier reaches them as `##.HttpCommand` and so on.

The name `Notifier.Run` comes from outside, so Morse checks it with `⎕ATX` before calling it: it must be a function that takes a left argument and returns a result. If it is not, Morse logs why and does not start.

### The `Init` function

Optional. When it exists, Morse calls it after fixing the Notifier, and again whenever the configuration or `Notifier.apln` has changed (see "Changes on the fly"). Its right argument is the `notifier` section of Morse's configuration as a namespace. A result, if any, is ignored.

### The `Run` function

```apl
 (result msg)←config Run record
```

* `record` is the record as a namespace, as `⎕JSON` returns it.
* `config` is the `notifier` section of Morse's configuration as a namespace, so recipients, tokens and the like live there rather than in the application. Morse never looks inside it.
* `result` is one of:
  * `1`: the record was delivered.
  * `0`: a transient failure. Morse keeps the order: it ends the pass here and tries the same record again on the next one.
  * `¯1`: a permanent failure, one that trying again will not cure. Morse logs it, appends it to `failed.txt` in its state folder and carries on with the next record.
* `msg` says why delivery failed, for Morse to log. It is empty when `result` is 1.

An error inside `Run` is trapped (specific error numbers, and the trap can be switched off for debugging) and treated as `0`. So is a result that is not a `1`, `0` or `¯1` together with a character vector.

A record that keeps failing with `0` is logged when it first fails and again only when the message changes, not on every pass.

`failed.txt` holds one line of JSON per record that failed permanently: `failedAt`, `message`, and the record as `record`. A line that is not a JSON object, or not valid UTF-8, is never handed to `Run`; it goes to `failed.txt` as well, with the raw text as `line` instead of `record`.

## Configuration

Morse's configuration is a JSON5 file, read with `FilesAndDirs.NGET` and `⎕JSON⍠'Dialect' 'JSON5'`. People write it by hand, so comments and trailing commas help, and it matches the other configuration files around Tatin and Cider. At start-up `LX` makes the folder of the workspace the current directory, with `FilesAndDirs.PolishCurrentDir`, and the configuration is `morse.cfg` there, so nothing has to be set. Relative names in the configuration refer to that folder as well. `MORSE_CONFIG`, on the command line or as an environment variable, names another file instead, for example to run two instances of Morse from one workspace. The keys are described in "The configuration file" in the How-to.

Unknown keys are rejected, so a typo does not go unnoticed.

Every trap in Morse depends on the variable `TrapLevel`, 0 by default. At 1, the traps around the Notifier's `Init` and `Run`, around the ping and at the top are off, so an error suspends Morse where it happened. At 2 every trap is off, including the ones that turn an invalid line or configuration into a message and the ones that only untie a file before signalling the error again. `trapLevel` in the configuration raises `TrapLevel` while `Run` runs, and `Run` sets it back when it returns. A value set by hand in a session therefore cannot be lowered by the configuration. Before calling a Notifier's `Init` or `Run`, Morse copies `TrapLevel` into the Notifier, so the Notifier's own traps follow it.

`Notifiers/Postmark/morse.cfg.template`, which goes into the ZIP file, repeats the keys and defaults of `CreateParms`, with a comment for each, so that whoever fills it in sees what every entry means. Generating it from `CreateParms` would have meant parsing that function's comments. Instead `Test_Template_001` checks that the template has exactly the keys `ConfigKeys` returns and the defaults `CreateParms` sets, that Morse refuses it until it is filled in, and that the Postmark Notifier accepts its section once it is.

`FilesAndDirs.NGET` rather than `⎕NGET`, because it tries again when the file is locked for a moment, for example by an editor that is saving it.

## Running Morse

### The loop

Morse runs permanently. Each pass:

1. checks whether the configuration, `Notifier.apln` or the workspace has changed (see "Changes on the fly");
2. delivers whatever has not been delivered yet, until the end of the files or a `0` from `Run`;
3. touches the file `heartbeat` in its state folder;
4. pings `pingUrl`, unless a record has been stuck for longer than `stuckAfter`;
5. waits `interval` seconds.

![One pass of Morse's loop](OnePass.svg)

### Changes on the fly

At the start of every pass Morse looks for changes, the way the Tatin server does with its INI file and its workspace:

* When the timestamp of the configuration file or of `Notifier.apln` has changed, Morse reads the configuration again, fixes the Notifier again, repeats the `⎕ATX` check and calls `Init` again.
* When such a reload fails (a half-saved configuration that `⎕JSON` rejects, a Notifier that does not fix, a `Run` that fails the check), Morse carries on with what it has, logs the failure once and tries again only when the timestamp changes again.
* `folder`, `stem` and `stateFolder` take effect only after a restart: a change to them would make the cursor meaningless or lose it. Morse logs that such a change is waiting for a restart. Everything else takes effect straight away.
* When the build ID of the workspace on disk differs from the one it had at start-up and `reloadWS` is 1, Morse does a `⎕LOAD ⎕WSID`. That happens only between passes; the cursor is saved after every record, so nothing is lost or delivered twice.

At start-up there is nothing to fall back on: a configuration or a Notifier that cannot be used ends Morse with exit code 1. Without a usable configuration there is no state folder and so no log, so Morse reports the reason in two other places: with `⍞`, which reaches `docker logs` from the runtime (`⎕←` does not), and in `startup-error.txt` next to the configuration file. Morse deletes that file once it has started successfully.

### When Morse itself fails

Morse writes its log with the APLTree `Logger` package into its state folder. One trap at the top logs any error that nobody else dealt with and ends Morse with a non-zero exit code; Docker then restarts it. The exit codes are 0 for a normal end, 1 when Morse cannot start (a configuration or Notifier it cannot use) and 2 after an error nobody handled. `docker stop` sends SIGTERM, which arrives as a weak interrupt, event 1002 (seen in the 20.0 runtime; to be checked in 18.2). The trap at the top catches 1002, and only 1002, so Morse logs that it was stopped and ends with 0. It does not trap 1000, which would also catch stops set in the Tracer or in RIDE. With `TrapLevel` 1 or more neither trap is active. As a Windows service, Morse runs in a thread of its own while the main thread waits in `⎕DQ`, so that the requests of the Service Control Manager reach the package ServiceState; Morse checks for a pause or a stop once a second while it waits between two passes, and a stop ends it with 0 as well. Morse does not use HandleError: it could not deliver its own crash report anyway.

### Who notices

Morse cannot report through itself that delivery is broken, so two other things watch it.

A Docker healthcheck fails when `heartbeat` is older than a few minutes, so a loop that hangs marks the container as unhealthy.

An external dead man's switch (healthchecks.io or similar) expects a ping from every pass and sends a message through its own channel when the pings stop. Morse does not ping while a record is stuck, so the same alarm goes off for a dead Morse, a dead host, a Postmark outage and a wrong token.

### Building

`Admin.Make` builds `Morse.dws`, reorganised the way Plodder's is: the code from `#.Morse.Morse` becomes `#.Morse`, the packages go into `#`, and `Admin` and `TestCases` are not part of it. `⎕LX` starts the loop. `LICENSE` and a `NOTICE.md` with the licences of the packages go next to the workspace, together with the Postmark Notifier and `morse.cfg.template`, a template for the configuration, and all of it into `Dist/Morse-<version>.zip`. `Make` must run under Dyalog 18.2, the version in Tatin's image: an interpreter cannot load a workspace saved by a later version.

Morse's dependencies are HttpCommand, FilesAndDirs, Logger and APLTreeUtils2. MorseWriter and Tester2 are development dependencies.

### With Docker: a container of its own

The following is discussed with a Tatin server as an example.

The Tatin server runs in a Docker container. Morse gets a container of its own rather than running inside the application's container or on the host:

* **The notifications are delivered when the application is down.** When the Tatin server crashes and HandleError ends in `⎕OFF`, its container stops. Morse in the same container would stop with it, and a server caught in a crash loop would never get its crash reports delivered when it matters most.
* **One process per container** is what Docker is built around. Two processes in one container need a supervisor, and Docker's restart policy would watch only one of them.
* **Secrets stay out of the application's container.** The Postmark token, or whatever the Notifier needs, lives in Morse's state folder only. The application, which faces the internet, never sees it.
* **The read-only mount enforces the design.** That Morse only reads the notifications files is guaranteed by the operating system. The cursor lives in Morse's own folder.
* **Docker does the restarting.** A restart policy brings a dead loop back.
* **Other applications can use Morse**, or a Morse of their own, by mounting their notifications folder.

Morse follows the practice of the Tatin server. The folder `Docker/` holds a copy of Tatin's Dockerfile with an entrypoint that starts `/morse/Morse.dws`, scripts that build the image, create the container and start it, and `morse.cfg`, the configuration for the Tatin server with the addresses still to be filled in. The steps are in "Running in a Docker container" in the How-to. The container is created like this:

```bash
docker create --name morse --user 1001 \
  --mount type=bind,source=/var/morse/morse,target=/morse \
  --mount type=bind,source=/var/morse/state,target=/state \
  --mount type=bind,source=/var/tatin/prod/ServerData/Notifications,target=/app/ServerData/Notifications,readonly \
  --health-cmd 'test -n "$(find /state/heartbeat -mmin -5)"' \
  --log-driver local morse/v1
docker update --restart always morse
```

* `/morse` holds `Morse.dws`, `morse.cfg` and the folder `Notifiers`; the Notifier Morse uses is `Notifiers/Postmark/Notifier.apln`. `Admin.Make` puts the workspace and the folder `Notifiers` into its ZIP file.
* `/state` holds the cursor, the heartbeat, the log, `failed.txt` and the Postmark token (mode 600).
* Tatin writes its crash reports into the sub-folder `reports` of its notifications folder (`[TRAP]Folder` in its INI file). One mount therefore covers the records and the reports. It uses the path the folder has in Tatin's container, so the paths in a crash record's `attachments` work unchanged. Morse's own files cannot live in `/app` for that reason.
* Morse reads `/morse/morse.cfg`, next to the workspace; `docker create -e MORSE_CONFIG=…` names another file. The entrypoint starts Dyalog with `exec`, so Dyalog gets Docker's signals and its exit code becomes the container's.
* The files in `Docker/` are checked out with LF line endings on every platform (see `.gitattributes`); a CRLF after `#!/bin/bash` would stop the entrypoint from running.

Both containers run on the same Linux kernel, and a bind mount is an ordinary directory on the host's file system, not a network share.

### To be checked on the server

* **File ownership.** Both containers run as user 1001, so Morse can read what the writer creates. Should that ever change, the writer has to create the files with group read permission.
* **Time zone.** Containers run on UTC unless told otherwise, which suits `created` and the period boundaries being in UTC.

## The Postmark Notifier

The repository holds a Notifier that sends email through Postmark's HTTP API, in `Notifiers/Postmark/`. The interface to Postmark is described in "Postmark: plan, 2026-11-25". It uses `##.HttpCommand`, a dependency of Morse.

Its section of Morse's configuration is described in "The Postmark Notifier's section" in the How-to.

The mail is built from the record:

* `To`, `Cc` and `Bcc` come from the route that lists the record's type, or from `fallback`.
* `Subject` is `record.subject`, or the type when there is no subject.
* `TextBody` is `record.body`, followed by every other field of the record as `name: value`, `type` and `created` first, except `attachments`, and except `subject` when it is the email's subject already. Values that are not text are shown as JSON.
* The files named in `attachments` are attached, with a media type judged by the extension. A file that does not exist, or one that would take the attachments past 9 MB of base64 (Postmark accepts 10 MB per email), is left out, and a line at the end of the text says so. The record's information still arrives. The email names a file by its name only and never shows its path, because paths on the server are none of the recipients' business.

`Init` checks this section and reads the token. A missing token file, a missing `from` or a route without addresses therefore stops Morse from starting, or a reload from taking effect.

Postmark's answers map onto `Run`'s result:

| Answer | Result | Meaning |
|---|---|---|
| HTTP 200, `ErrorCode` 0 | `1` | delivered |
| HTTP 422 with `ErrorCode` 300, 402, 403, 406 or 411 | `¯1` | something in this email: invalid address or body, inactive recipient, attachment type not allowed. Trying again will not help |
| HTTP 413 | `¯1` | the email is too large |
| HTTP 422 with any other `ErrorCode` | `0` | the account or the message stream: pending approval, unknown stream, IP not allowed. A configuration fault, so the record waits |
| HTTP 401 | `0` | wrong token: a configuration fault; the record waits, gets stuck, and the pings stop |
| HTTP 429, 5xx, no connection | `0` | transient |
| A type no route lists when there is no `fallback`, a record without a type | `¯1` | the message names the type |

An invalid address in a route also produces `ErrorCode` 300, so a typo there sends every record of that type to `failed.txt`. `failed.txt` and the log show it, but no alarm goes off.

The test cases call Postmark with the token `POSTMARK_API_TEST`. Postmark's documentation says it is for test emails "that don't actually get delivered" when "you just need to know if your data is valid". Tried on 2026-12-03, it answers HTTP 200 with "Test job accepted" for a valid email, and rejects an invalid `From` or `To` address, a missing body and an `.exe` attachment just as a real send would. It accepts any sender domain and any message stream, so those two show up only with the real token. A wrong token gets HTTP 401. The test that talks to Postmark reports itself as not applicable when there is no connection.

## The file Notifier

`Notifiers/File/` holds a Notifier for testing Morse itself. Whether email arrives is the Postmark Notifier's business, and its own test cases cover that. Everything else (reading, the cursor, retrying, `failed.txt`, the heartbeat, restarts, the Docker setup) can be tested without sending anything.

Its section of Morse's configuration has one entry, `folder`, which `Init` creates when needed. Every record it delivers becomes one line of JSON in `delivered.txt` in that folder, with the time of delivery in `deliveredAt` and the record in `record`.

A record's `mode`, when it has one, decides the answer. This is what a real service cannot give you: a record that fails for now and goes through later.

* `"later"`: `0`, as long as there is no file `allow` in the folder; once there is one, the record is delivered
* `"never"`: `¯1`
* `"crash"`: `Run` signals a DOMAIN ERROR, which Morse counts as `0`, until there is a file `allow`, like `"later"`. Without that, a record that always crashes would hold up every record after it for good
* anything else, or no `mode`: delivered

Real records have no `mode`, so a copy of a real notifications file is delivered in full; a few records with a `mode`, added by hand, test the rest. `Admin.Make` puts this Notifier into the ZIP file as well, in `Notifiers/File`; for a test, point `notifierFolder` at that folder instead of the Postmark one.

## Misc

### Flood control

A recurring crash produces a stream of near-identical records. Throttling them is essential, but it is left to the application.

### Time zone

`created` and the period boundaries are in UTC, which avoids the daylight-saving switch.

## Tatin as the first user

Tatin already writes its notifications with MorseWriter: `NotifyCrash`, `NotifyMaintenanceCrash`, `NotifyPublished` and `NotifyDeleted` call `WriteNotification`, which takes its parameters from the `[NOTIFICATIONS]` section of the INI file. The SMTP code and the `[EMAIL]` section are gone. The recipients that used to be there (`To`, `CC`, `gatekeeper`) belong in the `routes` of Morse's configuration.

Tatin's code needs nothing more. On the server, Morse's container mounts Tatin's notifications folder, which holds the crash reports as well, read-only (see "With Docker: a container of its own").


