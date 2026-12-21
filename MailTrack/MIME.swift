import Foundation

/// Builds outgoing email (plain text + HTML with the tracking pixel) and
/// parses incoming email into readable text. No third-party code.
enum MIME {
    // MARK: Outgoing

    static func buildMessage(fromName: String, fromAddress: String, to: [String], subject: String, body: String, trackingID: String, trackerBase: String, attachments: [MailAttachment] = [], fontFamily: String = "", fontSize: Int = 15, bold: Bool = false, italic: Bool = false) -> String {
        let fromHeader: String
        if fromName.trimmingCharacters(in: .whitespaces).isEmpty {
            fromHeader = fromAddress
        } else {
            fromHeader = "\(encodeHeader(fromName)) <\(fromAddress)>"
        }
        let domain = fromAddress.split(separator: "@").last.map(String.init) ?? "mailtrack.local"
        let messageID = "<\(UUID().uuidString)@\(domain)>"
        let htmlBody = escapeHTML(body)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "<br>\n")
        let base = trackerBase.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let pixel = "<img src=\"\(base)/open/\(trackingID).gif\" width=\"1\" height=\"1\" alt=\"\" style=\"border:0;width:1px;height:1px;display:block\">"
        // Font style and size are plain inline CSS on the body: family and size only.
        // No color changes, no extra images or links, so they add no spam points.
        let rawFamily = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = rawFamily.filter { ch in
            ch.isLetter || ch.isNumber || ch == " " || ch == "," || ch == "-" || ch == "'"
        }
        let family = rawFamily.isEmpty ? "-apple-system,Helvetica,Arial,sans-serif" : (allowed.isEmpty ? "-apple-system,Helvetica,Arial,sans-serif" : allowed)
        let size = min(48, max(10, fontSize))
        var style = "font-family:\(family);font-size:\(size)px;line-height:1.45;color:#111"
        if bold { style += ";font-weight:bold" }
        if italic { style += ";font-style:italic" }
        let html = "<!doctype html><html><body style=\"\(style)\"><div>\(htmlBody)</div>\(pixel)</body></html>"
        let htmlQP = qpEncode(html)
        let textQP = qpEncode(body)

