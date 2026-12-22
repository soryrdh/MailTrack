import Foundation
import UserNotifications
import BackgroundTasks
import UniformTypeIdentifiers

final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let refreshTaskID = "com.iadvocacy.mailtrack.refresh"

    @Published var account: Account?
    @Published var inbox: [MailSummary] = []
    @Published var tracked: [TrackedMail] = []
    @Published var loadingInbox = false
    @Published var loadingTracked = false
    @Published var inboxLoaded = false
    @Published var sent: [MailSummary] = []
    @Published var loadingSent = false
    @Published var sentLoaded = false
    @Published var sentMailbox = "Sent"
    /// Addresses the user has sent to before, newest first. Used for the To suggestions.
    @Published var recipients: [String] = []
    @Published var errorMessage: String?
    @Published var signInLog: [SignInEntry] = []
    @Published var pushTopic: String = ""

    private let defaults = UserDefaults.standard
    private var inboxFetchedAt = Date.distantPast
    private var sentFetchedAt = Date.distantPast
    private var baselineDone = false
    private var pendingTrack: [PendingTrack] = []

    private init() {
        if let data = defaults.data(forKey: "MailTrack.account"),
           var acc = try? JSONDecoder().decode(Account.self, from: data) {
            // Move accounts saved with the old workers.dev tracker to the new address.
            if acc.trackerURL.isEmpty || acc.trackerURL.contains("workers.dev") {
                acc.trackerURL = TrackerClient.defaultBase
                if let saved = try? JSONEncoder().encode(acc) {
                    defaults.set(saved, forKey: "MailTrack.account")
                }
            }
            account = acc
        }
        pushTopic = defaults.string(forKey: "MailTrack.pushTopic") ?? ""
        baselineDone = defaults.bool(forKey: "MailTrack.baselineDone")
        if let data = defaults.data(forKey: "MailTrack.pendingTrack"),
           let list = try? JSONDecoder().decode([PendingTrack].self, from: data) {
            pendingTrack = list
        }
        recipients = defaults.stringArray(forKey: "MailTrack.recipients") ?? []
        tracked = loadLocalSent().sorted { $0.sentAt > $1.sentAt }
        signInLog = SignInLog.load()
    }

    var password: String? { Keychain.load(key: "password") }

    func signIn(account acc: Account, password pw: String) async throws {
        SignInLog.clear()
        signInLog = []
        func note(_ entry: SignInEntry) {
            SignInLog.append(entry)
            Task { @MainActor in self.signInLog = SignInLog.load() }
        }
        let imapHost = acc.imapHost.trimmingCharacters(in: .whitespaces)
        let smtpHost = acc.smtpHost.trimmingCharacters(in: .whitespaces)
        guard !imapHost.isEmpty && !smtpHost.isEmpty else {
            throw MailError.auth("Fill in the IMAP host and the SMTP host first.")
        }
        let entered = ServerCandidate(
            imapHost: imapHost, imapPort: acc.imapPort,
            smtpHost: smtpHost, smtpPort: acc.smtpPort,
            smtpStartTLS: acc.smtpStartTLS
        )
        note(SignInEntry(time: Date(), stage: "Sign-in", server: acc.email, ok: true, message: "Using only the servers you typed. Incoming \(entered.imapHost):\(entered.imapPort), outgoing \(entered.smtpHost):\(entered.smtpPort)\(entered.smtpStartTLS ? " STARTTLS" : "")"))
        let chosen = try await ServerFinder.signIn(preferred: acc, entered: entered, password: pw, onAttempt: note)
        Keychain.save(pw, key: "password")
        if let data = try? JSONEncoder().encode(chosen) {
            defaults.set(data, forKey: "MailTrack.account")
        }
        account = chosen
        if !pushTopic.isEmpty {
            try? await TrackerClient.registerPush(base: chosen.trackerURL, topic: pushTopic)
        }
        inbox = []
        inboxLoaded = false
        inboxFetchedAt = .distantPast
        sent = []
        sentLoaded = false
        sentFetchedAt = .distantPast
        await requestNotifications()
        await loadInbox(force: true)
        await refreshTracker()
    }

    func testSignIn(account acc: Account, password pw: String, smtp: Bool) async throws {
        try await Task.detached(priority: .userInitiated) {
            if smtp {
                try SMTP.test(account: acc, password: pw)
            } else {
                _ = try MailService.testInbox(acc, password: pw)
            }
        }.value
    }

    func clearSignInLog() {
        SignInLog.clear()
        signInLog = []
    }

    func signOut() {
        Keychain.delete(key: "password")
        defaults.removeObject(forKey: "MailTrack.account")
        account = nil
        inbox = []
        inboxLoaded = false
        sent = []
        sentLoaded = false
        errorMessage = nil
    }

    func updateTrackerURL(_ url: String) {
        guard var acc = account else { return }
        acc.trackerURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        account = acc
        if let data = try? JSONEncoder().encode(acc) {
            defaults.set(data, forKey: "MailTrack.account")
        }
        if !pushTopic.isEmpty {
            Task { try? await TrackerClient.registerPush(base: acc.trackerURL, topic: pushTopic) }
        }
    }

    /// Saves the ntfy topic and sends it to the worker. Returns nil on success, or the error text.
    func updatePushTopic(_ raw: String) async -> String? {
        let topic = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !topic.isEmpty {
            let ok = topic.range(of: "^[A-Za-z0-9_-]{4,64}$", options: .regularExpression) != nil
            if !ok { return "Use 4 to 64 letters, numbers, - or _." }
        }
        defaults.set(topic, forKey: "MailTrack.pushTopic")
        pushTopic = topic
        guard let acc = account else { return nil }
        do {
            try await TrackerClient.registerPush(base: acc.trackerURL, topic: topic)
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    func requestNotifications() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    func onForeground() async {
        guard account != nil else { return }
        await requestNotifications()
        await refreshTracker()
        if Date().timeIntervalSince(inboxFetchedAt) > 60 {
            await loadInbox(force: true)
        }
        if sentLoaded && Date().timeIntervalSince(sentFetchedAt) > 60 {
            await loadSent(force: true)
        }
    }

    func loadInbox(force: Bool) async {
        guard let acc = account, let pw = password, !loadingInbox else { return }
        if !force && Date().timeIntervalSince(inboxFetchedAt) < 30 { return }
        loadingInbox = true
        errorMessage = nil
        do {
            let list = try await Task.detached(priority: .userInitiated) {
                try MailService.fetchInbox(acc, password: pw)
            }.value
            inbox = list
            inboxFetchedAt = Date()
            inboxLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
        loadingInbox = false
    }

    func message(uid: Int, mailbox: String = "INBOX") async throws -> MailBody {
        guard let acc = account, let pw = password else {
            throw MailError.auth("Sign in first.")
        }
        let body = try await Task.detached(priority: .userInitiated) {
            try MailService.fetchMessage(acc, password: pw, uid: uid, mailbox: mailbox)
        }.value
        if mailbox == "INBOX" {
            if let i = inbox.firstIndex(where: { $0.uid == uid }) {
                let s = inbox[i]
                inbox[i] = MailSummary(uid: s.uid, from: s.from, to: s.to, subject: s.subject, date: s.date, seen: true, messageID: s.messageID)
            }
        } else if let i = sent.firstIndex(where: { $0.uid == uid }) {
            let s = sent[i]
            sent[i] = MailSummary(uid: s.uid, from: s.from, to: s.to, subject: s.subject, date: s.date, seen: true, messageID: s.messageID)
        }
        return body
    }

    func loadSent(force: Bool) async {
        guard let acc = account, let pw = password, !loadingSent else { return }
        if !force && Date().timeIntervalSince(sentFetchedAt) < 30 { return }
        loadingSent = true
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try MailService.fetchSent(acc, password: pw)
            }.value
            sentMailbox = result.mailbox
            sent = result.mails
            sentFetchedAt = Date()
            sentLoaded = true
            // Remember every address in the Sent folder, so the To suggestions
            // also know mails sent before this record existed.
            recordRecipients(result.mails.reversed().flatMap { AppModel.emailAddresses($0.to) })
        } catch {
            errorMessage = error.localizedDescription
        }
        loadingSent = false
    }

    /// Deletes one message on the server. Returns nil on success, or the error text.
    func deleteMessage(uid: Int, mailbox: String) async -> String? {
        guard let acc = account, let pw = password else { return "Sign in first." }
        do {
            try await Task.detached(priority: .userInitiated) {
                try MailService.deleteMessage(acc, password: pw, uid: uid, mailbox: mailbox)
            }.value
        } catch {
            return error.localizedDescription
        }
        if mailbox == "INBOX" {
            inbox.removeAll { $0.uid == uid }
        } else {
            sent.removeAll { $0.uid == uid }
        }
        return nil
    }

    /// Sends one tracked email. Returns nil on success, or the error text.
    func send(to rawTo: String, subject: String, body: String, bodyHTML: String? = nil, attachments: [MailAttachment] = []) async -> String? {
        guard let acc = account, let pw = password else { return "Sign in first." }
        // "Name <addr>@x.com" gives the plain address; "a@x.com, b@y.com" gives both.
        let recipients = AppModel.emailAddresses(rawTo)
        guard !recipients.isEmpty else { return "Add at least one recipient." }
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = AppModel.randomID()
        let sent: SentMessage
        do {
            sent = try await Task.detached(priority: .userInitiated) { () -> SentMessage in
                try SMTP.send(account: acc, password: pw, to: recipients, subject: cleanSubject, body: body, bodyHTML: bodyHTML, trackingID: id, attachments: attachments)
            }.value
        } catch {
            return error.localizedDescription
        }
        // Keep a copy of the raw mail on the phone. Tapping the mail in Opens
        // can then show it even when the Sent folder copy is missing or late.
        if let data = sent.text.data(using: .utf8) {
            try? data.write(to: AppModel.sentFileURL(id), options: .atomic)
        }
        AppModel.saveSentAttachments(id: id, attachments: attachments)
        let mail = TrackedMail(
            id: id,
            to: recipients.joined(separator: ", "),
            subject: cleanSubject.isEmpty ? "(no subject)" : cleanSubject,
            sentAt: Date().timeIntervalSince1970 * 1000,
            opens: [],
            messageID: sent.messageID
        )
        addLocalSent(mail)
        recordRecipients(recipients)
        // Wait for the tracker to answer before the send finishes. If it still
        // does not answer, the mail is queued and tried again in the background.
        _ = await registerTrack(mail, attempts: 2)
        // The Sent folder sync runs in the background.
        Task { await self.finishSent(acc: acc, password: pw, sent: sent) }
        return nil
    }

    // MARK: Tracker registration (with retries)

    private func savePending() {
        if let data = try? JSONEncoder().encode(pendingTrack) {
            defaults.set(data, forKey: "MailTrack.pendingTrack")
        }
    }

    /// Sends the sent-mail record to the tracker. On failure it stays queued
    /// and is tried again later, until the tracker answers.
    @discardableResult
    private func registerTrack(_ m: TrackedMail, attempts: Int = 1) async -> Bool {
        guard let acc = account else { return false }
        for attempt in 1...max(1, attempts) {
            do {
                try await TrackerClient.registerSent(base: acc.trackerURL, id: m.id, to: m.to, subject: m.subject, sentAt: m.sentAt)
                pendingTrack.removeAll { $0.id == m.id }
                savePending()
                return true
            } catch {
                if attempt < attempts {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
        if !pendingTrack.contains(where: { $0.id == m.id }) {
            pendingTrack.append(PendingTrack(id: m.id, to: m.to, subject: m.subject, sentAt: m.sentAt))
            savePending()
        }
        return false
    }

    /// Tries the queued records once each. Stops at the first failure so a
    /// dead network does not hold up the opens list.
    private func flushPendingTrack() async {
        guard let acc = account, !pendingTrack.isEmpty else { return }
        for p in pendingTrack {
            do {
                try await TrackerClient.registerSent(base: acc.trackerURL, id: p.id, to: p.to, subject: p.subject, sentAt: p.sentAt)
                pendingTrack.removeAll { $0.id == p.id }
                savePending()
            } catch {
                return
            }
        }
    }

    /// Saves a copy of the sent mail in the Sent folder when the server has none.
    private func finishSent(acc: Account, password pw: String, sent: SentMessage) async {
        // Show the new mail in Sent at once. Some servers save the copy a moment later.
        await loadSent(force: true)
        // Look for this exact mail by its Message-ID. Subject and recipient are not
        // enough: a reply ("Re: ...") can match an older mail in the same thread, and
        // then the new reply would never be saved in Sent.
        if !sentHas(messageID: sent.messageID) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await loadSent(force: true)
        }
        // If the server did not save a copy, the app saves it in the Sent folder itself.
        if !sentHas(messageID: sent.messageID) {
            do {
                try await Task.detached(priority: .userInitiated) {
                    _ = try MailService.appendSent(acc, password: pw, message: sent.text)
                }.value
                await loadSent(force: true)
            } catch {
                errorMessage = "Sent, but the copy could not be saved in the Sent folder: \(error.localizedDescription)"
            }
        }
    }

    /// True when the Sent folder holds a mail with this Message-ID.
    private func sentHas(messageID: String) -> Bool {
        let want = AppModel.normMessageID(messageID)
        guard !want.isEmpty else { return false }
        return sent.contains { AppModel.normMessageID($0.messageID ?? "") == want }
    }

    private static func normMessageID(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            .lowercased()
    }

    /// Finds the sent copy of a tracked mail in the Sent folder, so a tap in Opens can open it.
    func findSentMessage(for m: TrackedMail) async -> MailTarget? {
        guard account != nil else { return nil }
        if !sentLoaded || Date().timeIntervalSince(sentFetchedAt) > 15 {
            await loadSent(force: true)
        }
        if let hit = sentMatchID(m) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        if let hit = sentMatch(subject: m.subject, to: m.to, near: m.date) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await loadSent(force: true)
        if let hit = sentMatchID(m) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        if let hit = sentMatch(subject: m.subject, to: m.to, near: m.date) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        return nil
    }

    /// The Sent message with the same Message-ID header (exact match).
    private func sentMatchID(_ m: TrackedMail) -> MailSummary? {
        guard let mid = m.messageID else { return nil }
        let want = AppModel.normMessageID(mid)
        guard !want.isEmpty else { return nil }
        return sent.first { AppModel.normMessageID($0.messageID ?? "") == want }
    }

    /// Attachments of a Sent mail. When the copy on the server has no files or
    /// empty files, use the copy saved on this phone at send time, so the file
    /// can still be viewed and saved. This does not depend on the server copy
    /// keeping the same Message-ID.
    func fixedAttachments(for body: MailBody) -> [MailAttachment] {
        let broken = body.attachments.isEmpty || body.attachments.contains { $0.data.isEmpty }
        guard broken else { return body.attachments }
        guard let local = localSentMatch(for: body) else { return body.attachments }
        // The files saved at send time need no parsing: use them first.
        let files = AppModel.savedSentAttachments(id: local.id)
        if !files.isEmpty { return files }
        // Else read the raw mail saved on the phone and parse its attachments.
        guard let raw = localSentCopy(for: local) else { return body.attachments }
        let saved = MIME.parse(Data(raw.utf8)).attachments
        if saved.isEmpty || saved.allSatisfy({ $0.data.isEmpty }) { return body.attachments }
        return saved
    }

    /// Finds the local sent record of a Sent mail: the exact Message-ID first,
    /// then the same subject, a recipient and a close date. The second way works
    /// when the server saved a copy with a different or missing Message-ID.
    private func localSentMatch(for body: MailBody) -> TrackedMail? {
        let locals = loadLocalSent()
        if let mid = body.messageID, !mid.isEmpty {
            let want = AppModel.normMessageID(mid)
            if let hit = locals.first(where: { AppModel.normMessageID($0.messageID ?? "") == want }) {
                return hit
            }
        }
        let wantSubject = AppModel.normSubject(body.subject)
        let rcpts = AppModel.emailAddresses(body.to)
        let close = locals.filter { item in
            guard AppModel.normSubject(item.subject) == wantSubject else { return false }
            guard abs(item.date.timeIntervalSince(body.date)) <= 24 * 60 * 60 else { return false }
            if rcpts.isEmpty { return true }
            let have = Set(AppModel.emailAddresses(item.to))
            return rcpts.contains { have.contains($0) }
        }
        return close.min { abs($0.date.timeIntervalSince(body.date)) < abs($1.date.timeIntervalSince(body.date)) }
    }

    /// The raw message this phone saved when the mail was sent. Used when the
    /// Sent folder copy cannot be found, so a tap in Opens always opens the mail.
    func localSentCopy(for m: TrackedMail) -> String? {
        let url = AppModel.sentFileURL(m.id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func sentFileURL(_ id: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("MailTrack/sent", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(id).eml")
    }

    /// Saves every attachment of a sent mail in the app's own folder, so it can
    /// be viewed or saved from the Sent folder and the Opens list even when the
    /// server copy is late or has no files.
    static func saveSentAttachments(id: String, attachments: [MailAttachment]) {
        guard !attachments.isEmpty else { return }
        let dir = sentAttachmentsDir(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, a) in attachments.enumerated() {
            let name = safeFileName(a.name, fallback: "attachment-\(i + 1)")
            try? a.data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
    }

    static func sentAttachmentsDir(_ id: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MailTrack/attachments", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    /// The attachment files saved at send time for one sent mail.
    static func savedSentAttachments(id: String) -> [MailAttachment] {
        let dir = sentAttachmentsDir(id)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path), !names.isEmpty else { return [] }
        var out: [MailAttachment] = []
        for name in names.sorted() {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), !data.isEmpty else { continue }
            let ext = (name as NSString).pathExtension
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
            out.append(MailAttachment(name: name, mimeType: mime, data: data))
        }
        return out
    }

    /// A file name that is safe on disk: no slashes or colons, never empty.
    static func safeFileName(_ raw: String, fallback: String) -> String {
        let clean = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? fallback : clean
    }

    /// Picks the Sent message with the same subject and recipient, sent near the given date.
    private func sentMatch(subject: String, to: String, near date: Date) -> MailSummary? {
        let want = AppModel.normSubject(subject)
        let rcpts = AppModel.emailAddresses(to)
        let close = sent.filter { item in
            guard AppModel.normSubject(item.subject) == want else { return false }
            guard abs(item.date.timeIntervalSince(date)) <= 2 * 60 * 60 else { return false }
            if rcpts.isEmpty { return true }
            let have = Set(AppModel.emailAddresses(item.to))
            return rcpts.contains { have.contains($0) }
        }
        return close.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    static func normSubject(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    static func emailAddresses(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.split(whereSeparator: { ",;".contains($0) }) {
            let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
            var addr = p
            if let l = p.firstIndex(of: "<"), let r = p.firstIndex(of: ">"), l < r {
                addr = String(p[p.index(after: l)..<r])
            }
            addr = addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if addr.contains("@") { out.append(addr) }
        }
        return out
    }

    func refreshTracker() async {
        guard let acc = account, !loadingTracked else { return }
        loadingTracked = true
        do {
            await flushPendingTrack()
            let ids = loadLocalSent().map { $0.id }
            let resp = try await TrackerClient.fetchOpens(base: acc.trackerURL, ids: ids)
            merge(resp.mails, orphans: resp.orphans ?? [:])
            if !baselineDone {
                baselineDone = true
                defaults.set(true, forKey: "MailTrack.baselineDone")
                for m in tracked {
                    defaults.set(m.opens.count, forKey: "MailTrack.seen.\(m.id)")
                }
            } else {
                await notifyNewOpens()
            }
        } catch {
            if tracked.isEmpty { errorMessage = error.localizedDescription }
        }
        loadingTracked = false
    }

    private func merge(_ remote: [TrackedMail], orphans: [String: [TrackedOpen]] = [:]) {
        var byId: [String: TrackedMail] = [:]
        for m in remote where !m.id.isEmpty { byId[m.id] = m }
        for local in loadLocalSent() {
            if let r = byId[local.id] {
                byId[local.id] = TrackedMail(
                    id: local.id,
                    to: r.to.isEmpty ? local.to : r.to,
                    subject: r.subject.isEmpty ? local.subject : r.subject,
                    sentAt: r.sentAt > 0 ? r.sentAt : local.sentAt,
                    opens: AppModel.mergeOpens(local.opens, r.opens),
                    messageID: local.messageID
                )
            } else if let o = orphans[local.id], !o.isEmpty {
                byId[local.id] = TrackedMail(
                    id: local.id, to: local.to, subject: local.subject, sentAt: local.sentAt,
                    opens: AppModel.mergeOpens(local.opens, o), messageID: local.messageID
                )
            } else {
                byId[local.id] = local
            }
        }
        for (id, opens) in orphans where byId[id] == nil {
            // Opens for a mail this phone does not know: keep them so they show.
            let sorted = AppModel.mergeOpens([], opens)
            if !sorted.isEmpty {
                byId[id] = TrackedMail(id: id, to: "", subject: "(sent mail)", sentAt: (sorted.first?.at ?? 0), opens: sorted)
            }
        }
        tracked = byId.values.sorted { $0.sentAt > $1.sentAt }
    }

    /// The opens from both lists, in time order, without duplicates.
    private static func mergeOpens(_ a: [TrackedOpen], _ b: [TrackedOpen]) -> [TrackedOpen] {
        var seen = Set<Double>()
        var out: [TrackedOpen] = []
        for o in (a + b).sorted(by: { $0.at < $1.at }) where seen.insert(o.at).inserted {
            out.append(o)
        }
        return out
    }

    private func notifyNewOpens() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        // If notifications are not allowed, keep the opens unseen so they can
        // still be announced after the user turns notifications on.
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for m in tracked {
            let key = "MailTrack.seen.\(m.id)"
            let seen = defaults.integer(forKey: key)
            if m.opens.count > seen, let last = m.opens.last?.date {
                let content = UNMutableNotificationContent()
                content.title = "Email opened"
                content.body = "\"\(m.subject)\" to \(m.to) was opened at \(AppModel.timeString(last))."
                content.sound = .default
                let request = UNNotificationRequest(
                    identifier: "open-\(m.id)-\(Int(last.timeIntervalSince1970))",
                    content: content,
                    trigger: nil
                )
                try? await center.add(request)
                defaults.set(m.opens.count, forKey: key)
            }
        }
    }

    /// Adds addresses to the sent-to record (newest first, no duplicates, at most 300).
    func recordRecipients(_ addresses: [String]) {
        var list = recipients
        for raw in addresses {
            let addr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if addr.isEmpty || !addr.contains("@") { continue }
            list.removeAll { $0.lowercased() == addr.lowercased() }
            list.insert(addr, at: 0)
        }
        if list.count > 300 { list = Array(list.prefix(300)) }
        if list != recipients {
            recipients = list
            defaults.set(list, forKey: "MailTrack.recipients")
        }
    }

    private func loadLocalSent() -> [TrackedMail] {
        guard let data = defaults.data(forKey: "MailTrack.localSent"),
              let list = try? JSONDecoder().decode([TrackedMail].self, from: data) else { return [] }
        return list
    }

    private func addLocalSent(_ mail: TrackedMail) {
        var list = loadLocalSent()
        list.removeAll { $0.id == mail.id }
        list.insert(mail, at: 0)
        if list.count > 200 { list = Array(list.prefix(200)) }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: "MailTrack.localSent")
        }
        tracked.removeAll { $0.id == mail.id }
        tracked.insert(mail, at: 0)
        tracked.sort { $0.sentAt > $1.sentAt }
    }

    static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    static func randomID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func timeString(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
