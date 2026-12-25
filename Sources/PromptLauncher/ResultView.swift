import AppKit
import SwiftUI

/// What the panel can ask the app to do.
struct PanelActions {
    var replace: () -> Void = {}
    /// Sends the question that was typed.
    var submit: () -> Void = {}
    var useModel: (String) -> Void = { _ in }
    var stop: () -> Void = {}
    var newConversation: () -> Void = {}
    /// Lets the user pick a part of the screen to go with the question.
    var capture: () -> Void = {}
    var copy: () -> Void = {}
    var retry: () -> Void = {}
    var openSettings: () -> Void = {}
    var close: () -> Void = {}
}

/// Which session the panel shows.
@MainActor
final class PanelContent: ObservableObject {
    @Published var session: RunSession
    init(session: RunSession) { self.session = session }
}

struct PanelView: View {
    @ObservedObject var content: PanelContent
    var actions: PanelActions
    /// Tallest the text may grow before it scrolls.
    var maxTextHeight: CGFloat
    var onHeight: (CGFloat) -> Void

    var body: some View {
        SessionView(session: content.session, actions: actions, maxTextHeight: maxTextHeight, onHeight: onHeight)
            .id(ObjectIdentifier(content.session))
    }
}

/// The panel's content: a command with its result, or a conversation with a field to go on with it.
///
/// The window follows the height asked for here with a little delay. In between, what scrolls gives way and the
/// field and the keys stay at the bottom edge.
struct SessionView: View {
    @ObservedObject var session: RunSession
    @ObservedObject var prefs = Preferences.shared
    var actions: PanelActions
    var maxTextHeight: CGFloat
    var onHeight: (CGFloat) -> Void

    /// The left and right edge of everything in the panel.
    static let margin: CGFloat = 20

    @State private var textHeight: CGFloat = 22
    @State private var middleHeight: CGFloat = 0
    @State private var fieldHeight: CGFloat = 0

    private static let headerHeight: CGFloat = 44
    private static let footerHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            header
            if hasMiddle {
                Hairline()
                middle
            }
            Spacer(minLength: 0)
            if session.isConversation {
                Hairline()
                QuestionField(session: session, fontSize: prefs.textSize, actions: actions)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fieldHeight = $0 }
            }
            if hasFooter {
                Hairline()
                footer.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: height, initial: true) { _, height in onHeight(height) }
    }

    private var hasMiddle: Bool { !session.isConversation || session.phase != .asking }
    private var hasFooter: Bool {
        switch session.phase {
        case .running, .done: true
        default: false
        }
    }

    /// Everything at its full size.
    private var height: CGFloat {
        Self.headerHeight + (hasMiddle ? 1 + middleHeight : 0) + (session.isConversation ? 1 + fieldHeight : 0)
            + (hasFooter ? 1 + Self.footerHeight : 0)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            title.overlay(DragHandle())
            if !session.model.isEmpty {
                ModelMenu(model: session.model, onSelect: actions.useModel)
            }
            if session.hasTranscript {
                IconButton(symbol: "square.and.pencil", label: "New Conversation (⌘N)", action: actions.newConversation)
                    .transition(.opacity)
            }
        }
        .padding(.trailing, Self.margin - 3)
        .frame(height: Self.headerHeight)
        .animation(.smooth(duration: 0.25), value: session.hasTranscript)
    }

    private var title: some View {
        HStack(spacing: 8) {
            Image(systemName: session.isConversation ? "sparkles" : "character.cursor.ibeam")
                .foregroundStyle(.secondary)
            Text(session.isConversation ? "Ask" : session.command?.name ?? "Prompt Launcher")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer()
            if session.phase == .running, !session.isConversation {
                ProgressView().controlSize(.small)
            }
            if let stats = session.stats, session.phase == .done {
                Text(stats.label)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.leading, Self.margin)
        .frame(maxHeight: .infinity)
        .animation(.smooth(duration: 0.25), value: session.stats)
    }

    // MARK: Middle

    @ViewBuilder private var middle: some View {
        if session.hasTranscript {
            Transcript(session: session, fontSize: prefs.textSize, actions: actions) { middleHeight = min($0, maxTextHeight) }
                .frame(minHeight: 0, maxHeight: middleHeight)
        } else if case .failed(let failure) = session.phase {
            FailureView(failure: failure, actions: actions)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { middleHeight = $0 }
        } else {
            // Until the first words arrive the selected text stands in, dimmed: the panel opens at its size.
            let waiting = session.phase == .running && session.output.isEmpty
            let text = waiting ? session.source : session.output
            // The stand-in is shown as it is: only an answer is rendered.
            let shape: TextShape = waiting ? (TextShape.isPreformatted(text) ? .preformatted : .plain) : TextShape(of: text)
            ResultText(content: .init(text: text, shape: shape, fontSize: prefs.textSize, dimmed: waiting), height: $textHeight)
                .padding(.vertical, 16)
                .frame(minHeight: 0, maxHeight: middleHeight)
                .onChange(of: textHeight, initial: true) { _, height in middleHeight = min(max(height, 22), maxTextHeight) + 32 }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            Spacer()
            if session.phase == .running {
                KeyHint(keys: "⌘.", label: "Stop", action: actions.stop)
            } else {
                KeyHint(keys: "⌘R", label: "Retry", action: actions.retry)
                KeyHint(keys: "⌘C", label: "Copy", action: actions.copy)
                // With something typed, Return sends it.
                KeyHint(keys: session.question.isBlank ? "↵" : nil,
                        label: session.isConversation && !session.replacesSelection ? "Insert" : "Replace", action: actions.replace)
            }
        }
        .padding(.horizontal, Self.margin - 2)
        .frame(height: Self.footerHeight)
        .animation(.smooth(duration: 0.2), value: session.phase)
        .animation(.smooth(duration: 0.2), value: session.question.isBlank)
    }
}

