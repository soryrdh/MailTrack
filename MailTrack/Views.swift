import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Resigns the first responder so any open keyboard closes.
private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.account == nil {
            SetupView()
        } else {
            MainView()
        }
    }
}

struct MainView: View {
    var body: some View {
        TabView {
            InboxView()
                .tabItem { Label("Inbox", systemImage: "tray") }
            SentView()
                .tabItem { Label("Sent", systemImage: "paperplane") }
            ComposeView()
                .tabItem { Label("Write", systemImage: "square.and.pencil") }
            TrackedView()
                .tabItem { Label("Opens", systemImage: "eye") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

// MARK: - Setup

struct SetupView: View {
    @EnvironmentObject var model: AppModel

    @State private var email = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var startTLS = false
    @State private var busy = false
    @State private var message: String?

    private func buildAccount() -> Account {
        var acc = Account.guess(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        acc.displayName = displayName.trimmingCharacters(in: .whitespaces)
        acc.imapHost = imapHost.trimmingCharacters(in: .whitespaces)
        acc.smtpHost = smtpHost.trimmingCharacters(in: .whitespaces)
        acc.imapPort = Int(imapPort.trimmingCharacters(in: .whitespaces)) ?? acc.imapPort
        acc.smtpPort = Int(smtpPort.trimmingCharacters(in: .whitespaces)) ?? acc.smtpPort
        acc.smtpStartTLS = startTLS
        return acc
    }

    private var canSignIn: Bool {
        email.contains("@") && !password.isEmpty
            && !imapHost.trimmingCharacters(in: .whitespaces).isEmpty
            && !smtpHost.trimmingCharacters(in: .whitespaces).isEmpty
            && !busy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email address", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Your name (shown as sender)", text: $displayName)
                    SecureField("Password or app password", text: $password)
                } header: {
                    Text("Company email")
                } footer: {
                    Text("Many providers (Google Workspace, Microsoft 365, Hostinger) need an app password for mail apps. Turn on two-step sign-in in your mail account, then create one.")
                }

                Section("Incoming mail (IMAP)") {
                    TextField("IMAP host (for example imap.hostinger.com)", text: $imapHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("IMAP port", text: $imapPort)
                        .keyboardType(.numberPad)
                }

                Section("Outgoing mail (SMTP)") {
                    TextField("SMTP host (for example smtp.hostinger.com)", text: $smtpHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("SMTP port", text: $smtpPort)
                        .keyboardType(.numberPad)
                    Toggle("Use STARTTLS (usually port 587)", isOn: $startTLS)
                }

                if let m = message {
                    Section {
                        Text(m).foregroundStyle(.red).font(.footnote)
                        NavigationLink("Open server log") {
                            SignInLogView()
                        }
                    }
                }

                Section {
                    NavigationLink("Server log (sign-in details)") {
                        SignInLogView()
                    }
                } footer: {
                    Text("Shows every server the app tried and the full error text from each try. Open it and tap Copy if sign-in fails.")
                }

                Section {
                    Button {
                        signIn()
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text(busy ? "Signing in…" : "Sign in")
                        }
                    }
                    .disabled(!canSignIn)
                } footer: {
                    Text("Sign in uses only the servers you type above. The app does not guess or try other servers.")
                }
            }
            .navigationTitle("MailTrack")
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
        }
    }

    private func signIn() {
        message = nil
        busy = true
        let acc = buildAccount()
        let pw = password
        Task {
            do {
                try await model.signIn(account: acc, password: pw)
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - Server log

struct SignInLogView: View {
    @EnvironmentObject var model: AppModel
    @State private var copied = false

    var body: some View {
        List {
            if model.signInLog.isEmpty {
                Text("No sign-in tries yet. Tap Sign in and the log will fill here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.signInLog) { e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(e.server.isEmpty ? e.stage : "\(e.stage) — \(e.server)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(e.ok ? "OK" : "FAILED")
                            .font(.caption).bold()
                            .foregroundStyle(e.ok ? Color.green : Color.red)
                    }
                    Text(e.message)
                        .font(.footnote)
                        .foregroundStyle(e.ok ? Color.primary : Color.red)
                        .textSelection(.enabled)
                    Text(e.time, format: .dateTime.hour().minute().second())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .navigationTitle("Server log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = SignInLog.text(model.signInLog)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(model.signInLog.isEmpty)
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Clear") {
                    model.clearSignInLog()
                    copied = false
                }
                .disabled(model.signInLog.isEmpty)
            }
        }
    }
}

// MARK: - Inbox

struct InboxView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if let err = model.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                    }
                }
                ForEach(model.inbox) { item in
                    NavigationLink(value: item.uid) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(displayName(item.from))
                                    .font(.subheadline)
                                    .fontWeight(item.seen ? .regular : .bold)
                                    .lineLimit(1)
                                Spacer()
                                Text(AppModel.timeString(item.date))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.subject)
                                .font(.subheadline)
                                .foregroundStyle(item.seen ? .secondary : .primary)
                                .lineLimit(2)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { _ = await model.deleteMessage(uid: item.uid, mailbox: "INBOX") }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                if model.inbox.isEmpty && model.inboxLoaded && !model.loadingInbox {
                    Text("No messages in the inbox.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Inbox")
            .navigationDestination(for: Int.self) { uid in
                MessageView(uid: uid, mailbox: "INBOX")
            }
            .refreshable {
                await model.loadInbox(force: true)
            }
            .overlay {
                if model.loadingInbox && model.inbox.isEmpty {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.loadInbox(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await model.loadInbox(force: false)
            }
        }
    }

    private func displayName(_ from: String) -> String {
        if let i = from.firstIndex(of: "<") {
            let name = from[..<i].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            if !name.isEmpty { return name }
        }
        return from
    }
}

struct MessageView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let uid: Int
    let mailbox: String
    @State private var loaded: MailBody?
    @State private var errorText: String?
    @State private var alertText: String?
    @State private var showReply = false
    @State private var deleting = false

    private var senderAddress: String {
        let from = loaded?.from ?? ""
        if let l = from.firstIndex(of: "<"), let r = from.firstIndex(of: ">"), l < r {
            return String(from[from.index(after: l)..<r]).trimmingCharacters(in: .whitespaces)
        }
        return from.trimmingCharacters(in: .whitespaces)
    }

    private var replySubject: String {
        let s = loaded?.subject ?? ""
        let lower = s.lowercased()
        if lower.hasPrefix("re:") { return s }
        return "Re: \(s)"
    }

    private var replyBody: String {
        guard let b = loaded else { return "" }
        let quoted = b.text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> " + String($0) }
            .joined(separator: "\n")
        return "\n\nOn \(AppModel.timeString(b.date)), \(b.from) wrote:\n\(quoted)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let b = loaded {
                    Text(b.subject).font(.title3).bold()
                    Text("From: \(b.from)").font(.caption).foregroundStyle(.secondary)
                    Text("To: \(b.to)").font(.caption).foregroundStyle(.secondary)
                    Text(AppModel.timeString(b.date)).font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text(b.text).font(.body).textSelection(.enabled)
                } else if let e = errorText {
                    Text(e).foregroundStyle(.red)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Message")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if mailbox == "INBOX" {
                    Button {
                        showReply = true
                    } label: {
                        Image(systemName: "arrowshape.turn.up.left")
                    }
                    .disabled(loaded == nil)
                }
                Button(role: .destructive) {
                    deleteThis()
                } label: {
                    if deleting { ProgressView() } else { Image(systemName: "trash") }
                }
                .disabled(deleting)
            }
        }
        .sheet(isPresented: $showReply) {
            ComposeView(to: senderAddress, subject: replySubject, bodyText: replyBody)
        }
        .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .task {
            do {
                loaded = try await model.message(uid: uid, mailbox: mailbox)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func deleteThis() {
        deleting = true
        Task {
            let err = await model.deleteMessage(uid: uid, mailbox: mailbox)
            deleting = false
            if let err = err {
                alertText = err
            } else {
                dismiss()
            }
        }
    }
}

// MARK: - Sent

struct SentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if let err = model.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                    }
                }
                ForEach(model.sent) { item in
                    NavigationLink(value: item.uid) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("To: \(item.to)")
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Spacer()
                                Text(AppModel.timeString(item.date))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.subject)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { _ = await model.deleteMessage(uid: item.uid, mailbox: model.sentMailbox) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                if model.sent.isEmpty && model.sentLoaded && !model.loadingSent {
                    Text("No sent messages.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sent")
            .navigationDestination(for: Int.self) { uid in
                MessageView(uid: uid, mailbox: model.sentMailbox)
            }
            .refreshable {
                await model.loadSent(force: true)
            }
            .overlay {
                if model.loadingSent && model.sent.isEmpty {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.loadSent(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await model.loadSent(force: false)
            }
        }
    }
}

// MARK: - Compose

struct ComposeView: View {
    @EnvironmentObject var model: AppModel

    @State private var to: String
    @State private var subject: String
    @State private var bodyText: String
    @State private var attachments: [MailAttachment] = []
    @State private var pickFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var addingPhotos = false
    @State private var sending = false
    @State private var alertText: String?
    @State private var fontName = "Default"
    @State private var fontSize = 15

    private let maxTotalBytes = 20 * 1024 * 1024
    private let fontNames = ["Default", "Arial", "Georgia", "Times New Roman", "Courier New"]
    private let fontSizes = [12, 14, 15, 18, 22, 28]

    init(to: String = "", subject: String = "", bodyText: String = "") {
        _to = State(initialValue: to)
        _subject = State(initialValue: subject)
        _bodyText = State(initialValue: bodyText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("To") {
                    TextField("name@company.com (separate with commas)", text: $to)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Subject") {
                    TextField("Subject", text: $subject)
                }
                Section("Message") {
                    TextEditor(text: $bodyText)
                        .font(editorFont)
                        .frame(minHeight: 220)
                }
                Section {
                    Picker("Style", selection: $fontName) {
                        ForEach(fontNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Picker("Size", selection: $fontSize) {
                        ForEach(fontSizes, id: \.self) { size in
                            Text("\(size) pt").tag(size)
                        }
                    }
                } header: {
                    Text("Font")
                } footer: {
                    Text("The font style and size apply to the email text. A mail with an attachment is sent as plain text, so it has no font style.")
                }
                Section("Attachments") {
                    ForEach(Array(attachments.enumerated()), id: \.offset) { index, item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.subheadline).lineLimit(1)
                                Text(sizeText(item.data.count)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                if index < attachments.count { attachments.remove(at: index) }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button {
                        pickFiles = true
                    } label: {
                        Label("Add file", systemImage: "paperclip")
                    }
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                        Label("Add photo", systemImage: "photo")
                    }
                    if addingPhotos {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Adding photos…").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button {
                        send()
                    } label: {
                        HStack {
                            if sending { ProgressView() }
                            Text(sending ? "Sending…" : "Send with open tracking")
                        }
                    }
                    .disabled(sending || addingPhotos || to.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("A tiny hidden image is added to the email. When the receiver opens it, the Opens tab and a notification show it. If the receiver's mail app blocks images, the open is not seen.")
                }
            }
            .navigationTitle("Write")
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
            .fileImporter(isPresented: $pickFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    addFiles(urls)
                case .failure(let err):
                    alertText = err.localizedDescription
                }
            }
            .onChange(of: photoItems) { _, items in
                if items.isEmpty { return }
                let picked = items
                photoItems = []
                addPhotos(picked)
            }
            .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    /// Font shown in the Write box while you type.
    private var editorFont: Font {
        let size = CGFloat(fontSize)
        switch fontName {
        case "Arial": return .custom("ArialMT", size: size)
        case "Georgia": return .custom("Georgia", size: size)
        case "Times New Roman": return .custom("TimesNewRomanPSMT", size: size)
        case "Courier New": return .custom("CourierNewPSMT", size: size)
        default: return .system(size: size)
        }
    }

    /// The same font as a small CSS value for the HTML part of the mail.
    private var cssFontFamily: String {
        switch fontName {
        case "Arial": return "Arial,Helvetica,sans-serif"
        case "Georgia": return "Georgia,'Times New Roman',serif"
        case "Times New Roman": return "'Times New Roman',Times,serif"
        case "Courier New": return "'Courier New',Courier,monospace"
        default: return "-apple-system,Helvetica,Arial,sans-serif"
        }
    }

    private func sizeText(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1f MB", Double(n) / 1_000_000) }
        if n >= 1_000 { return "\(n / 1_000) KB" }
        return "\(n) bytes"
    }

    private func addAttachment(_ item: MailAttachment) {
        let total = attachments.reduce(0) { $0 + $1.data.count } + item.data.count
        if total > maxTotalBytes {
            alertText = "Attachments are too big. The total limit is 20 MB."
            return
        }
        attachments.append(item)
    }

    private func addFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? mimeForExtension(url.pathExtension)
                addAttachment(MailAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
            } catch {
                alertText = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    /// A correct MIME type for common files when the system has no type for the extension.
    private func mimeForExtension(_ rawExt: String) -> String {
        switch rawExt.lowercased() {
        case "pdf": return "application/pdf"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        case "txt": return "text/plain"
        case "csv": return "text/csv"
        case "doc": return "application/msword"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xls": return "application/vnd.ms-excel"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "ppt": return "application/vnd.ms-powerpoint"
        case "pptx": return "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case "zip": return "application/zip"
        default: return "application/octet-stream"
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) {
        addingPhotos = true
        Task {
            var loaded: [MailAttachment] = []
            for (i, item) in items.enumerated() {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                    let ext = mime.split(separator: "/").last.map { $0 == "jpeg" ? "jpg" : String($0) } ?? "jpg"
                    loaded.append(MailAttachment(name: "photo-\(i + 1).\(ext)", mimeType: mime, data: data))
                }
            }
            await MainActor.run {
                for item in loaded { addAttachment(item) }
                addingPhotos = false
            }
        }
    }

    private func send() {
        sending = true
        Task {
            let err = await model.send(to: to, subject: subject, body: bodyText, attachments: attachments, fontFamily: cssFontFamily, fontSize: fontSize)
            sending = false
            if let err = err {
                alertText = err
            } else {
                to = ""
                subject = ""
                bodyText = ""
                attachments = []
                fontName = "Default"
                fontSize = 15
                alertText = "Sent. When the receiver opens it, the open appears in the Opens tab and you get a notification."
            }
        }
    }
}

// MARK: - Opens

struct TrackedView: View {
    @EnvironmentObject var model: AppModel
    @State private var path = NavigationPath()
    @State private var alertText: String?
    @State private var opening: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let err = model.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                    }
                }
                if model.tracked.isEmpty {
                    Text("No tracked emails yet. Send one from the Write tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.tracked) { m in
                    Button {
                        open(m)
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(m.subject).font(.subheadline).bold()
                                Text("To: \(m.to)").font(.caption).foregroundStyle(.secondary)
                                Text("Sent \(AppModel.timeString(m.date))").font(.caption).foregroundStyle(.secondary)
                                if let last = m.opens.last {
                                    Label(
                                        "Opened \(m.opens.count) time\(m.opens.count == 1 ? "" : "s") — last \(AppModel.timeString(last.date))",
                                        systemImage: "checkmark.circle.fill"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                } else {
                                    Label("Not opened yet", systemImage: "circle")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if opening == m.id {
                                ProgressView()
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(opening != nil)
                }
            }
            .navigationTitle("Opens")
            .navigationDestination(for: MailTarget.self) { t in
                MessageView(uid: t.uid, mailbox: t.mailbox)
            }
            .refreshable {
                await model.refreshTracker()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refreshTracker() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await model.refreshTracker()
            }
            .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func open(_ m: TrackedMail) {
        opening = m.id
        Task {
            let target = await model.findSentMessage(for: m)
            opening = nil
            if let t = target {
                path.append(t)
            } else {
                alertText = "The sent copy of this email was not found in the Sent folder."
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var trackerURL = ""
    @State private var note: String?
    @State private var pushTopicField = ""
    @State private var pushNote: String?
    @State private var savingPush = false
    @State private var confirmSignOut = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    private func savePushTopic() {
        savingPush = true
        pushNote = nil
        let topic = pushTopicField
        Task {
            let err = await model.updatePushTopic(topic)
            savingPush = false
            pushNote = err ?? "Saved. Subscribe to this topic in the ntfy app."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let acc = model.account {
                    Section("Account") {
                        LabeledContent("Email", value: acc.email)
                        LabeledContent("IMAP", value: "\(acc.imapHost):\(acc.imapPort)")
                        LabeledContent("SMTP", value: "\(acc.smtpHost):\(acc.smtpPort)\(acc.smtpStartTLS ? " STARTTLS" : "")")
                    }
                }
                Section {
                    TextField("Tracker address", text: $trackerURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Save tracker address") {
                        model.updateTrackerURL(trackerURL)
                        note = "Saved."
                        Task { await model.refreshTracker() }
                    }
                } header: {
                    Text("Open tracker")
                } footer: {
                    Text("The Cloudflare Worker that records opens. Only change this if you deploy your own copy.")
                }
                Section {
                    TextField("Push topic", text: $pushTopicField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        savePushTopic()
                    } label: {
                        HStack {
                            if savingPush { ProgressView() }
                            Text("Save push topic")
                        }
                    }
                    .disabled(savingPush || pushTopicField.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let p = pushNote {
                        Text(p).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Alerts when the app is closed")
                } footer: {
                    Text("iOS does not let MailTrack check mail while it is closed. Install the free ntfy app (ntfy.sh), subscribe to a topic there, and type the same topic here. The tracker will push a notification to that topic as soon as a sent mail is opened, even when MailTrack is closed. Use a hard-to-guess topic name so nobody else can subscribe to it.")
                }
                Section {
                    Button("Refresh opens now") {
                        Task { await model.refreshTracker() }
                    }
                    Button("Sign out", role: .destructive) {
                        confirmSignOut = true
                    }
                }
                if let n = note {
                    Section {
                        Text(n).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    NavigationLink("Sign-in server log") {
                        SignInLogView()
                    }
                    Text("Notifications are checked while the app is open, when you come back to it, and about every 15 minutes in the background when iOS allows it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
            .onAppear {
                trackerURL = model.account?.trackerURL ?? TrackerClient.defaultBase
                pushTopicField = model.pushTopic
            }
            .confirmationDialog("Sign out of MailTrack?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    model.signOut()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
