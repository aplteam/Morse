# Morse

Morse decouples an application from the way its notifications reach people. The application appends a record to a file and carries on. Morse, a program of its own, reads the file and delivers each record by calling a delivery function: one that sends an email, an SMS or anything else.

Morse comes with a How-to document, `HowTo.html` in the ZIP file of every version. It describes how to set up, run, watch and update Morse, directly or in a Docker container.

The application writes the records with [MorseWriter](https://github.com/aplteam/MorseWriter), a Tatin package. Its README describes the file format.

Why Morse works the way it does is in [docs/Design.md](docs/Design.md).