private struct Hairline: View {
    var body: some View { Rectangle().fill(.separator).opacity(0.6).frame(height: 1) }
}

private struct IconButton: View {
    var symbol: String
    var label: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The questions, on the right as in Messages, and their answers across the panel.
private struct Transcript: View {
    @ObservedObject var session: RunSession
    var fontSize: CGFloat
    var actions: PanelActions
    var onHeight: (CGFloat) -> Void
    /// The latest question is brought to the top as its answer grows, until the user scrolls.
    @State private var follows = true

    private var latest: Int { session.history.count }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(session.history.enumerated()), id: \.offset) { index, turn in
                        QuestionBubble(question: turn.question, images: turn.images, source: index == 0 ? session.source : "", fontSize: fontSize)
                            .padding(.top, index == 0 ? 0 : 8)
                            .id(index)
                        answer(turn.answer)
                    }
                    QuestionBubble(question: session.command?.prompt ?? "", images: session.sentImages,
                                   source: latest == 0 ? session.source : "", fontSize: fontSize)
                        .padding(.top, latest == 0 ? 0 : 8)
                        .id(latest)
                        .transition(.opacity.combined(with: .offset(y: 12)))
                    current
                }
                .padding(.horizontal, SessionView.margin)
                .padding(.vertical, 18)
                .animation(.smooth(duration: 0.3), value: latest)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    onHeight(height)
                    follow(proxy)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { follows = false }
            }
            .onChange(of: latest) {
                follows = true
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(latest, anchor: .top) }
            }
            // Opened again: where it was left is the latest question.
            .onAppear { follow(proxy) }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard follows, latest > 0 else { return }
        DispatchQueue.main.async { proxy.scrollTo(latest, anchor: .top) }
    }

    @ViewBuilder private var current: some View {
        if case .failed(let failure) = session.phase {
            FailureView(failure: failure, actions: actions)
                .padding(.horizontal, -SessionView.margin)
                .padding(.vertical, -10)
        } else if session.output.isEmpty {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.secondary)
                .symbolEffect(.variableColor.iterative, isActive: session.phase == .running)
                .frame(height: 22)
                .accessibilityLabel("Waiting for the answer")
        } else {
            answer(session.output)
        }
    }

    private func answer(_ text: String) -> some View {
        AnswerText(content: .init(text: text, shape: TextShape(of: text), fontSize: fontSize, dimmed: false))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A question as it was sent, with what went along.
private struct QuestionBubble: View {
    var question: String
    var images: [AttachedImage]
    var source: String
    var fontSize: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !source.isEmpty { Quote(text: source, fontSize: fontSize) }
            if !images.isEmpty { Thumbnails(images: images) }
            Text(question)
                .font(.panel(fontSize))
                .lineSpacing(Typography.lineSpacing(fontSize) - 3)
                .textSelection(.enabled)
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.leading, 96)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The selected text a question is about, in short.
private struct Quote: View {
    var text: String
    var fontSize: CGFloat

    var body: some View {
        Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
            .font(.panel(max(11, fontSize - 2)))
            .lineSpacing(3)
            .foregroundStyle(.secondary)
            .lineLimit(3)
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }
    }
}