        var m = ""
        m += "From: \(fromHeader)\r\n"
        m += "To: \(to.joined(separator: ", "))\r\n"
        m += "Reply-To: \(fromAddress)\r\n"
        m += "Subject: \(encodeHeader(subject))\r\n"
        m += "Date: \(rfc2822(Date()))\r\n"
        m += "Message-ID: \(messageID)\r\n"
        m += "MIME-Version: 1.0\r\n"
        if attachments.isEmpty {
            // One text/html part: no multipart boundary anywhere in the mail.
            m += "Content-Type: text/html; charset=UTF-8\r\n"
            m += "Content-Transfer-Encoding: quoted-printable\r\n"
            m += "\r\n"
            m += htmlQP
            return m
        }
        // Mail with an attachment is plain text only. A hidden 1x1 image (the
        // tracking pixel) in an HTML part next to an attachment is a spam signal
        // (SpamAssassin HTML_IMAGE_ONLY, MPART_ALT_DIFF; iCloud junk filter), so
        // attachment mail has no HTML part and no pixel: one text/plain body part
        // inside multipart/mixed, then the files.
        let boundary = "mt-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        m += "Content-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n"
        m += "\r\n"
        m += "--\(boundary)\r\n"
        m += "Content-Type: text/plain; charset=UTF-8\r\n"
        m += "Content-Transfer-Encoding: quoted-printable\r\n"
        m += "\r\n"
        m += textQP
        for a in attachments {
            let safe = asciiFileName(a.name)
            m += "\r\n--\(boundary)\r\n"
            m += "Content-Type: \(a.mimeType); name=\"\(safe)\"\r\n"
            m += "Content-Transfer-Encoding: base64\r\n"
            m += "Content-Disposition: attachment; \(dispositionName(a.name, safe))\r\n"
            m += "\r\n"
            m += base64Wrap(a.data)
        }
        m += "\r\n--\(boundary)--\r\n"
        return m
    }

    /// File name with only plain ASCII characters, safe inside a quoted header value.
    private static func asciiFileName(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
        let out = clean.unicodeScalars.map { v -> String in
            (v.value >= 32 && v.value < 127) ? String(v) : "_"
        }
        let joined = out.joined()
        return joined.isEmpty ? "attachment" : joined
    }

    /// filename="..." for ASCII names; also RFC 2231 filename* when the name has other characters.
    private static func dispositionName(_ raw: String, _ safe: String) -> String {
        let ascii = raw.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 }
        if ascii && raw == safe { return "filename=\"\(safe)\"" }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let enc = raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? safe
        return "filename=\"\(safe)\"; filename*=UTF-8''\(enc)"
    }
    static func base64Wrap(_ data: Data) -> String {
        let b64 = data.base64EncodedString()
        if b64.isEmpty { return "" }
        var out = ""
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 76, limitedBy: b64.endIndex) ?? b64.endIndex
            out += b64[i..<j] + "\r\n"
            i = j
        }
        return String(out.dropLast(2))
    }

    /// Quoted-printable (RFC 2045). Some mail apps, including Apple Mail with iCloud,
    /// show base64 text bodies as garbage symbols. Quoted-printable text shows correctly.
    static func qpEncode(_ s: String) -> String {
        let unified = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for line in unified.components(separatedBy: "\n") {
            let bytes = Array(line.utf8)
            var cur = ""
            for (i, b) in bytes.enumerated() {
                let last = i == bytes.count - 1
                var piece: String
                if b == 0x3D {
                    piece = "=3D"
                } else if b == 0x09 || b == 0x20 {
                    piece = last ? String(format: "=%02X", b) : String(UnicodeScalar(b))
                } else if b >= 0x21 && b <= 0x7E {
                    piece = String(UnicodeScalar(b))
                } else {
                    piece = String(format: "=%02X", b)
                }
                if cur.count + piece.count > 75 {
                    // A space or tab must not sit at the end of a soft-broken line.
                    if piece == " " { piece = "=20" } else if piece == "\t" { piece = "=09" }
                    out.append(cur + "=")
                    cur = ""
                }
                cur += piece
            }
            out.append(cur)
        }
        return out.joined(separator: "\r\n")
    }

    static func encodeHeader(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let ascii = clean.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value < 127 }
        if ascii { return clean }
        return "=?UTF-8?B?\(Data(clean.utf8).base64EncodedString())?="
    }

    static func escapeHTML(_ s: String) -> String {
        var o = s
        o = o.replacingOccurrences(of: "&", with: "&amp;")
        o = o.replacingOccurrences(of: "<", with: "&lt;")
        o = o.replacingOccurrences(of: ">", with: "&gt;")
        o = o.replacingOccurrences(of: "\"", with: "&quot;")
        return o
    }

    private static func rfc2822(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f.string(from: date)
    }

    // MARK: Incoming

    static func parse(_ raw: Data) -> MailBody {
        let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let headData: Data
        let bodyData: Data
        if let r = raw.range(of: sep) {
            headData = raw.subdata(in: raw.startIndex..<r.lowerBound)
            bodyData = raw.subdata(in: r.upperBound..<raw.endIndex)
        } else {
            headData = raw
            bodyData = Data()
        }
        let headers = parseHeaderBlockData(headData)
        let subject = decodeHeader(headers["subject"] ?? "").trimmingCharacters(in: .whitespaces)
        let from = decodeHeader(headers["from"] ?? "")
        let to = decodeHeader(headers["to"] ?? "")
        let date = parseDate(headers["date"] ?? "") ?? Date()
        var plain = ""
        var html = ""
        collect(headers: headers, body: bodyData, plain: &plain, html: &html)
        let text: String
        if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = plain.trimmingCharacters(in: .newlines)
        } else if !html.isEmpty {
            text = stripHTML(html)
        } else {
            text = "(This message has no readable text.)"
        }
        return MailBody(subject: subject.isEmpty ? "(no subject)" : subject, from: from, to: to, date: date, text: text)
    }

    static func parseHeaderBlock(_ text: String) -> [String: String] {
        parseHeaderBlockData(Data(text.utf8))
    }

    static func parseHeaderBlockData(_ data: Data) -> [String: String] {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        var headers: [String: String] = [:]
        var currentKey: String? = nil
        var currentValue = ""
        func flush() {
            if let k = currentKey { headers[k] = currentValue.trimmingCharacters(in: .whitespaces) }
            currentKey = nil
            currentValue = ""
        }
        for line in unified.components(separatedBy: "\n") {
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                currentValue += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                flush()
                if let colon = line.firstIndex(of: ":") {
                    currentKey = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    currentValue = String(line[line.index(after: colon)...])
                }
            }
        }
        flush()
        return headers
    }

    private static func collect(headers: [String: String], body: Data, plain: inout String, html: inout String) {
        let ct = (headers["content-type"] ?? "text/plain").lowercased()
        let cte = (headers["content-transfer-encoding"] ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if ct.contains("multipart/") {
            let boundary = headerParam(headers["content-type"] ?? "", "boundary")
            if boundary.isEmpty { return }
            let parts = splitParts(body: body, boundary: boundary)
            for p in parts {
                let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
                var headData = Data()
                var partBody = p
                if let r = p.range(of: sep) {
                    headData = p.subdata(in: p.startIndex..<r.lowerBound)
                    partBody = p.subdata(in: r.upperBound..<p.endIndex)
                }
                let ph = parseHeaderBlockData(headData)
                collect(headers: ph, body: partBody, plain: &plain, html: &html)
            }
            return
        }
        let decoded: String
        if cte.contains("base64") {
            if let d = Data(base64Encoded: body.asText, options: .ignoreUnknownCharacters) {
                decoded = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
            } else {
                decoded = body.asText
            }
        } else if cte.contains("quoted-printable") {
            decoded = decodeQuotedPrintable(body.asText)
        } else {
            decoded = String(data: body, encoding: .utf8) ?? String(data: body, encoding: .isoLatin1) ?? ""
        }
        if ct.contains("text/plain") {
            if plain.isEmpty { plain = decoded }
        } else if ct.contains("text/html") {
            if html.isEmpty { html = decoded }
        }
    }

    private static func headerParam(_ value: String, _ name: String) -> String {
        for piece in value.components(separatedBy: ";") {
            let t = piece.trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix(name.lowercased() + "=") {
                var v = String(t.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("\"") { v = String(v.dropFirst()) }
                if v.hasSuffix("\"") { v = String(v.dropLast()) }
                return v
            }
        }
        return ""
    }

    private static func splitParts(body: Data, boundary: String) -> [Data] {
        let text = String(data: body, encoding: .isoLatin1) ?? ""
        let marker = "--" + boundary
        let segments = text.components(separatedBy: marker)
        var out: [Data] = []
        for (i, seg) in segments.enumerated() {
            if i == 0 { continue }
            if seg.hasPrefix("--") { break }
            var s = seg
            if s.hasPrefix("\r\n") { s = String(s.dropFirst(2)) }
            else if s.hasPrefix("\n") { s = String(s.dropFirst(1)) }
            if s.hasSuffix("\r\n") { s = String(s.dropLast(2)) }
            out.append(s.data(using: .isoLatin1) ?? Data())
        }
        return out
    }

    static func decodeHeader(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        var out = ""
        var rest = s[...]
        while let start = rest.range(of: "=?") {
            out += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            if let end = after.range(of: "?=") {
                let word = after[..<end.lowerBound]
                let parts = word.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3 {
                    let enc = parts[1].uppercased()
                    let payload = String(parts[2])
                    if enc == "B", let d = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
                        out += String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? payload
                    } else if enc == "Q" {
                        out += decodeQuotedPrintable(payload.replacingOccurrences(of: "_", with: " "))
                    } else {
                        out += String(rest[start.lowerBound..<end.upperBound])
                    }
                    var tail = after[end.upperBound...]
                    if tail.hasPrefix("=?") {
                        while let f = tail.first, f == " " || f == "\t" { tail = tail.dropFirst() }
                    }
                    rest = tail
                } else {
                    out += "=?"
                    rest = after
                }
            } else {
                out += "=?"
                rest = after
            }
        }
        out += rest
        return out
    }

    static func decodeQuotedPrintable(_ s: String) -> String {
        let bytes = [UInt8](s.utf8)
        var out = [UInt8]()
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            if c == 0x3D {
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }
                if i + 2 < bytes.count, let v = hexValue(bytes[i + 1]), let w = hexValue(bytes[i + 2]) {
                    out.append(v * 16 + w)
                    i += 3
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return String(data: Data(out), encoding: .utf8) ?? String(data: Data(out), encoding: .isoLatin1) ?? ""
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</(p|div|tr|li|h[1-6]|blockquote)>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<li[^>]*>", with: "• ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&ndash;", "–"),
        ]
        for (a, b) in entities { s = s.replacingOccurrences(of: a, with: b) }
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseDate(_ s: String) -> Date? {
        let text = s.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        let formats = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm Z",
            "d MMM yyyy HH:mm Z",
            "EEE, d MMM yy HH:mm:ss Z",
            "dd-MMM-yyyy HH:mm:ss Z",
        ]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            f.dateFormat = fmt
            if let d = f.date(from: text) { return d }
        }
        return nil
    }
}
