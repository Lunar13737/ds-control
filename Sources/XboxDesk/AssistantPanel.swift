import AppKit
import ApplicationServices
import PAL
import XboxCore
#if canImport(FoundationModels)
import FoundationModels
#endif

private final class ChatWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Local-only conversation. The language model has no tools, file access or
/// ability to request actions. Only explicit user commands enter the gate.
final class AssistantPanel {
    private typealias Copy = AssistantCopy
    private let run = AssistantRun()
    private let gate = ApprovalGate()
    private var response: Task<Void, Never>?
    private var history: [String] = []
    private var current = ControllerSample()
    private var session = ""
    private var generation = 0
    private var trusted = false
    private var time = 0.0
    private var target: ScrollTarget?
    private var requestTime = 0.0
    private var remaining = 60
    private var guide = false
    private var awaitingNeutral = false
    private var nextWindowCheck = 0.0
    private var watch: PromptWatch?

    /// Observe focus transitions rather than comparing just the two endpoints.
    /// A switch away and back must consume the pending request, too. Keep the
    /// observer and its callback context scoped to one prompt on the main loop.
    private final class PromptWatch {
        let cancel: () -> Void
        private let app: AXUIElement
        private var observer: AXObserver?
        private var notifications: [(NotificationCenter, NSObjectProtocol)] = []
        private let focusEvents = [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification]

