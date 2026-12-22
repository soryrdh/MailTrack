import Foundation

/// One IMAP + SMTP server combination typed by the user.
struct ServerCandidate: Hashable {
    var imapHost: String
    var imapPort: Int
    var smtpHost: String
    var smtpPort: Int
    var smtpStartTLS: Bool
}

/// Signs in with exactly the servers the user typed.
/// No other server is guessed, filled in, or tried.
enum ServerFinder {
    static func signIn(preferred: Account, entered: ServerCandidate, password: String, onAttempt: ((SignInEntry) -> Void)? = nil) async throws -> Account {
        func log(_ stage: String, _ server: String, ok: Bool, _ message: String) {
            onAttempt?(SignInEntry(time: Date(), stage: stage, server: server, ok: ok, message: message))
        }

        var test = preferred
        test.imapHost = entered.imapHost
        test.imapPort = entered.imapPort
        test.smtpHost = entered.smtpHost
        test.smtpPort = entered.smtpPort
        test.smtpStartTLS = entered.smtpStartTLS

        let imapLabel = "\(entered.imapHost) port \(entered.imapPort)\(entered.imapPort == 143 ? " STARTTLS" : "")"
        let smtpLabel = "\(entered.smtpHost) port \(entered.smtpPort)\(entered.smtpStartTLS ? " STARTTLS" : "")"

        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try MailService.testInbox(test, password: password, timeout: 45)
            }.value
            log("Incoming mail (IMAP)", imapLabel, ok: true, "OK")
        } catch {
            let text = error.localizedDescription
            log("Incoming mail (IMAP)", imapLabel, ok: false, text)
            let summary = "Incoming mail (IMAP) \(imapLabel) failed: \(text)"
            log("Result", "", ok: false, summary)
            throw MailError.auth(summary)
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try SMTP.test(account: test, password: password, timeout: 45)
            }.value
            log("Outgoing mail (SMTP)", smtpLabel, ok: true, "OK")
            log("Result", "", ok: true, "Signed in. IMAP \(imapLabel); SMTP \(smtpLabel)")
        } catch {
            let text = error.localizedDescription
            log("Outgoing mail (SMTP)", smtpLabel, ok: false, text)
            log("Result", "", ok: true, "Signed in for incoming mail only. Outgoing mail (SMTP) \(smtpLabel) failed: \(text)")
        }
        return test
    }
}
