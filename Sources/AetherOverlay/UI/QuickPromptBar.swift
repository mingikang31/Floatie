import SwiftUI
import AppKit
import Combine

// MARK: - Model

/// State and actions for the Spotlight-style prompt bar. Persisted: visibility (default hidden) and
/// position (default bottom).
@MainActor
final class QuickPromptModel: ObservableObject {
    typealias Position = PromptBarPosition

    static let failureMessage = "Couldn't find chat box — prompt copied to clipboard"

    private let settings: AppSettings
    private var settingsObservers: Set<AnyCancellable> = []

    /// Persisted through `AppSettings` (same UserDefaults keys as before).
    var isVisible: Bool {
        get { settings.promptBarVisible }
        set { settings.promptBarVisible = newValue }
    }
    var position: Position {
        get { settings.promptBarPosition }
        set { settings.promptBarPosition = newValue }
    }
    @Published var text = ""
    @Published var message: String?
    @Published private(set) var isBusy = false
    /// Incremented to ask the text view to take keyboard focus.
    @Published private(set) var focusToken = 0

    private let manager: ProviderWebManager
    /// Called after a successful send, and on Esc with an empty field, to hand focus back to the page.
    var onReturnFocusToWeb: (@MainActor () -> Void)?

    init(manager: ProviderWebManager, settings: AppSettings = .shared) {
        self.manager = manager
        self.settings = settings
        settings.$promptBarVisible.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &settingsObservers)
        settings.$promptBarPosition.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &settingsObservers)
    }

    func requestFocus() { focusToken += 1 }

    /// Injects the text into the active provider (works while the page is still warming up: the injector
    /// waits for the load and polls for the composer). Clears on success; on failure the text is kept in
    /// the field, copied to the pasteboard, and a message is shown.
    func submit() {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isBusy else { return }
        isBusy = true
        message = nil
        Task { @MainActor in
            let result = await manager.inject(prompt)
            isBusy = false
            switch result {
            case .success:
                if text.trimmingCharacters(in: .whitespacesAndNewlines) == prompt { text = "" }
                onReturnFocusToWeb?()
            case .failure(let reason):
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(prompt, forType: .string)
                if reason.hasPrefix("Sign in to") {
                    message = "\(reason) — prompt copied to clipboard"
                } else if reason == "submit-unknown" {
                    message = "Couldn't confirm the prompt was sent — check the chat box (prompt copied to clipboard)"
                } else {
                    message = Self.failureMessage
                }
            }
        }
    }

    /// Esc inside the bar. Returns true when it consumed the key (first press clears; second hands focus
    /// back to the page; a further Esc then dismisses the overlay through the normal path).
    func handleEscape() -> Bool {
        if !text.isEmpty || message != nil {
            text = ""
            message = nil
            return true
        }
        onReturnFocusToWeb?()
        return true
    }
}

// MARK: - View

struct QuickPromptBar: View {
    @ObservedObject var model: QuickPromptModel
    @ObservedObject var manager: ProviderWebManager
    @State private var fieldHeight: CGFloat = 26

    private var placeholder: String { "Ask \(manager.activeProvider?.name ?? "AI")…" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let message = model.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            HStack(alignment: .bottom, spacing: 6) {
                PromptTextField(
                    text: $model.text,
                    height: $fieldHeight,
                    placeholder: placeholder,
                    focusToken: model.focusToken,
                    onSubmit: { model.submit() },
                    onEscape: { model.handleEscape() }
                )
                .frame(height: fieldHeight)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07))
                )
                if model.isBusy {
                    ProgressView().controlSize(.small).frame(width: 24, height: 24)
                } else {
                    Button { model.submit() } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 20))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Send (Return)")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .onChange(of: model.text) { _, _ in
            if model.message != nil { model.message = nil }
        }
    }
}

// MARK: - AppKit text field (Return submits, Shift/Option+Return newline, Esc callback, placeholder)

final class PromptTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onEscape: (() -> Bool)?
    var onMovedToWindow: (() -> Void)?
    var placeholder = "" { didSet { needsDisplay = true } }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            switch event.keyCode {
            case 36, 76:   // Return / keypad Enter
                if event.modifierFlags.intersection([.shift, .option]).isEmpty {
                    onSubmit?()
                } else {
                    insertNewlineIgnoringFieldEditor(nil)
                }
                return
            case 53:       // Esc
                if onEscape?() == true { return }
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onMovedToWindow?() }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        let x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0)
        (placeholder as NSString).draw(at: NSPoint(x: x, y: textContainerInset.height), withAttributes: attrs)
    }
}

struct PromptTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let placeholder: String
    let focusToken: Int
    let onSubmit: () -> Void
    let onEscape: () -> Bool

    private static let minHeight: CGFloat = 26
    private static let maxHeight: CGFloat = 112

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // The wrapped height depends on the width: recompute whenever the width changes (panel resize,
        // first real layout).
        scroll.postsFrameChangedNotifications = true
        context.coordinator.frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: scroll, queue: .main
        ) { [weak coordinator = context.coordinator] _ in
            MainActor.assumeIsolated { coordinator?.updateHeight() }
        }

        // TextKit 1 on purpose: layoutManager.usedRect gives the content height for auto-sizing.
        let tv = PromptTextView(usingTextLayoutManager: false)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: Self.minHeight)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width: 4, height: 5)
        tv.font = .systemFont(ofSize: 13)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.delegate = context.coordinator
        tv.string = text
        tv.placeholder = placeholder
        tv.onSubmit = { [weak coordinator = context.coordinator] in coordinator?.parent.onSubmit() }
        tv.onEscape = { [weak coordinator = context.coordinator] in coordinator?.parent.onEscape() ?? false }
        tv.onMovedToWindow = { [weak coordinator = context.coordinator, weak tv] in
            if let coordinator, let tv { coordinator.applyFocusIfNeeded(tv) }
        }
        scroll.documentView = tv
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.textView else { return }
        tv.placeholder = placeholder
        if tv.string != text {
            tv.string = text
            tv.needsDisplay = true
        }
        DispatchQueue.main.async { [weak c, weak tv] in
            guard let c, let tv else { return }
            c.updateHeight()
            c.applyFocusIfNeeded(tv)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptTextField
        weak var textView: PromptTextView?
        private var handledToken = 0
        nonisolated(unsafe) var frameObserver: NSObjectProtocol?

        init(_ parent: PromptTextField) { self.parent = parent }

        deinit {
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string { parent.text = tv.string }
            updateHeight()
        }

        func updateHeight() {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            // Before the first real layout the width is 0 and every character would wrap onto its own line.
            guard tv.bounds.width > 20 else { return }
            lm.ensureLayout(for: tc)
            let content = lm.usedRect(for: tc).height + tv.textContainerInset.height * 2
            let h = min(max(content.rounded(.up), PromptTextField.minHeight), PromptTextField.maxHeight)
            if abs(parent.height - h) > 0.5 { parent.height = h }
        }

        func applyFocusIfNeeded(_ tv: NSTextView) {
            guard parent.focusToken != handledToken, let window = tv.window else { return }
            handledToken = parent.focusToken
            window.makeFirstResponder(tv)
        }
    }
}
