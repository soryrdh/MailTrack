# MailTrack — repo handoff

Last updated: 2026-12-21

## Shipped build

- **Shipped build: 4.0 (build 8)**, commit `dba6036`, run `50761299564` (run #8) on `soryrdh/MailTrack` (macos-15-intel leg succeeded; macos-26 leg cancelled by GitHub, as on builds 4, 6 and 7), artifact `17421205861` (`MailTrack-unsigned-ipa-macos-15-intel`), IPA **1,676,786 bytes**, md5 `d934e7164f6eb5e622c6c737484ca071`, arm64, bundle `org.iadvocacy.mailtrack`, version 4.0 (7) with the app icon, at `mailtrack/artifacts/MailTrack-unsigned.ipa`, `mailtrack/artifacts/build-8/MailTrack-unsigned.ipa` and `G:\\My Drive\\MailTrack.ipa` (md5 identical). Release `build-8` "MailTrack 4.0 (build 8)" on `soryrdh` (id `490912262`, asset `914849596` by CI), `aloayeigueh-stack` (id `490924085`, asset `914890178`) and `n2dckjj6nn-arch` (id `490924375`, asset `914891018`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** Owner asked for four things: (1) a **Sent** tab lists all sent mail from the server's Sent mailbox (the app finds its name with IMAP LIST — `Sent`, `INBOX.Sent`, `Sent Items`, `Sent Messages`, or any name containing "sent" — and loads up to 100 messages; tapping one opens it); (2) **Reply** on a received message: an arrow button in the message opens the Write screen with To = the sender address, subject "Re: ...", and the original quoted; (3) **tap a blank part of the screen** (Form/List/ScrollView) closes the keyboard, and scrolling dismisses it at once; (4) **delete**: swipe left on Inbox or Sent rows, or tap the trash button in a message (`UID STORE +FLAGS (\Deleted)` then `UID EXPUNGE`, falling back to `EXPUNGE`).
- **Previous shipped build: 3.5 (build 7)**, commit `c4766a3`, run `50757288811` (run #7) on `soryrdh/MailTrack` (macos-15-intel leg succeeded; macos-26 leg cancelled by GitHub, as on builds 4 and 6), artifact `17419875171` (`MailTrack-unsigned-ipa-macos-15-intel`), IPA **1,644,600 bytes**, md5 `a7abaf25050befba35a0f7f8025f904b`, arm64, bundle `org.iadvocacy.mailtrack`, version 3.5 (6) with the app icon, at `mailtrack/artifacts/MailTrack-unsigned.ipa`, `mailtrack/artifacts/build-7/MailTrack-unsigned.ipa` and `G:\\My Drive\\MailTrack.ipa` (md5 identical). Release `build-7` "MailTrack 3.5 (build 7)" on `soryrdh` (id `490885062`, asset `914746991` by CI), `aloayeigueh-stack` (id `490897008`, asset `914790090`) and `n2dckjj6nn-arch` (id `490897256`, asset `914790808`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** Owner: "the emails i sent go to spam and when i opened, i did not get a notification". Sent-mail fixes: `SMTPClient.swift` now sends `EHLO` with the sender's mail domain (or the SMTP host) instead of `mailtrack.local` (a made-up `.local` name is a spam signal); `MIME.swift` adds `Reply-To: <sender>`. Notification fixes: `MailTrackApp.swift` sets a `UNUserNotificationCenterDelegate` that shows the banner and sound while the app is open (iOS hides local notifications in the foreground without it), polls the tracker every 20 s while the app is active, and `AppModel.notifyNewOpens` leaves opens unseen while notifications are denied so they are announced once allowed. The worker D1 showed the pixel works: the mails "Working" and "Work" had opens recorded. Note: SPF is set for Hostinger; DMARC is `p=none`; no DKIM TXT was found at `default` or `hostingermail` on 2026-12-21 — if mail still lands in spam, Hostinger DKIM/DMARC setup for the domain is the next thing to check.
- **Previous shipped build: 3.0 (build 6)**, commit `69dda52`, run `50751703409` (run #6) on `soryrdh/MailTrack` (macos-15-intel leg succeeded; macos-26 leg cancelled by GitHub, as on build 4), artifact `17416533237` (`MailTrack-unsigned-ipa-macos-15-intel`), IPA **1,639,318 bytes**, md5 `bcece01f90c34db4f2dbad0388ef2845`, arm64, bundle `org.iadvocacy.mailtrack`, version 3.0 (5) with the app icon, at `mailtrack/artifacts/MailTrack-unsigned.ipa`, `mailtrack/artifacts/build-6/MailTrack-unsigned.ipa` and `G:\\My Drive\\MailTrack.ipa` (md5 identical). Release `build-6` "MailTrack 3.0 (build 6)" on `soryrdh` (id `490849540`, asset `914610514` by CI), `aloayeigueh-stack` (id `490861816`, asset `914657950`) and `n2dckjj6nn-arch` (id `490861996`, asset `914658688`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** Owner sent the build 5 server log: IMAP answered `mt1 OK [CAPABILITY ...] Logged in`, but the app showed "Sign-in failed: [CAPABILITY ...] Logged in". Cause: `IMAPClient.swift` read the status with `dropFirst(tag.count + 1).prefix(3)`, which returns "OK " with a trailing space, so every OK reply failed the `status != "OK"` test — a successful login was reported as a password failure. Fixed: take the status word after the tag and space (`prefix(while: { $0 != " " })`) and the message after it. Sign-in is now accepted when the server says OK.
- **Previous shipped build: 2.5 (build 5)**, commit `fb77fe6`, run `50748052825` (run #5) on `soryrdh/MailTrack` (both legs succeeded; Drive and mirrors use the macos-26 artifact `17415451408`), IPA **1,644,944 bytes**, md5 `3f0429731bac155bf3eb11c7138a56b7`, arm64, bundle `org.iadvocacy.mailtrack`, version 2.5 (4) with the app icon, at `mailtrack/artifacts/MailTrack-unsigned.ipa`, `mailtrack/artifacts/build-5/MailTrack-unsigned.ipa` and `G:\\My Drive\\MailTrack.ipa` (md5 identical). Release `build-5` "MailTrack 2.5 (build 5)" on `soryrdh` (id `490826734`, asset `914521344` by CI, macos-15-intel leg), `aloayeigueh-stack` (id `490828290`, asset `914527260`) and `n2dckjj6nn-arch` (id `490828482`, asset `914528077`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** Sign-in now uses only the IMAP and SMTP servers typed on the Setup screen; all guessing, autoconfig, MX lookup and fallback hosts are removed. The Setup screen no longer fills servers or has the find button; Sign in needs both hosts.
- **Previous shipped build: 2.0 (build 4)** — commits `528feee` + `27f0f3c`, run `50744055937` (run #4) on `soryrdh/MailTrack` (macos-15-intel leg succeeded, macos-26 leg cancelled by GitHub), artifact `17413578374`, IPA **1,666,251 bytes**, md5 `b7aa0b2282aaeccdcfe74304d19290f5`, arm64, bundle `org.iadvocacy.mailtrack`, version 2.0 (3), with the app icon (`Assets.car`, `AppIcon60x60@2x.png`, `CFBundleIconName` in the plist). On `G:\\My Drive\\MailTrack.ipa`, `artifacts/MailTrack-unsigned.ipa` and `artifacts/build-4/MailTrack-unsigned.ipa` (md5 identical). Release `build-4` "MailTrack 2.0 (build 4)" on `soryrdh` (id `490802660`, asset `914422678`, by CI), `aloayeigueh-stack` (id `490813441`, asset `914468225`) and `n2dckjj6nn-arch` (id `490813581`, asset `914468731`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** Adds the sign-in server log and Hostinger servers.
- **Previous shipped build: 1.5 (build 2)** — commit `81d8dc4`, run `50672543840` on `soryrdh/MailTrack` (macos-15-intel leg succeeded), artifact `17385265665`, IPA **1,642,227 bytes**, md5 `4f7c3b26fd82dc88e8db80d994bc3a7a`, arm64, bundle `org.iadvocacy.mailtrack`, version 1.5 (2), with the app icon (`Assets.car`, `AppIcon60x60@2x.png`, `CFBundleIconName` in the plist). On `G:\\My Drive\\MailTrack.ipa`, `artifacts/MailTrack-unsigned.ipa` and `artifacts/build-2/MailTrack-unsigned.ipa` (md5 identical). Release `build-2` "MailTrack 1.5 (build 2)" on `soryrdh` (id `490359900`, asset `912335043`), `aloayeigueh-stack` (id `490361808`, asset `912344929`) and `n2dckjj6nn-arch` (id `490361978`, asset `912345846`), asset `MailTrack-unsigned.ipa`; both mirror assets downloaded back with the same md5. **Compile and md5 only: no phone has run it.** The owner tried 1.0 and said: "i input the correct details, it wont login" and asked "add an app icon". This build answers both, not yet tried on a real server or phone.
- **Previous shipped build: 1.0 (build 1)** — commit `87d0790`, run `50667781067`, artifact `17382771633`, IPA **215,347 bytes**, md5 `59f1db25c6716064b647b1a93671f7f0`, release `build-1` (mirror ids `490325511` / `490325637`).
- **Next step:** install `G:\\My Drive\\MailTrack.ipa` (4.0, build 8) over the old app. Check: the Sent tab lists sent mail, Reply opens Write with the sender filled in, swipe or the trash button deletes a mail, and a tap on a blank part closes the keyboard. Next version 4.5.

## What it is

An iPhone app (SwiftUI, iOS 17, no third-party packages) to sign in to a company
domain mailbox over IMAP/SMTP, read the inbox, send email, and get a local
notification when a sent email is opened. Bundle id `org.iadvocacy.mailtrack`,
display name MailTrack.

## Tracker Worker

- Cloudflare Worker `mailtrack-tracker`, deployed at
  `https://mailtrack-tracker.iadvocay.workers.dev`, binding `DB` → D1
  `mailtrack` (id `8736fc58-4464-4eaa-ae76-df45eec0c9ac`, account
  `9568e14859981d3691b01ca9bf197609`). Source: `worker/worker.js`,
  `worker/wrangler.jsonc`. Deploy from `worker/` with
  `wrangler deploy --outdir "$TEMP/mt-wr"` (the in-project `.wrangler/tmp`
  gave "Access is denied" on this PC; `no_bundle: true` is set).
- Tables are created on first request: `mails(id, device, to_addr, subject,
  sent_at)` and `opens(id, mail_id, at, ua)`.
- Routes: `POST /api/sent`, `GET /open/<id>.gif`, `GET /api/opens?device=`,
  `GET /api/health`. Checked live with curl on 2026-12-20.

## App

- `MailTrack/NetStream.swift` — CFStream socket with line/exact reads and TLS.
- `MailTrack/IMAPClient.swift` — IMAP over TLS 993 (STARTTLS on 143): login (tagged OK/NO/BAD status parsed as a word),
  SELECT INBOX, UID FETCH headers of the last 50, UID FETCH one message, mark seen.
- `MailTrack/SMTPClient.swift` — SMTP: implicit TLS (465) or STARTTLS (587), EHLO with the sender's domain,
  AUTH PLAIN/LOGIN, dot-stuffed DATA.
- `MailTrack/ServerFinder.swift` — `ServerCandidate` and `signIn`: uses only the IMAP and SMTP servers typed on the Setup screen (no guessing, autoconfig, MX lookup or fallback hosts); IMAP sign-in then SMTP sign-in once, 15 s timeout; each try is reported through `onAttempt`.
- `MailTrack/SignInLog.swift` — sign-in log entries (time, stage, server,
  OK/failed, full error text) kept in UserDefaults (up to 400).
- `MailTrack/MIME.swift` — builds multipart/alternative text + HTML with the
  pixel `<tracker>/open/<id>.gif`; parses incoming headers, encoded words,
  quoted-printable/base64 parts, HTML-only bodies (tags stripped).
- `MailTrack/Tracker.swift` — registers sent mails, polls opens.
- `MailTrack/AppModel.swift` — state, Keychain password, local sent log,
  local notifications for new opens, BGAppRefreshTask `com.iadvocacy.mailtrack.refresh`,
  `signInLog` and `clearSignInLog()`.
- `MailTrack/Views.swift` — Setup (server fields typed by hand, no auto-fill or find button; Sign in needs email, password, IMAP host and SMTP host; "Server log (sign-in details)" link and "Open server log" after a failed sign-in), `SignInLogView` (full error text, Copy, Clear), Inbox, Message, Write, Opens, Settings (server log link).
- `MailTrack/Models.swift` — Account (with server guess for common providers),
  MailSummary, MailBody, TrackedMail.
- `MailTrack/Assets.xcassets/AppIcon.appiconset/AppIcon.png` — 1024×1024 opaque
  RGB PNG: white envelope with a green check dot on a blue-to-teal background
  (made with the image generator). `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`
  and `CFBundleIconName: AppIcon` in `project.yml`.

## Build

`project.yml` (XcodeGen) → `.github/workflows/ios.yml` (macos-15-intel +
macos-26, unsigned IPA, release `build-<run>` with asset
`MailTrack-unsigned.ipa`). Repo is public on `soryrdh`, so no public window
switch is needed. `scripts/build-public.ps1` waits for the newest run and
downloads the IPA artifact into `artifacts/build-<run>/`.

## Limits not yet solved

- No push from the Worker (APNs needs a paid Apple Developer key). The app polls
  on open, on foreground, and about every 15 minutes in the background when iOS
  allows it.
- Open tracking is an image pixel: blocked images and Apple Mail preloading
  limit it.
- No forward, no attachments, no folders other than INBOX and Sent. Password is an app password
  (most providers refuse the account password for mail apps).
- Sign-in cannot be checked here: no Mac and no phone. A mailbox that needs
  OAuth (no password sign-in) will not work.
