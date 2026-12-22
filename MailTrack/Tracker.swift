import Foundation

struct OpensResponse: Codable {
    let mails: [TrackedMail]
    /// Opens for mail ids the app sent, but that are not stored under this device.
    let orphans: [String: [TrackedOpen]]?
}

/// Talks to the MailTrack tracker Worker (mailtrack/worker in this folder).
enum TrackerClient {
    static let defaultBase = "https://track.iadvocacy.org"
    static let oldBase = "https://mailtrack-tracker.iadvocay.workers.dev"

    static var deviceId: String {
        let key = "MailTrack.deviceId"
        if let v = UserDefaults.standard.string(forKey: key) { return v }
        let v = UUID().uuidString.lowercased()
        UserDefaults.standard.set(v, forKey: key)
        return v
    }

    static func registerSent(base: String, id: String, to: String, subject: String, sentAt: Double) async throws {
        let clean = base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: clean + "/api/sent") else {
            throw MailError.connection("The tracker address is not valid.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 40
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "id": id, "device": deviceId, "to": to, "subject": subject, "sentAt": sentAt,
        ])
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MailError.connection("The tracker did not accept the sent mail.")
        }
    }

    /// Saves the ntfy topic for this device. The worker pushes there when a mail is opened.
    static func registerPush(base: String, topic: String) async throws {
        let clean = base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: clean + "/api/push") else {
            throw MailError.connection("The tracker address is not valid.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 40
        req.httpBody = try JSONSerialization.data(withJSONObject: ["device": deviceId, "topic": topic])
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MailError.connection("The tracker did not accept the push topic.")
        }
    }

    static func fetchOpens(base: String, ids: [String] = []) async throws -> OpensResponse {
        let clean = base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard var comps = URLComponents(string: clean + "/api/opens") else {
            throw MailError.connection("The tracker address is not valid.")
        }
        var items = [URLQueryItem(name: "device", value: deviceId)]
        if !ids.isEmpty {
            items.append(URLQueryItem(name: "ids", value: ids.prefix(300).joined(separator: ",")))
        }
        comps.queryItems = items
        guard let url = comps.url else {
            throw MailError.connection("The tracker address is not valid.")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 40
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MailError.connection("The tracker did not answer.")
        }
        return try JSONDecoder().decode(OpensResponse.self, from: data)
    }
}
