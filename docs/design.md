# Morse

Morse decouples an application from the way its notifications reach people. The application writes a
record to a file and carries on. A separate program reads the file and delivers each record by calling
a function named in its configuration: one that sends an email, an SMS, a TCP message or anything
else. This program is called Morse.

This document records the design as it stands. 

## Background

The Tatin server sends three kinds of notification: a crash report, a published package and a
deleted package. Until recently they went out by SMTP through a Gmail account. That account has been
cancelled, so the notifications have stopped.

Sending from inside the server had problems beyond the account:

* An SMTP conversation can take tens of seconds or never finish. A crash report is sent inside
  HandleError's `:Hold`, so a slow mail server delays the handling of the next crash, and a
  notification sent inside an HTTP request leaves the client waiting.
* There was no guard against a flood of crash reports: a recurring fault sent one email per
  occurrence, and any guard would have had to share the crash handler with the SMTP code.
* Credentials for the mail account lived in the server's INI file.
* The application had to know how a notification is delivered.

Writing a record to a file takes milliseconds and does not depend on anything outside the machine.
Everything slow or fragile moves into a program of its own. None of this is specific to Tatin, hence
a separate project.

## The two parts

* **The writer** is called by the application. It appends one record to the notifications file and
  returns. It does not know how, or whether, the record will be delivered.
* **Morse** is a separate APL program, started automatically (see below). It reads the
  records that have not been delivered yet and hands each one to the delivery function named in its
  own configuration file.

"Writer" and "Morse" are working names.

## The notifications file

* **A single file per period, not a folder of files.** A human can open the file and read
  everything that was reported, for example when the delivery service is down for external reasons.
  A folder with one file per record would be harder to read.
* **Append-only.** Only the writer writes to the file, and it never changes or removes what is already there.
  
  Morse only reads. Nobody truncates or rewrites the file, so neither side needs a lock.
* **The file is the complete history** of what the application reported, independent of whether or not it was delivered.

### One file per period

A new file is started each period. The period is configurable and defaults to a year;
month, week and day are the alternatives.

I propose to use these filenames, with the stem configurable:

| Period | File name |
|---|---|
| year (default) | `notifications-2026.txt` |
| month | `notifications-2026-11.txt` |
| week | `notifications-2026-W47.txt` |
| day | `notifications-2026-11-22.txt` |

Weeks are ISO 8601 weeks. That means the ISO year differs from the calendar year around New Year:
31 December 2026 falls into `2026-W53` while 1 January 2027 does too.

The writer picks the file from the time of writing, so nothing has to "rotate" anything: the first
record of a new period simply creates a new file. Old files stay where they are until somebody
deletes them.

### Records

One record per line, written as JSON (`⎕JSON` with `Compact←1`). JSON escapes line breaks, so a
multi-line body of, say, a crash report still occupies a single line, and the file remains readable
for a human.

```json
{"type":"published","created":"2026-11-22T14:03:11","subject":"Package was published: aplteam-Foo-1.2.0","body":"…"}
{"type":"crash","created":"2026-11-22T14:05:40","signature":"DOMAIN ERROR|Foo[6]","attachments":["…/Errors/2026-11-22-140540.html"],"body":"…"}
```

* `type` lets Morse's configuration decide who gets what. The application is not involved.
* The application must specify `type` and `created`.
* The application may add further fields: Morse passes the records on to the delivery function unchanged.

### Writing

* `⎕NTIE`, `⎕NAPPEND` with an explicit LF, `⎕NUNTIE`, per record. Not `⎕NPUT`, which writes CRLF on
  Windows: the bytes on disk should be the same on every platform, because Morse reads by
  byte offset.
* UTF-8. Records will contain non-ASCII characters (package names, descriptions).
* Threads within the application are serialised with a `:Hold`. The file name is computed inside
  the hold, so records arrive in time order even at the boundary between two periods.

### Reading and the cursor

* Morse keeps a cursor in a small state file of its own: the name of the notifications file
  and the **byte** offset up to which records have been delivered. 
* Each run reads raw bytes from the cursor to the last LF and decodes the data with `'UTF-8'⎕UCS`.
* An incomplete last line is a record still being written: it is picked up next time.
* The cursor moves forward only after the delivery function reports success, so delivery is at least
  once: If Morse dies between delivering and saving, it delivers that record again.
* When Morse reaches the end of its file and a file for a later period exists, it reads the
  old file once more, to catch anything appended at the last moment, and then moves on.

## The delivery mechanism

