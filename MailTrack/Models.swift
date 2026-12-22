import Foundation

struct Account: Codable, Equatable {
    var email: String
    var displayName: String
    var imapHost: String
    var imapPort: Int
    var smtpHost: String
    var smtpPort: Int
    var smtpStartTLS: Bool
    var trackerURL: String

    var domain: String {
        email.split(separator: "@").last.map(String.init)?.lowercased() ?? ""
    }

    /// Gives common providers their real servers; any other domain is guessed
    /// as mail.<domain>, which the user can change on the setup screen.
    static func guess(email rawEmail: String) -> Account {
        let addr = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let domain = addr.split(separator: "@").last.map(String.init)?.lowercased() ?? ""
        let local = addr.split(separator: "@").first.map(String.init) ?? ""
        var imapHost = "mail.\(domain)"
        var imapPort = 993
        var smtpHost = "mail.\(domain)"
        var smtpPort = 465
        var startTLS = false
        switch domain {
        case "gmail.com", "googlemail.com":
            imapHost = "imap.gmail.com"
            smtpHost = "smtp.gmail.com"
        case "outlook.com", "hotmail.com", "live.com", "msn.com":
            imapHost = "outlook.office365.com"
            smtpHost = "smtp.office365.com"
            smtpPort = 587
            startTLS = true
        case "hostinger.com":
            imapHost = "imap.hostinger.com"
            smtpHost = "smtp.hostinger.com"
        case "zoho.com", "zohomail.com":
            imapHost = "imap.zoho.com"
            smtpHost = "smtp.zoho.com"
        case "yahoo.com":
            imapHost = "imap.mail.yahoo.com"
            smtpHost = "smtp.mail.yahoo.com"
        case "icloud.com", "me.com", "mac.com":
            imapHost = "imap.mail.me.com"
            smtpHost = "smtp.mail.me.com"
            smtpPort = 587
            startTLS = true
        default:
            break
        }
        return Account(
            email: addr,
            displayName: local,
            imapHost: imapHost,
            imapPort: imapPort,
            smtpHost: smtpHost,
            smtpPort: smtpPort,
            smtpStartTLS: startTLS,
            trackerURL: TrackerClient.defaultBase
        )
    }
}

struct MailSummary: Identifiable, Hashable {
    let uid: Int
    let from: String
    let to: String
    let subject: String
    let date: Date
    let seen: Bool
    var messageID: String? = nil
    var id: Int { uid }
}

struct MailBody {
    let subject: String
    let from: String
    let to: String
    let date: Date
    let text: String
    var attachments: [MailAttachment] = []
    /// Message-ID header, to match a Sent mail with the copy saved on this phone.
    var messageID: String? = nil
}

struct MailAttachment {
    let name: String
    let mimeType: String
    let data: Data
}

struct MailTarget: Hashable {
    let uid: Int
    let mailbox: String
}

struct TrackedOpen: Codable, Hashable, Identifiable {
    let at: Double
    let ua: String
    var id: Double { at }
    var date: Date { Date(timeIntervalSince1970: at / 1000) }
}

struct TrackedMail: Codable, Identifiable, Hashable {
    let id: String
    let to: String
    let subject: String
    let sentAt: Double
    var opens: [TrackedOpen]
    /// Message-ID of the sent mail, to find its copy in the Sent folder.
    var messageID: String? = nil
    var date: Date { Date(timeIntervalSince1970: sentAt / 1000) }
}

/// A sent mail that the tracker did not confirm yet. Tried again later, in the
/// background, until the tracker answers.
struct PendingTrack: Codable {
    let id: String
    let to: String
    let subject: String
    let sentAt: Double
}
