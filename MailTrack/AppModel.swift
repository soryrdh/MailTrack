import Foundation
import UserNotifications
import BackgroundTasks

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
        let recipients = rawTo
            .split(whereSeparator: { ",;".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !recipients.isEmpty else { return "Add at least one recipient." }
        let id = AppModel.randomID()
        let sent: SentMessage
        do {
            sent = try await Task.detached(priority: .userInitiated) { () -> SentMessage in
                try SMTP.send(account: acc, password: pw, to: recipients, subject: subject, body: body, bodyHTML: bodyHTML, trackingID: id, attachments: attachments)
            }.value
        } catch {
            return error.localizedDescription
        }
        let mail = TrackedMail(
            id: id,
            to: recipients.joined(separator: ", "),
            subject: subject.isEmpty ? "(no subject)" : subject,
            sentAt: Date().timeIntervalSince1970 * 1000,
            opens: []
        )
        addLocalSent(mail)
        recordRecipients(recipients)
        // The mail is sent. The tracker call and the Sent folder sync run in the
        // background so the Write screen says Sent at once.
        Task { await self.finishSent(acc: acc, password: pw, mail: mail, sent: sent) }
        return nil
    }

    /// Records the sent mail on the tracker and makes sure a copy is in the Sent folder.
    private func finishSent(acc: Account, password pw: String, mail: TrackedMail, sent: SentMessage) async {
        do {
            try await TrackerClient.registerSent(base: acc.trackerURL, id: mail.id, to: mail.to, subject: mail.subject)
        } catch {
            errorMessage = "Sent, but the tracker did not record it: \(error.localizedDescription)"
        }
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
        if let hit = sentMatch(subject: m.subject, to: m.to, near: m.date) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await loadSent(force: true)
        if let hit = sentMatch(subject: m.subject, to: m.to, near: m.date) {
            return MailTarget(uid: hit.uid, mailbox: sentMailbox)
        }
        return nil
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
            let remote = try await TrackerClient.fetchOpens(base: acc.trackerURL)
            merge(remote)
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

    private func merge(_ remote: [TrackedMail]) {
        var byId: [String: TrackedMail] = [:]
        for m in remote { byId[m.id] = m }
        for local in loadLocalSent() {
            if let r = byId[local.id] {
                byId[local.id] = TrackedMail(id: local.id, to: r.to, subject: r.subject, sentAt: r.sentAt, opens: r.opens)
            } else {
                byId[local.id] = local
            }
        }
        tracked = byId.values.sorted { $0.sentAt > $1.sentAt }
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