1. The code must live in a namespace script `Notifier` 
1. The script must have at least a function `Run` (convention over configuration) which takes a left and right argument and handles the delivery for a single record.
1. The script may also have a function `Init`. 

That is what makes Morse independent of the delivery channel: email through Postmark, SMS, a TCP message or anything else is a matter of implementing it within that function.

Loading mechanism:

The delivery code must be available as a namespace script `Notifier.apln` in the folder `Morse/ToBeLoaded`. It can be brought into the WS with `⎕FIX 'file://...`

### The `Init` function

This is optional. If defined it will be executed at start-up time. The function must accept a right argument: Morse's configuration as a namespace. 

It should not return a result. If it does anyway, the result will be ignored.

May be used to load required code like `HttpCommand`, for example.

### The `Run` function

```apl
 (success msg)←config Run record
```

* `record` is the record as a namespace, as `⎕JSON` returns it.
* `config` is a namespace with the delivery function's own section of Morse's
  configuration, so that recipients, tokens and the like live there rather than in the application.
* `success` is a Boolean: 1 when the record was delivered, 0 when it was not, in which case Morse tries again later.
* `msg` is a character vector saying why delivery failed, for Morse to log. It is always empty
  when `success` is 1.

### Open

* What happens to a record that keeps failing: does Morse stop there and keep the order, or
  skip it after *n* attempts and record that somewhere?

## Running Morse

### Morse is a loop

Morse runs permanently: it delivers whatever has not been delivered yet, waits a minute
with `⎕DL 60` and starts again. Whatever starts it is responsible for restarting it when it dies.

On every pass it also touches a **heartbeat file** on its own state volume or folder. Its age answers
the question who notices that Morse has stopped: a heartbeat older than a few minutes means
the loop is no longer running, whatever the reason.

### With Docker: a container of its own

The following is discussed with a Tatin server as an example.

The Tatin server runs in a Docker container. Morse gets a container of its own rather than
running inside the application's container or on the host.

```yaml
services:
  tatin:
    volumes:
      - notifications:/notifications          # the writer appends here
  morse:
    restart: unless-stopped
    volumes:
      - notifications:/notifications:ro       # read-only: Morse never writes to it
      - morse-state:/state                    # cursor, heartbeat and Morse's own log
    secrets: [postmark_token]
    healthcheck: …                            # fails when the heartbeat file is too old
volumes:
  notifications:
  morse-state:
```

* **The notifications are delivered when the application is down.** When the Tatin server crashes
  and HandleError ends in `⎕OFF`, its container stops. Morse in the same container would stop
  with it, and a server caught in a crash loop would never get its crash reports delivered when it matters most.
* **One process per container** is what Docker is built around. Two processes in one container need
  a supervisor, and Docker's restart policy would watch only one of them.
* **Secrets stay out of the application's container.** The Postmark token, or whatever the delivery
  function needs, is a Docker secret of the Morse container only. The application, which faces the
  internet, never sees it.
* **The read-only mount enforces the design.** That Morse only reads the notifications file
  is guaranteed by the operating system. The cursor lives on Morse's own volume.
* **Docker does the watching.** `restart: unless-stopped` brings a dead loop back, and a healthcheck
  on the age of the heartbeat file marks the container as unhealthy when the loop hangs.
* **Other applications can use Morse**, or one of their own, by mounting a
  notifications volume.

Both containers run on the same Linux kernel, and a named volume is an ordinary directory on the
host's file system: the situation covered by the check on sharing a file below, not a network share.

### To be checked on the server

* **File ownership.** The application's container writes the notifications file as its own user;
  Morse's container must be able to read it. Running both images with the same UID is the
  simplest way; otherwise the writer has to create the file with group read permission.
* **Time zone.** Containers run on UTC unless told otherwise, which suits the proposal to use UTC for
  `created` and the period boundaries. Both containers must agree, or a record written just after
  midnight lands in a different period file from the one Morse expects.

## Misc

### Flood control

A recurring crash produces a stream of near-identical records. Therefore, throttling them is essential but left to the application.

### Time zone

`created` and of the period boundaries are in UTC to avoid the daylight-saving switch.

### Configuration format

Morse's configuration is a JSON file."


## Tatin as the first user

Tatin's three notifications move from `Server.Emails` to the writer:

* `SendCrashMail`, called by `HandleError`, writes a `crash` record. It can name this crash's own HTML
  report.
* `NotifyGatekeeper` and `DeletePackages` write `published` and `deleted` records. Neither needs a
  thread any more.
* The SMTP settings and the password leave the `[EMAIL]` section of Tatin's INI file.

