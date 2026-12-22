import Foundation

/// A small SMTP client: implicit TLS on 465, or STARTTLS on 587.
final class SMTPSession {
    private let host: String
    private let port: Int
    private let startTLS: Bool
    private let connectTimeout: TimeInterval
    private var sock: LineSocket?

    init(host: String, port: Int, startTLS: Bool, timeout: TimeInterval = 45) {
        self.host = host
        self.port = port
        self.startTLS = startTLS
        self.connectTimeout = timeout
    }

    private func reply(expected: [Int], _ what: String, timeout: TimeInterval = 180) throws -> String {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        var lines: [String] = []
        var code = 0
        while true {
            let line = try s.readLine(timeout: timeout)
            lines.append(line)
            if line.count >= 3, let c = Int(line.prefix(3)) { code = c }
            if line.count >= 4 {
                let idx = line.index(line.startIndex, offsetBy: 3)
                if line[idx] == "-" { continue }
            }
            break
        }
        let text = lines.joined(separator: "\n")
        if !expected.contains(code) {
            if code == 535 || code == 534 || code == 530 {
                throw MailError.auth("Sign-in failed: \(text)")
            }
            throw MailError.protocolError("The mail server said (during \(what)): \(text)")
        }
        return text
    }

    func connect() throws {
        let s = try LineSocket(host: host, port: port, implicitTLS: !startTLS, timeout: connectTimeout)
        sock = s
        _ = try reply(expected: [220], "greeting")
    }

    /// Says hello, switches to TLS first when STARTTLS is used, and returns the server's capabilities.
    /// The EHLO name is the sender's real domain, not "mailtrack.local": a made-up
    /// ".local" name is a spam signal.
    func hello(helo: String) throws -> String {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        try s.write("EHLO \(helo)\r\n")
        var caps = try reply(expected: [250], "hello")
        if startTLS {
            try s.write("STARTTLS\r\n")
            _ = try reply(expected: [220], "starttls")
            s.startTLS()
            try s.write("EHLO \(helo)\r\n")
            caps = try reply(expected: [250], "hello after starttls")
        }
        return caps
    }

    func login(user: String, password: String, caps: String) throws {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        let upper = caps.uppercased()
        if upper.contains("PLAIN") {
            let token = Data("\u{0}\(user)\u{0}\(password)".utf8).base64EncodedString()
            try s.write("AUTH PLAIN \(token)\r\n")
            _ = try reply(expected: [235], "sign-in")
        } else if upper.contains("LOGIN") {
            try s.write("AUTH LOGIN\r\n")
            _ = try reply(expected: [334], "sign-in")
            try s.write(Data(user.utf8).base64EncodedString() + "\r\n")
            _ = try reply(expected: [334], "sign-in user")
            try s.write(Data(password.utf8).base64EncodedString() + "\r\n")
            _ = try reply(expected: [235], "sign-in password")
        } else {
            throw MailError.auth("The mail server does not offer sign-in (AUTH) for sending. SMTP AUTH may be turned off for this mailbox, or the provider blocks app sign-in.")
        }
    }

    func send(from: String, to: [String], message: String) throws {
        guard let s = sock else { throw MailError.connection("Not connected.") }
        try s.write("MAIL FROM:<\(from)>\r\n")
        _ = try reply(expected: [250], "sender")
        for recipient in to {
            try s.write("RCPT TO:<\(recipient)>\r\n")
            _ = try reply(expected: [250, 251], "recipient \(recipient)")
        }
        try s.write("DATA\r\n")
        _ = try reply(expected: [354], "data")
        var base = message
        if base.hasSuffix("\r\n") { base = String(base.dropLast(2)) }
        var out = ""
        for line in base.components(separatedBy: "\r\n") {
            out += (line.hasPrefix(".") ? "." + line : line) + "\r\n"
        }
        out += ".\r\n"
        try s.write(out)
        _ = try reply(expected: [250], "message", timeout: 600)
    }

    func close() {
        if sock != nil {
            try? sock?.write("QUIT\r\n")
        }
        sock?.close()
        sock = nil
    }
}

/// The raw message that was sent and its Message-ID header value.
struct SentMessage {
    let text: String
    let messageID: String
}

enum SMTP {
    static func send(account: Account, password: String, to: [String], subject: String, body: String, bodyHTML: String? = nil, trackingID: String, attachments: [MailAttachment] = []) throws -> SentMessage {
        let domain = account.email.split(separator: "@").last.map(String.init) ?? "mailtrack.local"
        let messageID = "<\(UUID().uuidString)@\(domain)>"
        let message = MIME.buildMessage(
            fromName: account.displayName,
            fromAddress: account.email,
            to: to,
            subject: subject,
            body: body,
            trackingID: trackingID,
            trackerBase: account.trackerURL,
            attachments: attachments,
            richHTML: bodyHTML,
            messageID: messageID
        )
        let s = try connectWithRetry(account: account, password: password)
        defer { s.close() }
        try s.send(from: account.email, to: to, message: message)
        return SentMessage(text: message, messageID: messageID)
    }

    /// Opens the SMTP connection and signs in. When port 465 does not answer in 20 s,
    /// the app tries port 587 with STARTTLS on the same host once. Only the connect
    /// and sign-in steps repeat, so a mail is never sent twice.
    private static func connectWithRetry(account: Account, password: String) throws -> SMTPSession {
        var targets: [(port: Int, startTLS: Bool)] = [(account.smtpPort, account.smtpStartTLS)]
        if account.smtpPort == 465 && !account.smtpStartTLS {
            targets.append((587, true))
        }
        var lastError: Error?
        for target in targets {
            let s = SMTPSession(host: account.smtpHost, port: target.port, startTLS: target.startTLS)
            do {
                try s.connect()
                let caps = try s.hello(helo: heloName(account))
                try s.login(user: account.email, password: password, caps: caps)
                return s
            } catch let err as MailError {
                s.close()
                lastError = err
                // A wrong password or a refused sign-in will not get better on another port.
                if case .auth = err { throw err }
            } catch {
                s.close()
                lastError = error
            }
        }
        throw lastError ?? MailError.connection("Could not connect to \(account.smtpHost).")
    }

    static func test(account: Account, password: String, timeout: TimeInterval = 45) throws {
        let s = SMTPSession(host: account.smtpHost, port: account.smtpPort, startTLS: account.smtpStartTLS, timeout: timeout)
        try s.connect()
        defer { s.close() }
        let caps = try s.hello(helo: heloName(account))
        try s.login(user: account.email, password: password, caps: caps)
    }

    /// A real host name for EHLO: the sender's mail domain, or the SMTP host as fallback.
    private static func heloName(_ account: Account) -> String {
        let domain = account.email.split(separator: "@").last.map(String.init) ?? ""
        let clean = domain.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        if clean.contains(".") { return clean }
        let host = account.smtpHost.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
        return host.contains(".") ? host : "localhost"
    }
}
