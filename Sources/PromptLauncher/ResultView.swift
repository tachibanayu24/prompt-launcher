import AppKit
import SwiftUI

/// What the panel can ask the app to do.
struct PanelActions {
    var replace: () -> Void = {}
    /// Sends the question that was typed.
    var submit: () -> Void = {}
    var useModel: (String) -> Void = { _ in }
    /// Lets the user pick a part of the screen to go with the question.
    var capture: () -> Void = {}
    var copy: () -> Void = {}
    var retry: () -> Void = {}
    var openSettings: () -> Void = {}
    var close: () -> Void = {}
}

/// The panel's content: which command ran, its result as it streams in, and what the keys do.
struct ResultView: View {
    @ObservedObject var session: RunSession
    @ObservedObject var prefs = Preferences.shared
    var actions: PanelActions
    /// Tallest the text may grow before it scrolls.
    var maxTextHeight: CGFloat
    var onHeight: (CGFloat) -> Void

    @State private var textHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            content
            footer
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 8) {
            title.overlay(DragHandle())
            if !session.model.isEmpty {
                ModelMenu(model: session.model, onSelect: actions.useModel)
            }
        }
        .padding(.trailing, 16)
        .frame(height: 40)
    }

    private var title: some View {
        HStack(spacing: 8) {
            Image(systemName: "character.cursor.ibeam")
                .foregroundStyle(.secondary)
            Text(session.command?.name ?? "Prompt Launcher")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer()
            if session.phase == .running {
                ProgressView().controlSize(.small)
            }
            if let stats = session.stats, session.phase == .done {
                Text(stats.label)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .padding(.leading, 16)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .asking:
            QuestionView(session: session, placeholder: "Ask anything", source: session.source, fontSize: prefs.textSize, onCapture: actions.capture)
                .padding(.vertical, 2)
        case .failed(let failure):
            FailureView(failure: failure, actions: actions)
        default:
            if !session.sentImages.isEmpty {
                Thumbnails(images: session.sentImages)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
            // Until the first words arrive the selected text (or the question, without one) stands in, dimmed:
            // the panel opens at its size.
            // In a conversation the question itself is there already.
            let waiting = session.phase == .running && session.output.isEmpty && session.history.isEmpty
            let standIn = session.source.isEmpty ? session.command?.prompt ?? "" : session.source
            let text = waiting ? standIn : session.output
            // The stand-in is shown as it is: only an answer is rendered.
            let shape: TextShape = waiting ? (TextShape.isPreformatted(text) ? .preformatted : .plain) : TextShape(of: text)
            ResultText(content: .init(history: session.history, question: session.command?.prompt ?? "", text: text, shape: shape,
                                      fontSize: prefs.textSize, dimmed: waiting), height: $textHeight)
                .frame(height: min(max(textHeight, 22), maxTextHeight))
                .padding(.vertical, 12)
            if session.takesQuestion {
                Divider().opacity(0.6)
                QuestionView(session: session, placeholder: "Ask a follow-up", source: "", fontSize: prefs.textSize - 2, onCapture: actions.capture)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if session.phase == .asking || (session.takesQuestion && !session.question.isBlank) {
            Divider().opacity(0.6)
            HStack {
                Spacer()
                KeyHint(keys: "↵", label: "Ask", action: actions.submit)
            }
            .disabled(session.question.isBlank)
            .opacity(session.question.isBlank ? 0.45 : 1)
            .padding(.horizontal, 14)
            .frame(height: 34)
        } else if session.phase == .running || session.phase == .done {
            Divider().opacity(0.6)
            HStack(spacing: 14) {
                Spacer()
                KeyHint(keys: "⌘R", label: "Retry", action: actions.retry)
                KeyHint(keys: "⌘C", label: "Copy", action: actions.copy)
                KeyHint(keys: "↵", label: session.source.isEmpty ? "Insert" : "Replace", action: actions.replace)
            }
            .disabled(!session.hasResult)
            .opacity(session.hasResult ? 1 : 0.45)
            .padding(.horizontal, 14)
            .frame(height: 34)
        }
    }
}

/// Where a question is typed, above the selected text it is about.
private struct QuestionView: View {
    @ObservedObject var session: RunSession
    var placeholder: String
    var source: String
    var fontSize: CGFloat
    var onCapture: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                field
                Button(action: onCapture) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Attach a screenshot")
                .accessibilityLabel("Attach a screenshot")
            }
            if !session.images.isEmpty {
                Thumbnails(images: session.images, onRemove: session.remove)
            }
            if !source.isEmpty {
                Text(source.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: max(11, fontSize - 2)))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var field: some View {
        TextField(placeholder, text: $session.question, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: fontSize + 2))
            .lineLimit(1...8)
            .focused($isFocused)
            .onAppear { isFocused = true }
            // The field appears before the panel is shown, and a focus asked for in a hidden window is lost:
            // ask again once the panel has the keyboard.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
                // Not when it has the focus already: taking it anew selects what is typed, and the next key replaces it.
                guard let panel = notification.object as? LauncherPanel,
                      (panel.firstResponder as? NSTextView)?.isEditable != true else { return }
                isFocused = false
                DispatchQueue.main.async { isFocused = true }
            }
    }
}

