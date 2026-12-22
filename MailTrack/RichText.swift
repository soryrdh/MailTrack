import SwiftUI
import UIKit

/// The fonts the Write screen offers. `css` is the value used in the HTML mail.
enum MailFont: String, CaseIterable {
    case system = "Default"
    case arial = "Arial"
    case georgia = "Georgia"
    case times = "Times New Roman"
    case courier = "Courier New"

    var css: String {
        switch self {
        case .system: return "-apple-system,Helvetica,Arial,sans-serif"
        case .arial: return "Arial,Helvetica,sans-serif"
        case .georgia: return "Georgia,'Times New Roman',serif"
        case .times: return "'Times New Roman',Times,serif"
        case .courier: return "'Courier New',Courier,monospace"
        }
    }

    func uiFont(size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        let ps: String?
        switch self {
        case .system:
            ps = nil
        case .arial:
            ps = bold && italic ? "Arial-BoldItalicMT" : bold ? "Arial-BoldMT" : italic ? "Arial-ItalicMT" : "ArialMT"
        case .georgia:
            ps = bold && italic ? "Georgia-BoldItalic" : bold ? "Georgia-Bold" : italic ? "Georgia-Italic" : "Georgia"
        case .times:
            ps = bold && italic ? "TimesNewRomanPS-BoldItalicMT" : bold ? "TimesNewRomanPS-BoldMT" : italic ? "TimesNewRomanPS-ItalicMT" : "TimesNewRomanPSMT"
        case .courier:
            ps = bold && italic ? "CourierNewPS-BoldItalicMT" : bold ? "CourierNewPS-BoldMT" : italic ? "CourierNewPS-ItalicMT" : "CourierNewPSMT"
        }
        if let name = ps, let f = UIFont(name: name, size: size) { return f }
        // Default font, or a named font missing on this device: system font with the same traits.
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        if italic {
            let d = base.fontDescriptor.withSymbolicTraits(.traitItalic) ?? base.fontDescriptor
            return UIFont(descriptor: d, size: size)
        }
        return base
    }

    static func from(uiFont: UIFont) -> MailFont {
        let n = uiFont.fontName.lowercased()
        if n.hasPrefix("arial") { return .arial }
        if n.hasPrefix("georgia") { return .georgia }
        if n.hasPrefix("timesnewroman") { return .times }
        if n.hasPrefix("couriernew") { return .courier }
        return .system
    }

    static func isBold(_ f: UIFont) -> Bool {
        f.fontDescriptor.symbolicTraits.contains(.traitBold) || f.fontName.lowercased().contains("bold")
    }

    static func isItalic(_ f: UIFont) -> Bool {
        let n = f.fontName.lowercased()
        return f.fontDescriptor.symbolicTraits.contains(.traitItalic) || n.contains("italic") || n.contains("oblique")
    }
}

/// Holds the rich text of the Write box. The font choices apply to the words
/// the user highlighted (selected range) only. With no highlighted words they
/// apply to the next words the user types.
final class RichTextModel: ObservableObject {
    @Published var family: MailFont = .system
    @Published var size: Int = 15
    @Published var bold = false
    @Published var italic = false

    let sizes = [12, 14, 15, 18, 22, 28]

    weak var textView: UITextView?
    let initialText: NSAttributedString

    /// The text colour is written into the attributes: a UITextView shows
    /// attributed text without a colour as black, which is invisible in dark mode.
    static let textColor = UIColor.label

