import SwiftUI
import UIKit
import QuickLook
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
        // No blank lines at the top: the reply starts with the quote line.
        return "On \(AppModel.timeString(b.date)), \(b.from) wrote:\n\(quoted)"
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
                    let serverBroken = b.attachments.isEmpty || b.attachments.contains { $0.data.isEmpty }
                    let files = mailbox == "INBOX" ? b.attachments : model.fixedAttachments(for: b)
                    if !files.isEmpty {
                        Divider()
                        Text("Attachments (\(files.count))").font(.headline)
                        if mailbox != "INBOX" && serverBroken && !files.contains(where: { $0.data.isEmpty }) {
                            Text("Saved on this phone when the mail was sent.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        AttachmentListView(attachments: files)
                    }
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
            ComposeView(to: senderAddress, subject: replySubject, bodyText: replyBody, showClose: true)
                .id(uid)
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
    @Environment(\.dismiss) private var dismiss

    @State private var to: String
    @State private var subject: String
    @StateObject private var rich: RichTextModel
    @State private var attachments: [MailAttachment] = []
    @State private var pickFiles = false
    @State private var sending = false
    @State private var alertText: String?
    @FocusState private var toFocused: Bool

    /// True when this screen is a reply sheet: the X closes the sheet.
    /// On the Write tab the X clears the draft instead.
    private let showClose: Bool

    private let maxTotalBytes = 20 * 1024 * 1024

    init(to: String = "", subject: String = "", bodyText: String = "", showClose: Bool = false) {
        _to = State(initialValue: to)
        _subject = State(initialValue: subject)
        _rich = StateObject(wrappedValue: RichTextModel(text: bodyText))
        self.showClose = showClose
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Top bar: X on the left, blue send button with an up arrow on the right.
                    HStack {
                        Button {
                            closeCompose()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(Color(.secondarySystemFill)))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button {
                            send()
                        } label: {
                            ZStack {
                                Circle().fill(canSend ? Color.blue : Color.blue.opacity(0.4))
                                if sending {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                    }
                    .padding(.top, 4)

                    // Subject is the big title, like Apple Mail.
                    TextField("Subject", text: $subject)
                        .font(.largeTitle.bold())
                        .lineLimit(2)

                    Divider()

                    // To line, with the saved addresses dropping down under it.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("To:")
                            .foregroundStyle(.secondary)
                        TextField("Name or email", text: $to)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($toFocused)
                    }
                    .font(.subheadline)
                    let picks = recipientSuggestions
                    if !picks.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(picks, id: \.self) { addr in
                                Button {
                                    pickRecipient(addr)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .foregroundStyle(.secondary)
                                        Text(addr).lineLimit(1)
                                        Spacer()
                                    }
                                    .font(.subheadline)
                                    .padding(.vertical, 9)
                                    .padding(.horizontal, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if addr != picks.last { Divider().padding(.leading, 10) }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                    }

                    Divider()

                    Text("From: \(model.account?.email ?? "")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Divider()

                    RichTextEditor(
                        model: rich,
                        onFamily: { rich.applyFamily($0) },
                        onSize: { rich.applySize($0) },
                        onBold: { rich.applyBold(!rich.bold) },
                        onItalic: { rich.applyItalic(!rich.italic) },
                        onAttach: { pickFiles = true },
                        onDone: { dismissKeyboard() }
                    )
                    .frame(minHeight: editorHeight(geo.size.height), alignment: .topLeading)

                    if !attachments.isEmpty {
                        ForEach(Array(attachments.enumerated()), id: \.offset) { index, item in
                            HStack {
                                Image(systemName: "paperclip").foregroundStyle(.secondary)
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
                    }

                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.immediately)
            .toolbar(.hidden, for: .navigationBar)
            }
            // Bar above the keyboard for the To and Subject fields. The message
            // body has its own bar with all the font controls and the paperclip.
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Button {
                        pickFiles = true
                    } label: {
                        Image(systemName: "paperclip")
                    }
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
            .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    /// Height of the message box: it runs from under the To/From lines down to
    /// the tab bar, and moves up to sit just above the keyboard bar when the
    /// keyboard is open (the screen height shrinks by the keyboard then).
    private func editorHeight(_ available: CGFloat) -> CGFloat {
        max(120, available - 230)
    }

    /// Send is allowed when there is at least one recipient and no send is running.
    private var canSend: Bool {
        !sending && !to.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// X: close the reply sheet, or clear the draft on the Write tab.
    private func closeCompose() {
        if showClose {
            dismiss()
        } else {
            to = ""
            subject = ""
            rich.reset()
            attachments = []
            dismissKeyboard()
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
            // Copy the file through a file coordinator first. A file from iCloud
            // Drive or another app may not be downloaded yet; a plain read can
            // return 0 bytes and the mail would carry an empty attachment.
            var read: Data?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { open in
                read = try? Data(contentsOf: open, options: .alwaysMapped)
            }
            guard let data = read, !data.isEmpty else {
                let why = coordError?.localizedDescription ?? "the file is empty or not downloaded yet"
                alertText = "Could not add \(url.lastPathComponent): \(why). Open the file once in the Files app, then pick it again."
                continue
            }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? mimeForExtension(url.pathExtension)
            addAttachment(MailAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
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

    /// The part of the To field after the last comma (what the user is typing now).
    private var toFragment: String {
        let parts = to.split(separator: ",", omittingEmptySubsequences: false)
        return (parts.last.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Sent-to addresses that match the typed part: those that start with it first,
    /// then those that contain it. With an empty part, show the newest ones.
    private var recipientSuggestions: [String] {
        guard toFocused else { return [] }
        let frag = toFragment.lowercased()
        let all = model.recipients
        if frag.isEmpty {
            return Array(all.prefix(5))
        }
        if all.contains(where: { $0.lowercased() == frag }) {
            // That exact address is already typed: no list needed.
            return []
        }
        let starts = all.filter { $0.lowercased().hasPrefix(frag) }
        let rest = all.filter { !$0.lowercased().hasPrefix(frag) && $0.lowercased().contains(frag) }
        return Array((starts + rest).prefix(6))
    }

    /// Puts the picked address in place of the typed part, ready for the next one.
    private func pickRecipient(_ addr: String) {
        var parts = to.split(separator: ",", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        if parts.isEmpty { parts = [addr] }
        else { parts[parts.count - 1] = addr }
        to = parts.filter { !$0.isEmpty }.joined(separator: ", ") + ", "
    }

    private func send() {
        sending = true
        Task {
            let err = await model.send(to: to, subject: subject, body: rich.plainText, bodyHTML: rich.htmlBody, attachments: attachments)
            sending = false
            if let err = err {
                alertText = err
            } else {
                to = ""
                subject = ""
                rich.reset()
                attachments = []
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
    @State private var localMail: LocalSentMail?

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
            .sheet(item: $localMail) { item in
                LocalSentView(mail: item)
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
            } else if let raw = model.localSentCopy(for: m) {
                // The Sent folder copy is not there: show the copy this phone saved.
                let body = MIME.parse(Data(raw.utf8))
                var atts = body.attachments
                if atts.isEmpty || atts.contains(where: { $0.data.isEmpty }) {
                    let saved = AppModel.savedSentAttachments(id: m.id)
                    if !saved.isEmpty { atts = saved }
                }
                localMail = LocalSentMail(
                    id: m.id,
                    subject: body.subject,
                    to: body.to.isEmpty ? m.to : body.to,
                    date: m.date,
                    text: body.text,
                    attachments: atts
                )
            } else {
                alertText = "The sent copy of this email was not found. It was sent from an older version of the app or from another device."
            }
        }
    }
}

/// A sent mail shown from the copy on this phone, when the Sent folder copy is missing.
struct LocalSentMail: Identifiable {
    let id: String
    let subject: String
    let to: String
    let date: Date
    let text: String
    let attachments: [MailAttachment]
}

struct LocalSentView: View {
    @Environment(\.dismiss) private var dismiss
    let mail: LocalSentMail

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(mail.subject).font(.title3).bold()
                    Text("To: \(mail.to)").font(.caption).foregroundStyle(.secondary)
                    Text(AppModel.timeString(mail.date)).font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Text(mail.text).font(.body).textSelection(.enabled)
                    if !mail.attachments.isEmpty {
                        Divider()
                        Text("Attachments (\(mail.attachments.count))").font(.headline)
                        AttachmentListView(attachments: mail.attachments)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Sent mail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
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

// MARK: - Attachments (view with Quick Look, save or share)

/// A file picked for the share sheet (Save to Files, AirDrop, Mail, ...).
struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// The system share sheet: saves the file to Files (download), AirDrop, and so on.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Rows for the attachments of a mail: tap the row (or the eye) to view the file
/// in Quick Look, tap the share icon to save it to Files or send it on.
struct AttachmentListView: View {
    let attachments: [MailAttachment]
    @State private var previewURL: URL?
    @State private var shareItem: ShareItem?
    @State private var shareFolder: URL?
    @State private var alertText: String?

    var body: some View {
        ForEach(Array(attachments.enumerated()), id: \.offset) { _, item in
            HStack(spacing: 8) {
                Button {
                    openAttachment(item)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "paperclip")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline).lineLimit(2)
                            Text(item.data.isEmpty ? "0 bytes (the file is empty)" : attachmentSize(item.data.count))
                                .font(.caption)
                                .foregroundStyle(item.data.isEmpty ? Color.red : Color.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    shareAttachment(item)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save or share \(item.name)")
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
            }
        }
        .quickLookPreview($previewURL)
        .sheet(item: $shareItem, onDismiss: {
            if let folder = shareFolder {
                try? FileManager.default.removeItem(at: folder)
            }
            shareFolder = nil
        }) { item in
            ActivityView(items: [item.url])
        }
        .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
            Button("OK", role: .cancel) {}
        }
        // Quick Look sets previewURL to nil when the user closes it. Only then
        // delete the temp file: the view can disappear while the preview is
        // still on screen, and a file removed at that moment shows empty.
        .onChange(of: previewURL) { old, new in
            if new == nil, let u = old {
                try? FileManager.default.removeItem(at: u.deletingLastPathComponent())
            }
        }
    }

    private func attachmentSize(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1f MB", Double(n) / 1_000_000) }
        if n >= 1_000 { return "\(n / 1_000) KB" }
        return "\(n) bytes"
    }

    /// Writes the attachment to its own temp folder so Quick Look and the share
    /// sheet get a real file on disk.
    private func tempFile(for item: MailAttachment) -> URL? {
        let name = AppModel.safeFileName(item.name, fallback: "attachment")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtpreview-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try item.data.write(to: url, options: .atomic)
            return url
        } catch {
            alertText = "Could not open \(item.name): \(error.localizedDescription)"
            return nil
        }
    }

    private func openAttachment(_ item: MailAttachment) {
        guard let url = tempFile(for: item) else { return }
        if let old = previewURL {
            try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
        }
        previewURL = url
    }

    private func shareAttachment(_ item: MailAttachment) {
        guard let url = tempFile(for: item) else { return }
        if let old = shareFolder {
            try? FileManager.default.removeItem(at: old)
        }
        shareFolder = url.deletingLastPathComponent()
        shareItem = ShareItem(url: url)
    }
}
