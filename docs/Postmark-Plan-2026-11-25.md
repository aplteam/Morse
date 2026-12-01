[parm]:title = 'Postmark: plan 2026-11-25'
[parm]:toc = 2 3


# Postmark: plan, 2026-11-25

Decisions made on 2026-11-25:

* Postmark is used over its HTTP API only, starting with Morse.

## Postmark over HTTP, for Morse

### Where things stand

From the notes of 2026-11-22 and 2026-11-23:

* A Postmark account exists, and a test email from and to Kai's own address went through.
* The domain `tatin.dev` is verified: DKIM TXT record and Return-Path CNAME `pm-bounces` → `pm.mtasv.net`, both at Porkbun.
* Approval of the account by Postmark was requested and was still pending.

As of 2026-11-25 the account can send to any address. The restriction is on the sender: `From` must be an address at `aplteam.com` (the account owner's domain) or at `tatin.dev`. Morse sends from `tatin.dev`, so it is not affected.

### What Morse needs

Morse's `Notifier.apln` sends one notification per call. With Postmark that is one HTTP request:

```
POST https://api.postmarkapp.com/email
Accept: application/json
Content-Type: application/json
X-Postmark-Server-Token: <server token>

{"From": "notifications@tatin.dev", "To": "…", "Subject": "…", "TextBody": "…", "MessageStream": "outbound"}
```

Optional fields that are likely to matter: `HtmlBody`, `Cc`, `Bcc`, `ReplyTo`, and `Attachments` as a list of `{"Name", "Content" (base64), "ContentType"}`. Postmark answers with JSON carrying `ErrorCode` (0 means accepted) and `Message`; a non-zero `ErrorCode` comes with an HTTP 422. That maps directly onto Morse's `(success msg)` result.

With HttpCommand the whole delivery function is in the order of 20 lines: build a namespace, `⎕JSON` it, `HttpCommand.Do 'POST' url payload headers`, look at `HttpStatus` and `ErrorCode`. `HttpCommand` is loaded by Morse's optional `Init` function, as the Morse design already foresees.

The server token is a Docker secret of the Morse container only, as in the Morse design. The application container never sees it.

For tests of `Notifier.apln` without sending anything, Postmark's documentation shows the token value `POSTMARK_API_TEST`; confirm against the current documentation how far it goes before relying on it.

Payload size is limited (10 MB including attachments, according to a third-party summary; confirm with Postmark). Crash reports with large attachments need to stay below that or link to the data instead.

### What is not part of this plan

Morse itself (writer, dispatcher loop, Docker set-up) is its own project with its own design document. This section only fixes the interface to Postmark.
