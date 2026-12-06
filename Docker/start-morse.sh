#!/bin/bash
# Runs the "morse" container so that it restarts after a crash, and is started automatically after a reboot
docker start morse
docker update --restart always morse
