import Foundation

enum MailError: LocalizedError {
    case connection(String)
    case protocolError(String)
    case auth(String)

    var errorDescription: String? {
        switch self {
        case .connection(let m), .protocolError(let m), .auth(let m):
            return m
        }
    }
}

/// A TLS-capable TCP socket with line reads and exact byte reads, built on
/// CFStream so it can start plain and switch to TLS for STARTTLS.
final class LineSocket {
    private var input: InputStream
    private var output: OutputStream
    private var buffer = Data()
    private var closed = false

    init(host: String, port: Int, implicitTLS: Bool, timeout: TimeInterval = 45) throws {
        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, host as CFString, UInt32(port), &readStream, &writeStream)
        guard let r = readStream?.takeRetainedValue(), let w = writeStream?.takeRetainedValue() else {
            throw MailError.connection("Could not open a connection to \(host):\(port).")
        }
        input = r as InputStream
        output = w as OutputStream
        if implicitTLS {
            applyTLS()
        }
        input.open()
        output.open()

        let deadline = Date().addingTimeInterval(timeout)
        while output.streamStatus == .opening || input.streamStatus == .opening {
            if Date() > deadline {
                close()
                throw MailError.connection("The server \(host):\(port) did not answer in time.")
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        if output.streamStatus != .open || input.streamStatus != .open {
            let reason = output.streamError?.localizedDescription ?? input.streamError?.localizedDescription ?? "connection failed"
            close()
            throw MailError.connection("Could not reach \(host):\(port). \(reason)")
        }
    }

    deinit { close() }

    private func applyTLS() {
        let settings: [String: Any] = [
            kCFStreamSSLValidatesCertificateChain as String: true,
            kCFStreamSSLLevel as String: StreamSocketSecurityLevel.negotiatedSSL.rawValue,
        ]
        let key = Stream.PropertyKey(rawValue: kCFStreamPropertySSLSettings as String)
        _ = input.setProperty(settings, forKey: key)
        _ = output.setProperty(settings, forKey: key)
    }

    func startTLS() {
        applyTLS()
    }

    func close() {
        if closed { return }
        closed = true
        input.close()
        output.close()
    }

    func write(_ text: String) throws {
        try write(Data(text.utf8))
    }

    func write(_ data: Data) throws {
        var offset = 0
        let bytes = [UInt8](data)
        let deadline = Date().addingTimeInterval(300)
        while offset < bytes.count {
            if Date() > deadline {
                throw MailError.connection("The server stopped taking data.")
            }
            if output.hasSpaceAvailable {
                let n = bytes.withUnsafeBufferPointer { buf -> Int in
                    output.write(buf.baseAddress!.advanced(by: offset), maxLength: bytes.count - offset)
                }
                if n <= 0 {
                    let reason = output.streamError?.localizedDescription ?? "write failed"
                    throw MailError.connection("Connection lost while sending: \(reason)")
                }
                offset += n
            } else {
                if output.streamStatus == .closed || output.streamStatus == .error {
                    throw MailError.connection("Connection closed while sending.")
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }

    private func readMore(timeout: TimeInterval) throws {
        let deadline = Date().addingTimeInterval(timeout)
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            if Date() > deadline {
                throw MailError.connection("The server did not answer in time.")
            }
            if input.hasBytesAvailable {
                let n = input.read(&chunk, maxLength: chunk.count)
                if n > 0 {
                    buffer.append(chunk, count: n)
                    return
                }
                if n == 0 {
                    throw MailError.connection("The server closed the connection.")
                }
                let reason = input.streamError?.localizedDescription ?? "read failed"
                throw MailError.connection("Connection lost while reading: \(reason)")
            }
            if input.streamStatus == .closed || input.streamStatus == .error || input.streamStatus == .atEnd {
                if buffer.isEmpty {
                    throw MailError.connection("The server closed the connection.")
                }
                Thread.sleep(forTimeInterval: 0.01)
                if !input.hasBytesAvailable { return }
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    func readLine(timeout: TimeInterval = 180) throws -> String {
        try readLineData(timeout: timeout).asText
    }

    func readLineData(timeout: TimeInterval = 180) throws -> Data {
        let marker = Data([0x0D, 0x0A])
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let range = buffer.range(of: marker) {
                let line = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                return line
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw MailError.connection("The server did not answer in time.")
            }
            try readMore(timeout: remaining)
        }
    }

    func readExact(_ count: Int, timeout: TimeInterval = 300) throws -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while buffer.count < count {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw MailError.connection("The server did not finish sending in time.")
            }
            try readMore(timeout: remaining)
        }
        let out = buffer.prefix(count)
        buffer.removeSubrange(buffer.startIndex..<buffer.index(buffer.startIndex, offsetBy: count))
        return Data(out)
    }
}

extension Data {
    var asText: String {
        String(data: self, encoding: .utf8) ?? String(data: self, encoding: .isoLatin1) ?? ""
    }
}