/// A key and what it does; also clickable.
private struct KeyHint: View {
    var keys: String?
    var label: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 11.5))
                if let keys {
                    Text(keys)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 5)
                        .frame(minWidth: 20, minHeight: 18)
                        .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .foregroundStyle(isHovered ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Where the next question is typed. It is there all the time, also while an answer is being written.
private struct QuestionField: View {
    @ObservedObject var session: RunSession
    var fontSize: CGFloat
    var actions: PanelActions
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.phase == .asking, !session.source.isEmpty {
                Quote(text: session.source, fontSize: fontSize)
            }
            if !session.images.isEmpty {
                Thumbnails(images: session.images, onRemove: session.remove)
            }
            HStack(alignment: .bottom, spacing: 8) {
                field
                    .padding(.vertical, 2)
                IconButton(symbol: "camera.viewfinder", label: "Attach a Screenshot", action: actions.capture)
                sendButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, SessionView.margin)
        .padding(.trailing, SessionView.margin - 4)
        .padding(.vertical, 15)
        .animation(.smooth(duration: 0.2), value: session.images)
    }

    private var sendButton: some View {
        let isRunning = session.phase == .running
        return Button(action: isRunning ? actions.stop : actions.submit) {
            Image(systemName: isRunning ? "stop.circle.fill" : "arrow.up.circle.fill")
                .font(.system(size: 21))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, isRunning ? Color.secondary : session.canSubmit ? Color.accentColor : Color.secondary.opacity(0.35))
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!isRunning && !session.canSubmit)
        .animation(.smooth(duration: 0.2), value: isRunning)
        .animation(.smooth(duration: 0.2), value: session.canSubmit)
        .help(isRunning ? "Stop (⌘.)" : "Ask (↵)")
        .accessibilityLabel(isRunning ? "Stop" : "Ask")
    }

    private var field: some View {
        TextField(session.hasTranscript ? "Ask a follow-up" : "Ask anything", text: $session.question, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.panel(fontSize + 1))
            .lineSpacing(4)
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
                DispatchQueue.main.async {
                    isFocused = true
                    // What was typed before is gone on with, not typed over.
                    DispatchQueue.main.async {
                        guard let editor = panel.firstResponder as? NSTextView, editor.isEditable else { return }
                        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                    }
                }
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
        .padding(.horizontal, SessionView.margin)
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
        var text: String
        var shape: TextShape
        var fontSize: CGFloat
        var dimmed: Bool

        var rendered: NSAttributedString {
            ResultRenderer.render(text, shape: shape, fontSize: fontSize, color: dimmed ? .tertiaryLabelColor : .labelColor)
        }
    }

    final class Coordinator {
        var shown: Content?
    }

    var content: Content
    @Binding var height: CGFloat

    /// Box-drawn text is not wrapped: it scrolls sideways instead.
    private var unwrapped: Bool { content.shape == .preformatted }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private static let inset = NSSize(width: SessionView.margin, height: 0)

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = Self.makeTextView(inset: Self.inset)
        scroll.setUpForText()
        return scroll
    }

    static func makeTextView(inset: NSSize) -> NSTextView {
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
        textView.textContainerInset = inset
        textView.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        container.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        return textView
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
            textView.textStorage?.setAttributedString(content.rendered)
        }

        layout.ensureLayout(for: container)
        var needed = ceil(layout.usedRect(for: container).height)
        if unwrapped { needed += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay) }
        if abs(needed - height) > 0.5 {
            DispatchQueue.main.async { height = needed }
        }
    }
}

private extension NSScrollView {
    func setUpForText() {
        drawsBackground = false
        autohidesScrollers = true
        scrollerStyle = .overlay
    }
}

/// One answer of a conversation: as tall as its text, and scrolled by what it is in. Only box-drawn text, which
/// is not wrapped, scrolls itself, sideways.
private struct AnswerText: NSViewRepresentable {
    final class SidewaysScrollView: NSScrollView {
        override func scrollWheel(with event: NSEvent) {
            if hasHorizontalScroller, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                super.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
        }
    }

    var content: ResultText.Content
    private var unwrapped: Bool { content.shape == .preformatted }

    func makeCoordinator() -> ResultText.Coordinator { ResultText.Coordinator() }

    func makeNSView(context: Context) -> SidewaysScrollView {
        let scroll = SidewaysScrollView()
        scroll.documentView = ResultText.makeTextView(inset: .zero)
        scroll.setUpForText()
        scroll.verticalScrollElasticity = .none
        return scroll
    }

    func updateNSView(_ scroll: SidewaysScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView, context.coordinator.shown != content else { return }
        context.coordinator.shown = content
        scroll.hasHorizontalScroller = unwrapped
        textView.isHorizontallyResizable = unwrapped
        textView.textContainer?.widthTracksTextView = !unwrapped
        textView.textStorage?.setAttributedString(content.rendered)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: SidewaysScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite,
              let textView = scroll.documentView as? NSTextView, let container = textView.textContainer,
              let layout = textView.layoutManager else { return nil }
        container.size = NSSize(width: unwrapped ? .greatestFiniteMagnitude : width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        var height = ceil(layout.usedRect(for: container).height)
        if unwrapped { height += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay) }
        return CGSize(width: width, height: height)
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