/// The pictures of a question, small; removable while it is being typed.
private struct Thumbnails: View {
    var images: [AttachedImage]
    var onRemove: ((AttachedImage) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            ForEach(images) { image in
                Image(nsImage: image.thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 160, maxHeight: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.quaternary))
                    .overlay(alignment: .topTrailing) {
                        if let onRemove {
                            Button { onRemove(image) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.7))
                            }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .accessibilityLabel("Remove")
                            .offset(x: 5, y: -5)
                        }
                    }
            }
        }
    }
}

/// The model in use; click it to switch.
private struct ModelMenu: View {
    var model: String
    var onSelect: (String) -> Void

    var body: some View {
        Menu {
            Picker("Model", selection: Binding(get: { model }, set: onSelect)) {
                ForEach(ModelCatalog.choices(current: model), id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text("\(model) \(Image(systemName: "chevron.up.chevron.down"))")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// A key and what it does; also clickable.
private struct KeyHint: View {
    var keys: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text(keys)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct FailureView: View {
    var failure: RunSession.Failure
    var actions: PanelActions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 13))
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            switch failure {
            case .missingKey:
                Button("Open Settings", action: actions.openSettings)
            case .needsAccessibility:
                Button("Open Accessibility Settings") {
                    Selection.openAccessibilitySettings()
                    actions.close()
                }
            case .message:
                Button("Retry", action: actions.retry)
            case .noSelection:
                EmptyView()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var symbol: String {
        switch failure {
        case .missingKey: "key"
        case .noSelection: "text.cursor"
        case .needsAccessibility: "hand.raised"
        case .message: "exclamationmark.triangle"
        }
    }

    private var message: String {
        switch failure {
        case .missingKey: "Add your Gemini API key to get started."
        case .noSelection: "Select some text first."
        case .needsAccessibility: "Allow Prompt Launcher in Accessibility to read the selected text."
        case .message(let text): text
        }
    }
}

/// The result: selectable, scrolling once it is tall, and reporting the height its text needs.
private struct ResultText: NSViewRepresentable {
    /// What is shown. Rendering it is the expensive part, so it happens only when this changes.
    struct Content: Equatable {
        /// What was asked and answered before `question`; without it the text is shown alone.
        var history: [Turn]
        var question: String
        var text: String
        var shape: TextShape
        var fontSize: CGFloat
        var dimmed: Bool
    }

    final class Coordinator {
        var shown: Content?
    }

    var content: Content
    @Binding var height: CGFloat

    /// Box-drawn text is not wrapped: it scrolls sideways instead.
    private var unwrapped: Bool { content.shape == .preformatted && content.history.isEmpty }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private static let inset = NSSize(width: 16, height: 0)

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // TextKit 1, which draws the tables and blocks of rendered Markdown.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = Self.inset
        textView.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        container.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView, let container = textView.textContainer,
              let layout = textView.layoutManager else { return }
        scroll.hasHorizontalScroller = unwrapped
        textView.isHorizontallyResizable = unwrapped
        container.widthTracksTextView = !unwrapped
        container.size = NSSize(width: unwrapped ? .greatestFiniteMagnitude : max(0, scroll.contentSize.width - Self.inset.width * 2),
                                height: .greatestFiniteMagnitude)

        // The view stays at the top while the text streams in: a translation is read from its first line.
        if context.coordinator.shown != content {
            context.coordinator.shown = content
            let answer = ResultRenderer.render(content.text, shape: content.shape, fontSize: content.fontSize,
                                               color: content.dimmed ? .tertiaryLabelColor : .labelColor)
            if content.history.isEmpty {
                textView.textStorage?.setAttributedString(answer)
            } else {
                let conversation = ResultRenderer.conversation(content.history, question: content.question, answer: answer, fontSize: content.fontSize)
                textView.textStorage?.setAttributedString(conversation.text)
                // The latest question goes to the top, its answer below it.
                layout.ensureLayout(for: container)
                let line = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: conversation.latest, actualCharacterRange: nil), in: container)
                DispatchQueue.main.async { textView.scroll(NSPoint(x: 0, y: line.minY)) }
            }
        }

        layout.ensureLayout(for: container)
        var needed = ceil(layout.usedRect(for: container).height)
        if unwrapped { needed += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay) }
        if abs(needed - height) > 0.5 {
            DispatchQueue.main.async { height = needed }
        }
    }
}

/// The part of the panel it can be dragged by.
private struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            (window as? LauncherPanel)?.beginDrag?(event)
        }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
