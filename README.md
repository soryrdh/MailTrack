# MailTrack

An iPhone app for a company domain mailbox. Sign in with IMAP/SMTP, read the
inbox, send email, and get a notification when the receiver opens a sent email.

- `MailTrack/` — the iOS app (SwiftUI, no third-party packages).
  - `IMAPClient.swift` — reads the inbox and a message over IMAP (TLS 993).
  - `SMTPClient.swift` — sends over SMTP (TLS 465 or STARTTLS 587).
  - `MIME.swift` — builds the email with the tracking pixel; parses incoming mail.
  - `Tracker.swift` — talks to the tracker Worker.
  - `AppModel.swift` — state, polling, local notifications, background refresh.
- `worker/` — Cloudflare Worker `mailtrack-tracker` with a D1 database
  `mailtrack`. Deployed at https://mailtrack-tracker.iadvocay.workers.dev
  - `POST /api/sent` `{id, device, to, subject}` records a sent tracked mail.
  - `GET /open/<id>.gif` records an open and returns a 1x1 GIF.
  - `GET /api/opens?device=<device>` lists sent mails with their opens.
- `.github/workflows/ios.yml` — builds the unsigned IPA and publishes it as a
  release `build-<n>`.

## How "opened" works

Each sent email has a hidden 1x1 image. When the receiver's mail app loads it,
the Worker records the open. The app shows it in the Opens tab and posts a local
notification. If the receiver's app blocks images, no open is seen. Apple Mail
preloads images, so its "open" may be automatic.

## Version

5.5 (build 11). Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
`project.yml` for each shipped build.
