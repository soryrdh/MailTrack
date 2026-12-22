import Foundation

struct IMAPLine {
    let text: String
    let literal: Data?
}

/// A small IMAP client over implicit TLS (port 993): login, read the inbox,
/// read one message, find the Sent mailbox.
final class IMAPSession {
    private let host: String
    private let port: Int
    private let connectTimeout: TimeInterval
    private var sock: LineSocket?
    private var tagN = 0

    init(host: String, port: Int, timeout: TimeInterval = 45) {
        self.host = host
        self.port = port
        self.connectTimeout = timeout
    }

    func open() throws {
        // Port 993 is implicit TLS. Port 143 starts plain and switches with STARTTLS.
        let useStartTLS = port == 143
        let s = try LineSocket(host: host, port: port, implicitTLS: !useStartTLS, timeout: connectTimeout)
        sock = s
        let greeting = try s.readLine()
        guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
            throw MailError.protocolError("The IMAP server refused the connection: \(greeting)")
        }
        if useStartTLS {
            let tag = nextTag()
            try s.write("\(tag) STARTTLS\r\n")
            let answer = try s.readLine()
            guard answer.hasPrefix(tag + " OK") else {
                throw MailError.protocolError("The IMAP server did not accept STARTTLS: \(answer)")
            }
            s.startTLS()
        }
    }

    func close() {
        if sock != nil {
            _ = try? send("LOGOUT")
        }
        sock?.close()
        sock = nil
    }

    private func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func nextTag() -> String {
        tagN += 1
        return "mt\(tagN)"
    }

    private func send(_ command: String) throws -> [IMAPLine] {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        let tag = nextTag()
        try s.write("\(tag) \(command)\r\n")
        var lines: [IMAPLine] = []
        let deadline = Date().addingTimeInterval(300)
        while true {
            let remaining = max(1, deadline.timeIntervalSinceNow)
            let lineText = try s.readLine(timeout: remaining)
            var literal: Data? = nil
            if let n = IMAPSession.literalSize(atEndOf: lineText) {
                literal = try s.readExact(n, timeout: max(5, deadline.timeIntervalSinceNow))
            }
            lines.append(IMAPLine(text: lineText, literal: literal))
            if lineText.hasPrefix(tag + " ") { break }
            if Date() > deadline { throw MailError.connection("The IMAP server took too long.") }
        }
        let last = lines.last?.text ?? ""
        // The tagged answer is "<tag> OK ...", "<tag> NO ..." or "<tag> BAD ...".
        // Take the status word after the tag and the space; do not count into it.
        let rest = last.hasPrefix(tag + " ") ? String(last.dropFirst(tag.count + 1)) : ""
        let status = String(rest.prefix(while: { $0 != " " }))
        if status != "OK" {
            let msg = String(rest.dropFirst(min(rest.count, status.count))).trimmingCharacters(in: .whitespaces)
            let upper = command.uppercased()
            if upper.hasPrefix("LOGIN") || upper.hasPrefix("AUTHENTICATE") {
                throw MailError.auth("Sign-in failed: \(msg) Check your email and password. Many providers need an app password for mail apps.")
            }
            throw MailError.protocolError("The mail server said: \(msg)")
        }
        return lines
    }

    static func literalSize(atEndOf line: String) -> Int? {
        guard line.hasSuffix("}") else { return nil }
        guard let open = line.lastIndex(of: "{") else { return nil }
        let inner = line[line.index(after: open)..<line.index(before: line.endIndex)]
        let digits = inner.hasSuffix("+") ? String(inner.dropLast()) : String(inner)
        guard let n = Int(digits), n >= 0 else { return nil }
        return n
    }

    func login(email: String, password: String) throws {
        _ = try send("LOGIN \(quote(email)) \(quote(password))")
    }

    func select(_ mailbox: String) throws -> (exists: Int, uidNext: Int?) {
        let lines = try send("SELECT \(quote(mailbox))")
        var exists = 0
        var uidNext: Int? = nil
        for l in lines {
            if let m = IMAPSession.groups(#"\* (\d+) EXISTS"#, l.text), let n = Int(m[0]) { exists = n }
            if let m = IMAPSession.groups(#"\[UIDNEXT (\d+)\]"#, l.text), let n = Int(m[0]) { uidNext = n }
        }
        return (exists, uidNext)
    }

    func fetchSummaries(limit: Int = 50) throws -> [MailSummary] {
        try fetchSummaries(mailbox: "INBOX", limit: limit)
    }

    func fetchSummaries(mailbox: String, limit: Int = 50) throws -> [MailSummary] {
        let sel = try select(mailbox)
        if sel.exists == 0 { return [] }
        let next = sel.uidNext ?? sel.exists + 1
        let start = max(1, next - limit)
        let lines = try send("UID FETCH \(start):* (UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM TO SUBJECT DATE MESSAGE-ID)])")
        var out: [MailSummary] = []
        for l in lines {
            guard l.text.range(of: #"^\* \d+ FETCH \("#, options: .regularExpression) != nil else { continue }
            guard let uidG = IMAPSession.groups(#"\bUID (\d+)"#, l.text), let uid = Int(uidG[0]) else { continue }
            let seen = l.text.contains("\\Seen")
            let headerText = l.literal.map { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) ?? "" } ?? ""
            let headers = MIME.parseHeaderBlock(headerText)
            let from = MIME.decodeHeader(headers["from"] ?? "")
            let to = MIME.decodeHeader(headers["to"] ?? "")
            let subject = MIME.decodeHeader(headers["subject"] ?? "")
            let messageID = headers["message-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            var date = Date()
            if let d = MIME.parseDate(headers["date"] ?? "") {
                date = d
            } else if let idG = IMAPSession.groups(#"INTERNALDATE "([^"]+)""#, l.text), let d = MIME.parseDate(idG[0]) {
                date = d
            }
            out.append(MailSummary(
                uid: uid,
                from: from,
                to: to,
                subject: subject.isEmpty ? "(no subject)" : subject,
                date: date,
                seen: seen,
                messageID: messageID
            ))
        }
        return out.sorted { $0.uid > $1.uid }
    }

    func fetchMessage(uid: Int) throws -> MailBody {
        try fetchMessage(uid: uid, mailbox: "INBOX")
    }

    func fetchMessage(uid: Int, mailbox: String) throws -> MailBody {
        _ = try select(mailbox)
        let lines = try send("UID FETCH \(uid) (BODY.PEEK[])")
        var raw: Data? = nil
        for l in lines {
            if l.text.contains("FETCH (") && l.literal != nil {
                raw = l.literal
                break
            }
        }
        guard let data = raw else { throw MailError.protocolError("The message could not be loaded.") }
        _ = try? send("UID STORE \(uid) +FLAGS (\\Seen)")
        return MIME.parse(data)
    }

    /// Saves a copy of a sent message in the given mailbox (IMAP APPEND).
    func append(mailbox: String, message: String) throws {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        let body = Data(message.utf8)
        let tag = nextTag()
        try s.write("\(tag) APPEND \(quote(mailbox)) (\\Seen) {\(body.count)}\r\n")
        let cont = try s.readLine(timeout: 60)
        if cont.hasPrefix(tag + " ") {
            let rest = String(cont.dropFirst(tag.count + 1))
            throw MailError.protocolError("The mail server did not accept the Sent copy: \(rest)")
        }
        if !cont.hasPrefix("+") {
            throw MailError.protocolError("The mail server did not accept the Sent copy: \(cont)")
        }
        try s.write(body)
        try s.write("\r\n")
        let deadline = Date().addingTimeInterval(120)
        while true {
            let remaining = max(1, deadline.timeIntervalSinceNow)
            let line = try s.readLine(timeout: remaining)
            if line.hasPrefix(tag + " ") {
                let rest = String(line.dropFirst(tag.count + 1))
                let status = String(rest.prefix(while: { $0 != " " }))
                if status != "OK" {
                    throw MailError.protocolError("The mail server did not save the Sent copy: \(rest)")
                }
                return
            }
            if Date() > deadline { throw MailError.connection("The IMAP server took too long.") }
        }
    }

    /// Lists every mailbox name on the server.
    func listMailboxes() throws -> [String] {
        let lines = try send("LIST \"\" \"*\"")
        var out: [String] = []
        for l in lines {
            guard l.text.hasPrefix("* LIST ") else { continue }
            if let name = IMAPSession.mailboxName(l.text) { out.append(name) }
        }
        return out
    }

    /// Reads the mailbox name from a LIST answer line.
    static func mailboxName(_ line: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"^\* LIST \([^)]*\) (?:"[^"]*"|NIL) (.+)$"#, options: [.caseInsensitive]) else { return nil }
        let ns = line as NSString
        guard let m = re.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        var name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        if name.count >= 2 && name.hasPrefix("\"") && name.hasSuffix("\"") {
            name = String(name.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return name
    }

    /// Finds the Sent mailbox name the server uses ("Sent", "INBOX.Sent", "Sent Items", ...).
    func sentMailbox() -> String {
        let names = (try? listMailboxes()) ?? []
        for n in names {
            let last = n.split(whereSeparator: { $0 == "." || $0 == "/" }).last.map(String.init)?.lowercased() ?? n.lowercased()
            if last == "sent" || last == "sent items" || last == "sent messages" || last == "sent mail" { return n }
        }
        for n in names {
            let lower = n.lowercased()
            if lower.contains("sent") && !lower.contains("draft") { return n }
        }
        return "Sent"
    }

    /// Marks a message deleted and removes it from the mailbox.
    func deleteMessage(uid: Int, mailbox: String) throws {
        _ = try select(mailbox)
        _ = try send("UID STORE \(uid) +FLAGS (\\Deleted)")
        do {
            _ = try send("UID EXPUNGE \(uid)")
        } catch {
            _ = try send("EXPUNGE")
        }
    }

    static func groups(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 1..<m.numberOfRanges {
            let r = m.range(at: i)
            if r.location == NSNotFound || r.location + r.length > ns.length {
                out.append("")
            } else {
                out.append(ns.substring(with: r))
            }
        }
        return out
    }
}

/// Entry points the app calls from a background task.
enum MailService {
    static func testInbox(_ acc: Account, password: String, timeout: TimeInterval = 45) throws -> Int {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort, timeout: timeout)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        let sel = try s.select("INBOX")
        return sel.exists
    }

    static func fetchInbox(_ acc: Account, password: String) throws -> [MailSummary] {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        return try s.fetchSummaries(limit: 50)
    }

    static func fetchMessage(_ acc: Account, password: String, uid: Int) throws -> MailBody {
        try fetchMessage(acc, password: password, uid: uid, mailbox: "INBOX")
    }

    static func fetchMessage(_ acc: Account, password: String, uid: Int, mailbox: String) throws -> MailBody {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        return try s.fetchMessage(uid: uid, mailbox: mailbox)
    }

    static func fetchSent(_ acc: Account, password: String) throws -> (mailbox: String, mails: [MailSummary]) {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        let box = s.sentMailbox()
        return (box, try s.fetchSummaries(mailbox: box, limit: 100))
    }

    /// Saves the raw sent message in the account's Sent mailbox and returns that mailbox name.
    static func appendSent(_ acc: Account, password: String, message: String) throws -> String {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        let box = s.sentMailbox()
        try s.append(mailbox: box, message: message)
        return box
    }

    static func deleteMessage(_ acc: Account, password: String, uid: Int, mailbox: String) throws {
        let s = IMAPSession(host: acc.imapHost, port: acc.imapPort)
        try s.open()
        defer { s.close() }
        try s.login(email: acc.email, password: password)
        try s.deleteMessage(uid: uid, mailbox: mailbox)
    }
}
