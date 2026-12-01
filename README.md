# Morse

Morse decouples an application from the way its notifications reach people. The application appends a record to a file and carries on; Morse, a program of its own, reads the file and delivers each record by calling a delivery function: one that sends an email, an SMS or anything else. See [docs/design.md](docs/design.md).

The repository holds two parts:

* **MorseWriter**, a Tatin package an application uses to write the records. It owns the format: the file name per period, one line of JSON per record, UTF-8 and LF on every platform. Morse reads what MorseWriter writes, so both live here and change together.
* **Morse**, the program that delivers the records. It is not written yet.

## MorseWriter

```
      parms←MorseWriter.CreateParms '/path/to/notifications'
      parms.period←'month'                ⍝ 'year' (default), 'month', 'week' or 'day'
      record←⎕NS ''
      record.type←'published'
      record.subject←'Package was published: aplteam-Foo-1.2.0'
      parms MorseWriter.Write record      ⍝ returns the name of the file, shy
```

`type` is mandatory. `created` is added in UTC unless the record has one already; everything else is written as it is.