        init(pid: pid_t, window: NSWindow, cancel: @escaping () -> Void) {
            self.cancel = cancel
            app = AXUIElementCreateApplication(pid)
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
                let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.cancel()
                }
                notifications.append((workspace, token))
            }
            let token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                               object: window, queue: .main) { [weak self, weak window] _ in
                if window?.occlusionState.contains(.visible) != true { self?.cancel() }
            }
            notifications.append((.default, token))
            let callback: AXObserverCallback = { _, _, _, context in
                guard let context else { return }
                let owner = Unmanaged<PromptWatch>.fromOpaque(context).takeUnretainedValue()
                owner.cancel()
            }
            var made: AXObserver?
            guard AXObserverCreate(pid, callback, &made) == .success, let made else { return }
            observer = made
            AXUIElementSetMessagingTimeout(app, 0.04)
            for name in focusEvents {
                _ = AXObserverAddNotification(made, app, name as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        }

        deinit {
            for (center, token) in notifications { center.removeObserver(token) }
            guard let observer else { return }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            for name in focusEvents { _ = AXObserverRemoveNotification(observer, app, name as CFString) }
        }
    }

    var perform: ((Intent) -> Void)?
    var busy: Bool { run.busy }
    var visible: Bool { run.visible }
    var prompt: Bool { gate.pending }

    private let window = ChatWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 362),
                                    styleMask: [.nonactivatingPanel, .borderless],
                                    backing: .buffered, defer: false)
    private let badge = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 290, height: 40),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    private let title = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let content = NSTextView()
    private let chat = NSScrollView()
    private let input = NSTextField()
    private let decision = NSTextField(wrappingLabelWithString: "")
    private var placed = false
    private let hiddenLabel = NSTextField(labelWithString: "")
    private var welcomed = false

    func localize() {
        hiddenLabel.stringValue = Copy["hidden"]
        input.placeholderString = Copy["input"]
        paint()
    }

    init() {
        for panel in [window, badge] {
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.contentView?.wantsLayer = true
            panel.contentView?.layer?.cornerRadius = 17
            panel.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        badge.ignoresMouseEvents = true
        let label = hiddenLabel
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 12, y: 9, width: 266, height: 21)
        label.alignment = .center
        badge.contentView?.addSubview(label)
        window.becomesKeyOnlyIfNeeded = true
        window.isMovableByWindowBackground = true
        title.font = .systemFont(ofSize: 17, weight: .heavy)
        title.frame = NSRect(x: 20, y: 313, width: 370, height: 30)
        note.font = .systemFont(ofSize: 12, weight: .semibold)
        note.frame = NSRect(x: 20, y: 38, width: 370, height: 20)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 20, y: 15, width: 370, height: 20)
        chat.frame = NSRect(x: 20, y: 113, width: 370, height: 193)
        chat.drawsBackground = false
        chat.hasVerticalScroller = true
        content.frame = chat.bounds
        content.autoresizingMask = .width
        content.isEditable = false
        content.isSelectable = true
        content.isVerticallyResizable = true
        content.drawsBackground = false
        content.textContainer?.widthTracksTextView = true
        chat.documentView = content
        input.frame = NSRect(x: 20, y: 68, width: 370, height: 32)
        input.font = .systemFont(ofSize: 15)
        input.bezelStyle = .roundedBezel
        input.usesSingleLineMode = true
        decision.frame = NSRect(x: 20, y: 91, width: 370, height: 170)
        decision.font = .systemFont(ofSize: 19, weight: .semibold)
        decision.maximumNumberOfLines = 6
        for view in [title, chat, input, note, hint, decision] {
            window.contentView?.addSubview(view)
        }
        localize()
    }

    private var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    func handle(_ action: String) {
        switch action {
        case "aidaToggle": visible ? hide() : show()
        case "aidaHide": hide()
        case "aidaStop": cancelResponse()
        case "aidaSend": send()
        case "aidaConfirm": request(guide: false, delta: 240)
        case "aidaGuide": request(guide: true)
        case "guideNext", "guidePrev":
            guard prompt, guide else { return }
            gate.choose(action == "guideNext" ? 1 : -1)
            awaitingNeutral = true
            paint()
        case "approve": approve()
        case "deny": deny()
        default: break
        }
    }

    func stop() {
        cancelResponse()
        hide()
        trusted = false
    }

    private func show() {
        if !welcomed {
            welcomed = true
            append(Copy["welcome"])
            if !modelAvailable { append(Copy["unavailable"]) }
        }
        if !placed, let frame = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: frame.maxX - window.frame.width - 28,
                                          y: frame.maxY - window.frame.height - 32))
            placed = true
        }
        run.show()
        window.orderFrontRegardless()
        paint()
    }

    private func hide() {
        if prompt { deny() }
        run.hide()
        window.orderOut(nil)
        paint()
    }

    func insert(_ text: String) {
        guard visible, !prompt, !busy else { return }
        if let editor = input.currentEditor() {
            editor.insertText(text)
        } else {
            input.stringValue += text
        }
    }

    func move(_ x: Double, _ y: Double) {
        guard visible, !prompt, let screen = window.screen?.visibleFrame else { return }
        let f = window.frame
        window.setFrameOrigin(NSPoint(
            x: max(screen.minX, min(f.minX + x, screen.maxX - f.width)),
            y: max(screen.minY, min(f.minY - y, screen.maxY - f.height))))
    }

    func scroll(_ x: Double, _ y: Double) {
        guard visible, !prompt else { return }
        let clip = chat.contentView
        let end = max(0, content.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(end, max(0, clip.bounds.minY + y))))
        chat.reflectScrolledClipView(clip)
    }

    private func append(_ line: String, sender: String? = nil) {
        guard let storage = content.textStorage else { return }
        if let sender {
            storage.append(NSAttributedString(string: sender + "\n", attributes: [
                .foregroundColor: NSColor.systemBlue,
                .font: NSFont.systemFont(ofSize: 12, weight: .bold)
            ]))
        }
        storage.append(NSAttributedString(string: line + "\n\n", attributes: [
            .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 14)
        ]))
        if storage.length > 64_000 {
            storage.deleteCharacters(in: (storage.string as NSString).rangeOfComposedCharacterSequences(
                for: NSRange(location: 0, length: storage.length - 48_000)))
        }
        content.scrollToEndOfDocument(nil)
    }

    private func paint() {
        input.isHidden = prompt
        input.isEnabled = !busy && !prompt
        chat.isHidden = prompt
        decision.isHidden = !prompt
        title.textColor = prompt ? .systemOrange : .systemBlue
        if prompt, let target {
            title.stringValue = Copy[guide ? "guide" : "confirm"]
            let desc = gate.choice.map { Copy[$0 > 0 ? "down" : "up"] } ?? Copy["choose"]
            decision.stringValue = desc + "\n\n" + target.label
            note.stringValue = Copy[gate.choice == nil ? "deny" : "approve"]
                .replacingOccurrences(of: "{s}", with: String(remaining))
            hint.stringValue = Copy["emergency"]
            window.displayIfNeeded()
        } else {
            title.stringValue = Copy["title"]
            note.stringValue = Copy[busy ? "working" : "keys"]
            hint.stringValue = Copy["commands"]
        }
        if !visible && busy, let screen = NSScreen.main?.visibleFrame {
            badge.setFrameOrigin(NSPoint(x: screen.maxX - 315, y: screen.maxY - 60))
            badge.orderFrontRegardless()
        } else {
            badge.orderOut(nil)
        }
    }

    private func send() {
        guard visible, !busy, !prompt else { return }
        guard trusted else { append(Copy["stopCheck"]); return }
        let line = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        switch line.lowercased() {
        case "/up", "/down", "/guide":
            input.stringValue = ""
            request(guide: line.lowercased() == "/guide", delta: line.lowercased() == "/up" ? -240 : 240)
            return
        default:
            if line.hasPrefix("/") { append(Copy["restricted"]); return }
        }
        guard modelAvailable else { append(Copy["unavailable"]); return }
        #if canImport(FoundationModels)
        if #available(macOS 26, *), let id = run.begin() {
            input.stringValue = ""
            append(line, sender: Copy["you"])
            paint()
            let context = history.suffix(6).joined(separator: "\n")
            response = Task { @MainActor [weak self] in
                let answer: String?
                do {
                    let local = LanguageModelSession(model: SystemLanguageModel.default)
                    let reply = try await local.respond(to: String(context.suffix(1800)) + "\n" + line)
                    answer = reply.content
                } catch {
                    answer = nil
                }
                guard let self, !Task.isCancelled, self.run.finish(id) else { return }
                self.response = nil
                if let answer {
                    self.history.append(Copy["you"] + " · " + line)
                    self.history.append(Copy["assistant"] + " · " + answer)
                    self.history = Array(self.history.suffix(6))
                }
                self.append(answer ?? Copy["failed"], sender: Copy["assistant"])
                self.paint()
            }
        }
        #endif
    }

    private func cancelResponse() {
        let active = busy
        run.stop()
        response?.cancel()
        response = nil
        if active { append(Copy["stopped"]) }
        paint()
    }

    // The only executable UI intent is one small scroll under the pointer.
    // Window identity and coordinates are captured at presentation and
    // recaptured at commit. Never log a title, PID or coordinate.
    private struct ScrollTarget: Equatable {
        let pid: pid_t
        let windowID: Int
        let point: CGPoint
        let name: String

        var id: String { "\(pid)-\(windowID)-\(point.x)-\(point.y)" }
        var label: String { "\(String(name.prefix(28)))   ·   (\(Int(point.x)), \(Int(point.y)))" }

        static func capture() -> ScrollTarget? {
            guard let front = NSWorkspace.shared.frontmostApplication,
                  let point = CGEvent(source: nil)?.location,
                  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                         kCGNullWindowID) as? [[String: Any]]
            else { return nil }
            for info in windows {
                guard let raw = info[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: raw), rect.contains(point),
                      let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0 else { continue }
                guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                      pid == front.processIdentifier,
                      let id = info[kCGWindowNumber as String] as? Int,
                      let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                      let name = front.localizedName else { return nil }
                return ScrollTarget(pid: pid, windowID: id, point: point, name: name)
            }
            return nil
        }
    }

    private var promptVisible: Bool {
        guard visible, window.isVisible, window.occlusionState.contains(.visible),
              !NSApp.isHidden, !decision.isHidden, let screen = window.screen else { return false }
        return screen.visibleFrame.contains(window.frame)
    }

    // NSWindow considers one visible pixel sufficient. At commit require the
    // actual message area to be clear of other visible windows as well.
    private var unobscured: Bool {
        guard promptVisible,
              let main = NSScreen.screens.first,
              let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements],
                                                     CGWindowID(window.windowNumber)) as? [[String: Any]]
        else { return false }
        let frame = window.frame
        let message = CGRect(x: frame.minX, y: main.frame.maxY - frame.maxY,
                             width: frame.width, height: frame.height).insetBy(dx: 12, dy: 12)
        return !above.contains { info in
            guard let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw),
                  let alpha = info[kCGWindowAlpha as String] as? Double else { return true }
            return alpha > 0 && rect.intersects(message)
        }
    }

    private func request(guide: Bool, delta: Int = 240) {
        guard visible, !prompt, !busy else { return }
        guard trusted, Copy.approvalAvailable, let target = ScrollTarget.capture(),
              gate.request(guide ? "guide" : "confirm", actions: guide ? [240, -240] : [delta],
                           target: target.id, session: session, generation: generation,
                           now: time, trusted: trusted)
        else { append(Copy["blocked"]); return }
        self.target = target
        self.guide = guide
        requestTime = time
        nextWindowCheck = time
        watch = PromptWatch(pid: target.pid, window: window) { [weak self] in self?.deny() }
        remaining = 60
        awaitingNeutral = true
        paint()
    }

    /// Called by the single selected local controller before gesture dispatch.
    /// A neutral frame arms the visible prompt. A result is consumed only
    /// synchronously by the recognizer's fresh approve edge in the same frame.
    func tick(sample: ControllerSample, session: String, generation: Int, trusted: Bool, now: Double) {
        let changed = self.session != session || self.generation != generation
        self.session = session
        self.generation = generation
        self.trusted = trusted
        current = sample
        time = now
        if (changed || !trusted) && busy { cancelResponse() }
        guard prompt else { return }
        guard !changed, trusted, promptVisible, let target,
              now >= requestTime, now < requestTime + 60,
              sample.buttons.isDisjoint(with: ["b", "view", "menu"]),
              CGEvent(source: nil)?.location == target.point else { deny(); return }
        // Occlusion notifications only detect complete coverage. Check partial
        // coverage and target-window identity at 10 Hz and before arming, even
        // for apps that don't publish AX events. Commit always rechecks both.
        if now >= nextWindowCheck || (awaitingNeutral && sample.buttons.isEmpty && sticksNeutral) {
            guard unobscured, ScrollTarget.capture() == target else { deny(); return }
            nextWindowCheck = now + 0.1
        }
        let seconds = Int(ceil(requestTime + 60 - now))
        if seconds != remaining {
            remaining = seconds
            paint()
        }
        if sample.buttons.isEmpty && sticksNeutral {
            awaitingNeutral = false
            _ = gate.decide([], target: target.id, session: session, generation: generation,
                            now: time, visible: promptVisible, trusted: trusted)
        } else if sample.buttons != ["a"] {
            awaitingNeutral = true
        }
    }

    private var sticksNeutral: Bool {
        current.lt < 0.2 && current.rt < 0.2 && hypot(current.lx, current.ly) <= 0.10
            && hypot(current.rx, current.ry) <= 0.12
    }

    private func approve() {
        guard prompt else { return }
        guard !awaitingNeutral, sticksNeutral, current.buttons == ["a"], unobscured,
              let target, ScrollTarget.capture() == target, let perform,
              CGEventSource.flagsState(.combinedSessionState)
                .intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]).isEmpty,
              let delta = gate.decide(current.buttons, target: target.id, session: session,
                                      generation: generation, now: time, visible: promptVisible, trusted: trusted)
        else { deny(); return }
        self.target = nil
        watch = nil
        perform(.scroll(0, Double(delta)))
        append(Copy["requested"])
        paint()
    }

    private func deny() {
        guard prompt || target != nil else { return }
        gate.cancel()
        watch = nil
        target = nil
        append(Copy["cancelled"])
        paint()
    }
}
