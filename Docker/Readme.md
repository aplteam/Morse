This folder holds what is needed to run Morse in a Docker container of its own, next to the Tatin server:

* `Dockerfile` and `entrypoint`: the image, a copy of Tatin's with Dyalog 18.2 that starts `/morse/Morse.dws`
* `BuildImage.sh`: builds the image `morse/v1`; the Dyalog `.deb` file must be in the current folder
* `CreateMorseDockerContainer.sh`: creates the container `morse` with its bind mounts and a healthcheck
* `start-morse.sh`: starts the container and makes sure it is restarted after a crash or a reboot
* `morse.json5`: Morse's configuration for the Tatin server, with the addresses still to be filled in

The steps:

1. Create `/var/morse/morse` and `/var/morse/state`, owned by user 1001.
2. Copy `Morse.dws` and `Notifier.apln` from `Dist/Morse/`, and `morse.json5`, into `/var/morse/morse`; fill in the addresses.
3. Put the Postmark server token into `/var/morse/state/postmark-token`, mode 600.
4. Call `./BuildImage.sh`, then `./CreateMorseDockerContainer.sh`, then `./start-morse.sh`.

`docker inspect --format '{{.State.Health.Status}}' morse` says whether Morse is still making passes.

When the container keeps restarting, Morse cannot start: `docker logs morse` and `/var/morse/morse/startup-error.txt` say why.
