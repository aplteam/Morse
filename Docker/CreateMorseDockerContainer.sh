#!/bin/bash

# Creates the container "morse", which delivers the notifications of the Tatin production server.
# * /var/morse/morse holds Morse.dws, morse.cfg and the folder Notifiers, with the Postmark Notifier in Notifiers/Postmark
# * /var/morse/state holds the cursor, the heartbeat, the log, failed.txt and postmark-token (mode 600)
# * Tatin's notifications folder is mounted read-only at the path it has in Tatin's container. Its sub-folder
#   "reports" holds the crash reports, so the paths in a crash record's "attachments" work unchanged.
# The healthcheck fails when Morse has not finished a pass for 5 minutes.
# Note that this does NOT start the container.

docker create --name morse --user 1001 \
  --mount type=bind,source=/var/morse/morse,target=/morse \
  --mount type=bind,source=/var/morse/state,target=/state \
  --mount type=bind,source=/var/tatin/prod/ServerData/Notifications,target=/app/ServerData/Notifications,readonly \
  --health-cmd 'test -n "$(find /state/heartbeat -mmin -5)"' \
  --log-driver local morse/v1
