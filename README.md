# Morse

Morse decouples an application from the way its notifications reach people. The application appends a record to a file and carries on. Morse, a program of its own, reads the file and delivers each record by calling a delivery function: one that sends an email, an SMS or anything else.

The application writes the records with [MorseWriter](https://github.com/aplteam/MorseWriter), a Tatin package. Its README describes the file format.

See [docs/HowTo.md](docs/HowTo.md) for how to set up and run Morse, and [docs/design.md](docs/design.md) for the design.