    init(text: String) {
        let f = MailFont.system.uiFont(size: 15, bold: false, italic: false)
        initialText = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: RichTextModel.textColor])
    }

    var plainText: String {
        textView?.text ?? initialText.string
    }

    /// The body as simple HTML: spans carry only font family, size, bold and italic.
    var htmlBody: String {
        guard let tv = textView else { return "" }
        return RichTextModel.html(from: tv.attributedText)
    }

    /// Clears the box and resets the font controls after a send.
    func reset() {
        let f = MailFont.system.uiFont(size: 15, bold: false, italic: false)
        family = .system
        size = 15
        bold = false
        italic = false
        guard let tv = textView else { return }
        tv.typingAttributes = [.font: f, .foregroundColor: RichTextModel.textColor]
        tv.attributedText = NSAttributedString(string: "", attributes: [.font: f, .foregroundColor: RichTextModel.textColor])
        tv.selectedRange = NSRange(location: 0, length: 0)
    }

    // MARK: Font changes on the highlighted words

    func applyFamily(_ f: MailFont) {
        family = f
        restyle(familyOverride: f)
    }

    func applySize(_ pt: Int) {
        size = pt
        restyle(sizeOverride: CGFloat(pt))
    }

    func applyBold(_ on: Bool) {
        bold = on
        restyle(boldOverride: on)
    }

    func applyItalic(_ on: Bool) {
        italic = on
        restyle(italicOverride: on)
    }

    private func styleFont(_ current: UIFont?, familyOverride: MailFont? = nil, sizeOverride: CGFloat? = nil, boldOverride: Bool? = nil, italicOverride: Bool? = nil) -> UIFont {
        let fam = familyOverride ?? current.map { MailFont.from(uiFont: $0) } ?? family
        let sz = sizeOverride ?? current?.pointSize ?? CGFloat(size)
        let b = boldOverride ?? (current.map { MailFont.isBold($0) } ?? bold)
        let i = italicOverride ?? (current.map { MailFont.isItalic($0) } ?? italic)
        return fam.uiFont(size: sz, bold: b, italic: i)
    }

    private func restyle(familyOverride: MailFont? = nil, sizeOverride: CGFloat? = nil, boldOverride: Bool? = nil, italicOverride: Bool? = nil) {
        guard let tv = textView else { return }
        let range = tv.selectedRange
        let storage = tv.textStorage
        if range.length > 0, NSMaxRange(range) <= storage.length {
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: range, options: []) { value, runRange, _ in
                let current = value as? UIFont
                let newFont = self.styleFont(current, familyOverride: familyOverride, sizeOverride: sizeOverride, boldOverride: boldOverride, italicOverride: italicOverride)
                storage.addAttribute(.font, value: newFont, range: runRange)
            }
            storage.endEditing()
            tv.selectedRange = range
        }
        // Typing attributes match the choice, so the next typed words use it too.
        var attrs = tv.typingAttributes
        attrs[.font] = styleFont(attrs[.font] as? UIFont, familyOverride: familyOverride, sizeOverride: sizeOverride, boldOverride: boldOverride, italicOverride: italicOverride)
        tv.typingAttributes = attrs
        syncFromSelection()
    }

    /// Reads the font of the highlighted words (or of the typing attributes) into the controls.
    func syncFromSelection() {
        guard let tv = textView else { return }
        let range = tv.selectedRange
        let font: UIFont?
        if range.length > 0, NSMaxRange(range) <= tv.textStorage.length {
            font = tv.textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
        } else {
            font = tv.typingAttributes[.font] as? UIFont
        }
        guard let f = font else { return }
        let fam = MailFont.from(uiFont: f)
        let pt = min(48, max(10, Int(f.pointSize.rounded())))
        let b = MailFont.isBold(f)
        let i = MailFont.isItalic(f)
        if family != fam { family = fam }
        if size != pt { size = pt }
        if bold != b { bold = b }
        if italic != i { italic = i }
    }

    // MARK: HTML

    static func html(from attr: NSAttributedString) -> String {
        guard attr.length > 0 else { return "" }
        let ns = attr.string as NSString
        var out = ""
        attr.enumerateAttributes(in: NSRange(location: 0, length: attr.length), options: []) { attrs, range, _ in
            let text = ns.substring(with: range)
            let font = attrs[.font] as? UIFont
            let fam = font.map { MailFont.from(uiFont: $0) } ?? .system
            let pt = min(48, max(10, Int((font?.pointSize ?? 15).rounded())))
            let b = font.map { MailFont.isBold($0) } ?? false
            let i = font.map { MailFont.isItalic($0) } ?? false
            let escaped = MIME.escapeHTML(text)
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\n", with: "<br>\n")
            if fam == .system && pt == 15 && !b && !i {
                out += escaped
            } else {
                var style = "font-family:\(fam.css);font-size:\(pt)px"
                if b { style += ";font-weight:bold" }
                if i { style += ";font-style:italic" }
                out += "<span style=\"\(style)\">\(escaped)</span>"
            }
        }
        return out
    }
}

/// The Write box: a UITextView that shows and keeps per-word font attributes.
struct RichTextEditor: UIViewRepresentable {
    @ObservedObject var model: RichTextModel
    /// Actions for the bar above the keyboard. A UIKit text view gets its own
    /// input accessory view: SwiftUI's keyboard toolbar does not attach to it.
    var onFont: () -> Void = {}
    var onAttach: () -> Void = {}
    var onDone: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.textColor = RichTextModel.textColor
        tv.attributedText = model.initialText
        let f = MailFont.system.uiFont(size: 15, bold: false, italic: false)
        tv.typingAttributes = [.font: f, .foregroundColor: RichTextModel.textColor]
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsEditingTextAttributes = true
        tv.backgroundColor = .clear
        tv.keyboardAppearance = .default
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        tv.autocapitalizationType = .sentences
        context.coordinator.onFont = onFont
        context.coordinator.onAttach = onAttach
        context.coordinator.onDone = onDone
        tv.inputAccessoryView = context.coordinator.makeBar()
        model.textView = tv
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if model.textView !== uiView { model.textView = uiView }
        context.coordinator.onFont = onFont
        context.coordinator.onAttach = onAttach
        context.coordinator.onDone = onDone
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let model: RichTextModel
        var onFont: () -> Void = {}
        var onAttach: () -> Void = {}
        var onDone: () -> Void = {}

        init(model: RichTextModel) { self.model = model }

        /// Same as the Apple Mail bar: Aa, paperclip, then Done on the right.
        func makeBar() -> UIToolbar {
            let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
            let aa = UIBarButtonItem(title: "Aa", style: .plain, target: self, action: #selector(tapFont))
            aa.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 19, weight: .medium)], for: .normal)
            let clip = UIBarButtonItem(image: UIImage(systemName: "paperclip"), style: .plain, target: self, action: #selector(tapAttach))
            let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
            let done = UIBarButtonItem(title: "Done", style: .plain, target: self, action: #selector(tapDone))
            bar.items = [aa, clip, flex, done]
            bar.autoresizingMask = [.flexibleWidth]
            bar.sizeToFit()
            return bar
        }

        @objc func tapFont() { onFont() }
        @objc func tapAttach() { onAttach() }
        @objc func tapDone() { onDone() }

        func textViewDidChangeSelection(_ textView: UITextView) {
            model.syncFromSelection()
        }

        func textViewDidChange(_ textView: UITextView) {
            model.syncFromSelection()
        }
    }
}
