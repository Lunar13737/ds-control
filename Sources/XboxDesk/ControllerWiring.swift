import AppKit
import ApplicationServices
import PAL
import PlatformXboxMac
import XboxCore

/// The Xbox portion of DS Control. All input, timers and native UI replies
/// are serialized on the main run loop.
final class ControllerWiring {
    let backend = XboxControllerBackend()
    var testWiredGrips: ((UInt64) -> Bool)?
    var releaseWiredGrips: () -> Void = {}
    private let engine = FusionEngine()
    private let ledger = OwnershipLedger()
    private var gate = NeutralGate()
    private var ticket = EnableTicket()
    private var admission: DesktopAdmission {
        .evaluate(blocked: enabled || outputBlocked() || config.step != 4 || suspended || inGame || retiring ||
                    ledger.draining || voice.reviewing || target.game,
                  connected: connected, trusted: trusted, posting: posting, tested: verified,
                  locked: engine.mode == "locked", armed: gate.armed,
                  focused: ownWindow && dashboard.window.isKeyWindow)
    }
    private var handoff = GameHandoff()
    private let output = InputOutput()
    private let hud = HUD()
    private let assistant = AssistantPanel()
    private let voice: VoiceService
    private let overlays = Overlays()
    private let dashboard: Dashboard
    private let store: XboxStore
    private var config = XboxSettings()
    var emergencyStopped: () -> Void = {}
    var statusChanged: (String) -> Void = { _ in }
    var outputBlocked: () -> Bool = { false } {
        didSet { checkOutputOwner() }
    }
    var diagnostics: [String: Any] {
        ["connected": connected, "link": descriptor.link, "trusted": trusted, "posting": posting,
         "tested": verified, "enabled": enabled, "active": active, "status": trayStatus,
         "blocked": outputBlocked(), "admission": admission.rawValue]
    }
    private var previousStatus = ""
    private var trayStatus: String {
        if inGame { return Copy["trayGame"] }
        if !connected { return Copy["trayWaiting"] }
        if engine.mode == "locked" { return Copy["trayLocked"] }
        if !access && config.step == 4 { return Copy["trayAccess"] }
        if !enabled { return Copy["trayPaused"] }
        if ownWindow { return Copy["trayPanel"] }
        return Copy[active ? "trayDesktop" : "trayNeutral"]
    }

    private func toDesktop() {
        ticket.revoke()
        dashboard.window.orderOut(nil)
        NSApp.deactivate()
        // Show success only after another app has focus and the gate has armed.
        awaitingDesktop = true
    }
    private var awaitingDesktop = false

    private func applyLanguage() {
        Copy.language = config.displayLanguage
        assistant.localize()
    }
    private var descriptor = ControllerDescriptor(family: "xbox", state: "disconnected", link: "unknown")
    private var stopCheck = StopCheck()
    private var resume = DesktopResume()
    private var resumed = false
    private var enabled = false
    private var generation = 0
    private var session = UUID().uuidString
    private var sample = ControllerSample()
    private var haveSnapshot = false
    private var openHome = false
    private var padKeys = Set<String>()
    private var target = InputOutput.foreground()
    private var lastTick: Double?
    private var nextInventory = 0.0
    private var nextFocus = 0.0
    private var sources = [[String:String]]()
    private var trusted = false
    private var posting = false
    private var access: Bool { trusted && posting }
    private func refreshPermissions() {
        trusted = AXIsProcessTrusted()
        posting = CGPreflightPostEventAccess()
        if !access {
            ticket.revoke()
            if enabled { pause(); notice("access") }
        }
    }
    private var error = ""
    private var suspended = false
    private var inGame = false
    private var retiring = false
    private var repeatingDelete = false
    private var deleteTarget: AXUIElement?
    private var wheelTarget: AXUIElement?
    private var returnTarget: AXUIElement?
    private var dictationTarget: AXUIElement?
    private var speechInChat = false
    private var timer: Timer?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var connected: Bool { descriptor.family == "xbox" && descriptor.state == "connected" }
    private var verified: Bool { connected && (stopCheck.evidence == .localStopVerified || resumed) }
    private var ownWindow: Bool { target.pid == ProcessInfo.processInfo.processIdentifier }
    private var active: Bool {
        verified && enabled && !retiring && !suspended && !inGame && !ledger.draining &&
        access && !ownWindow && target.pid > 0 && gate.armed && !outputBlocked()
    }

    init(_ dashboard: Dashboard, store: XboxStore = .local) {
        self.dashboard = dashboard
        self.store = store
        voice = VoiceService(memoDirectory: store.memoDirectory)
        do { config = try store.load() } catch { self.error = Copy["config"] }
        applyLanguage()
        dashboard.received = { [weak self] action, value in self?.receive(action, value) }
        backend.onStatus = { [weak self] family, state, link in
            self?.status(ControllerDescriptor(family: family, state: state, link: link))
        }
        backend.onSample = { [weak self] sample in self?.input(sample) }
        overlays.onHome = { [weak self] in self?.dashboard.show() }
        overlays.onTap = { [weak self] key in self?.post(.tap(key)) }
        overlays.onMove = { [weak self] point in
            guard let self, self.sameTarget else { return false }
            return self.output.move(to: point)
        }
        overlays.onText = { [weak self] text in
            guard let self, self.sameTarget else { return }
            _ = self.output.text(text)
        }
        assistant.perform = { [weak self] intent in self?.post(intent) }
        voice.onEvent = { [weak self] code in self?.notice(code) }
        voice.onText = { [weak self] text in
            guard let self, self.sameTarget, self.engine.mode != "locked",
                  self.speechInChat == self.assistant.visible else { return }
            if self.speechInChat { self.assistant.insert(text) }
            else if self.dictationFocused && self.sameTarget { _ = self.output.text(text) }
        }
    }

    func start() {
        backend.start()
        let clock = Timer(timeInterval: 1/120.0, repeats: true) { [weak self] _ in self?.tick() }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func status(_ new: ControllerDescriptor) {
        let lost = connected
        descriptor = new
        session = UUID().uuidString
        sample = ControllerSample()
        haveSnapshot = false
        stopCheck = StopCheck()
        openHome = false
        resumed = false
        if !inGame {
            let match = resume.consume(backend.physicalSession)
            resumed = match && connected && !suspended && !outputBlocked() && AXIsProcessTrusted()
        }
        enabled = resumed
        awaitingDesktop = false
        drain()
        if !suspended && !inGame && (lost || new.state == "conflict") {
            notice(new.state == "conflict" ? "conflict" : "disconnect")
        }
    }

    private func drain(keepReview: Bool = false) {
        guard !retiring else { return }
        releaseWiredGrips()
        backend.stopPulse()
        ticket.revoke()
        retiring = true
        generation &+= 1
        gate.reset()
        padKeys.removeAll()
        openHome = false
        let cleanup = engine.reset()
        if cleanup.contains(.tap("escape")), !outputBlocked(), ledger.held.contains("cmd"),
           NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
            ledger.submit(.tap("escape"), now: now, send: output.send)
        }
        ledger.drain(now: now, send: output.send)
        output.resetMotion()
        if keepReview && voice.reviewing { voice.stopPlayback() }
        else { voice.cancel() }
        assistant.stop()
        overlays.close()
        hud.clear()
        repeatingDelete = false
        deleteTarget = nil
        wheelTarget = nil
        returnTarget = nil
        dictationTarget = nil
        retiring = false
    }

    private func checkOutputOwner() {
        guard outputBlocked() else { return }
        ticket.revoke()
        // In a game the physical endpoint has already been relinquished.
        // Invalidate its deferred resume too, even when enabled is false.
        resume = DesktopResume()
        if enabled { pause() }
    }

    func pause() { resume = DesktopResume(); enabled = false; awaitingDesktop = false; drain() }

    func sleep() {
        suspended = true
        pause()
        backend.stop()
    }

    func wake() {
        if suspended {
            suspended = false
            if !inGame { backend.start() }
        }
    }

    func finish() {
        sleep()
        timer?.invalidate()
        // A terminating run loop cannot service the ordinary release timer.
        for interval in [0.05, 0.10, 0.35] where ledger.draining {
            Thread.sleep(forTimeInterval: interval)
            ledger.tick(now: now, send: output.send)
        }
    }

    private func notice(_ name: String) {
        hud.show(name, sound: config.sound)
    }

    private func refreshTarget() {
        let current = InputOutput.foreground()
        if current != target {
            if current.pid == ProcessInfo.processInfo.processIdentifier { nextInventory = 0 }
            drain(keepReview: current.pid == ProcessInfo.processInfo.processIdentifier)
            target = current
        }
        if let returnTarget, !stillFocused(returnTarget) { drain() }
        if voice.dictating || voice.finalizing {
            if speechInChat != assistant.visible || (!speechInChat && !dictationFocused) { drain() }
        }
        let game = current.game && current.pid > 0
        switch handoff.update(game: game, busy: ledger.draining || voice.recording || voice.dictating, now: now) {
        case .drain, .force: drain()
        case .handedBack:
            if !inGame {
                resume.leave(backend.physicalSession, enabled: enabled && verified)
                inGame = true
                backend.stop()
            }
        case .rearm:
            inGame = false
            if !suspended { backend.start() }
        case .desktop, .waiting: break
        }
    }

    func focusChanged() {
        refreshTarget()
        nextFocus = now + 0.1
    }

    private func tick() {
        checkOutputOwner()
        let t = now
        ledger.tick(now: t, send: output.send)
        if ledger.faulted && hud.key != "fault" { pause(); notice("fault") }
        if enabled && Liveness.stale(lastPeriodic: lastTick, now: t) {
            pause()
            notice("stale")
        }
        lastTick = t
        if t >= nextFocus { focusChanged() }
        if t >= nextInventory {
            refreshPermissions()
            if dashboard.window.isVisible { sources = VoiceService.sources() }
            nextInventory = t + 1
        }
        hud.tick(t)
        if voice.reviewing && !ownWindow && hud.key.isEmpty { notice("memoReview") }
        if haveSnapshot { advance() }
        if awaitingDesktop && active {
            awaitingDesktop = false
            if hud.key.isEmpty { notice("started") }
        }
        let status = trayStatus
        if status != previousStatus { previousStatus = status; statusChanged(status) }
        admission.refresh(&ticket) { UUID().uuidString }
        dashboard.update(payload(), now: t)
    }

    private func input(_ next: ControllerSample) {
        checkOutputOwner()
        guard connected, !suspended, !inGame else { return }
        if !next.buttons.contains("y") { repeatingDelete = false; deleteTarget = nil }
        sample = next
        haveSnapshot = true
        if stopCheck.observe(next) {
            let wasEnabled = enabled
            pause()
            if wasEnabled { emergencyStopped(); dashboard.show() }
            if wasEnabled || verified { notice(wasEnabled ? "stop" : "tested") }
            return
        }
        if next.buttons.isSuperset(of: ["view","menu"]) { return }
        if ((!enabled && !ownWindow) || (ownWindow && !dashboard.window.isKeyWindow)) && !target.game {
            if openHome && next.buttons == ["menu","y"] {
                openHome = false
                dashboard.show()
                return
            }
            openHome = gate.armed && next.buttons == ["menu"]
        }
        if enabled && Liveness.stale(lastPeriodic: lastTick, now: now) { pause(); notice("stale") }
        advance()
    }

    private func advance() {
        guard connected, !suspended, !inGame, !ledger.draining, !retiring, !target.game,
              gate.admit(sample) else { return }
        if engine.mode == "locked" {
            // Never forward navigation to a key window while the pad is locked.
            for intent in engine.step(sample, now: now, context: .init(generation: generation)) {
                if intent == .hud("unlocked") { drain(); notice("unlocked") }
            }
            return
        }
        if ownWindow && dashboard.window.isKeyWindow {
            guard config.step != 1 || verified else { return }
            var keys = sample.buttons
            if sample.lt > 0.6 { keys.insert("lt") }
            if sample.rt > 0.6 { keys.insert("rt") }
            if abs(sample.lx) > 0.6 { keys.insert(sample.lx > 0 ? "right" : "left") }
            else if abs(sample.ly) > 0.6 { keys.insert(sample.ly > 0 ? "up" : "down") }
            let fresh = keys.subtracting(padKeys)
            padKeys = keys
            if keys.count == 1, let key = fresh.first { dashboard.pad(key, nonce: ticket.value) }
            return
        }
        guard active else { return }
        let time = now
        assistant.tick(sample: sample, session: session, generation: generation, trusted: stopCheck.evidence == .localStopVerified, now: time)
        let context = FusionContext(browser: target.browser, visible: hud.confirms,
                                    generation: generation, voice: voice.dictating,
                                    memo: voice.recording, busy: assistant.busy, prompt: assistant.prompt,
                                    review: voice.reviewing, wheelFolders: overlays.folders)
        let token = generation
        for intent in engine.step(sample, now: time, context: context) {
            guard token == generation, active else { break }
            route(intent)
        }
    }

    private var sameTarget: Bool {
        active && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
    }

    private func focused() -> AXUIElement? {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var element: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        return (element as! AXUIElement)
    }

    private func editableFocus() -> AXUIElement? {
        guard let field = focused() else { return nil }
        func attribute(_ name: String) -> String? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(field, name as CFString, &result) == .success else { return nil }
            return result as? String
        }
        guard let role = attribute(kAXRoleAttribute),
              attribute(kAXSubroleAttribute) != "AXSecureTextField",
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else { return nil }
        for attribute in [kAXSelectedTextAttribute, kAXValueAttribute] {
            var writable: DarwinBoolean = false
            if AXUIElementIsAttributeSettable(field, attribute as CFString, &writable) == .success,
               writable.boolValue { return field }
        }
        return nil
    }

    private var dictationFocused: Bool {
        guard let expected = dictationTarget, let current = editableFocus() else { return false }
        return CFEqual(expected, current)
    }

    private func stillFocused(_ expected: AXUIElement?) -> Bool {
        guard let expected, let current = focused() else { return false }
        return CFEqual(expected, current)
    }

    @discardableResult private func post(_ intent: Intent) -> Bool {
        guard sameTarget else { drain(); return false }
        if case .tap("return") = intent, engine.mode != "keyboard",
           !(stillFocused(returnTarget) && hud.canCommitReturn && sameTarget) {
            drain()
            return false
        }
        let delivered = ledger.submit(intent, now: now, send: output.send)
        if !delivered { drain() }
        return delivered
    }

    private func route(_ intent: Intent) {
        switch intent {
        case .stop: pause()
        case .tap("backspace") where sample.buttons.contains("y") && engine.mode == "desktop":
            if repeatingDelete {
                guard stillFocused(deleteTarget) else { drain(); return }
            } else {
                repeatingDelete = true
                deleteTarget = focused()
            }
            post(intent)
        case .tap("shift+2"), .tap("/"):
            guard sameTarget else { drain(); return }
            _ = output.text(intent == .tap("/") ? "/" : "@")
        case .move(let x, let y) where engine.mode == "keyboard": overlays.move(x,y)
        case .scroll(let x, let y) where engine.mode == "keyboard": overlays.resize(x,y)
        case .move(let x, let y) where engine.mode == "aida": assistant.move(x,y)
        case .scroll(let x, let y) where engine.mode == "aida": assistant.scroll(x,y)
        case .hud("locked"):
            drain()
            notice("locked")
        case .hud(let key):
            if key == "returnClear" { returnTarget = nil }
            if key == "returnReady" || key == "returnConfirm" {
                if key == "returnReady" { returnTarget = focused() }
                guard sameTarget, stillFocused(returnTarget),
                      let name = NSWorkspace.shared.frontmostApplication?.localizedName else { drain(); return }
                hud.show(key, target: name, sound: config.sound)
            } else { notice(key) }
        case .action(let code):
            switch code {
            case "home": dashboard.show()
            case "wheelOpen":
                wheelTarget = focused()
                overlays.action(code)
            case "wheelClose":
                wheelTarget = nil
                overlays.action(code)
            case "wheelExecute":
                guard stillFocused(wheelTarget), sameTarget else { drain(); return }
                wheelTarget = nil
                overlays.action(code)
            case "dictationStart":
                guard !voice.finalizing, !voice.dictating else { return }
                speechInChat = assistant.visible
                dictationTarget = speechInChat ? nil : editableFocus()
                guard sameTarget, speechInChat || dictationTarget != nil else { notice("voiceUnavailable"); return }
                voice.imeHold = nil
                if config.ime && !speechInChat {
                    voice.imeHold = { [weak self] down in
                        guard let self else { return false }
                        if down { return self.post(.down("rightoption")) }
                        return self.ledger.submit(.up("rightoption"), now: self.now, send: self.output.send)
                    }
                }
                voice.startDictation()
                if voice.dictating { notice("voice") }
            case "dictationStop":
                if hud.key == "voice" { hud.clear() }
                voice.stopDictation()
            case "memoToggle":
                voice.toggleMemo(source: config.source)
                if voice.recording { notice("capture") }
            case "memoPlay": voice.playMemo()
            case "memoSave": voice.saveMemo()
            case "memoDiscard": voice.discardMemo()
            case "mediaPrev","mediaNext","mediaMute","mediaPlay","volumeUp","volumeDown": post(intent)
            case "aidaSend" where voice.finalizing: break
            case "aidaHide" where speechInChat:
                if voice.finalizing || voice.dictating { voice.cancel() }
                assistant.handle(code)
            case "approve","deny","guidePrev","guideNext": assistant.handle(code)
            default:
                if code.hasPrefix("aida") { assistant.handle(code) }
                else { overlays.action(code) }
            }
        default: post(intent)
        }
    }

    private func payload() -> [String:Any] {
        var frame = ControllerBridge.payload(family: descriptor.family, session: session, state: descriptor.state,
                                             link: descriptor.link, sample: sample)
        frame.merge([
            "outputBlocked": outputBlocked(),
            "admission": admission.rawValue, "trusted": trusted, "posting": posting,
            "enableNonce": ticket.value, "layer": engine.layer, "mode": engine.mode, "enabled": enabled, "accessibility": access,
            "sources": sources, "source": config.source, "sound": config.sound, "ime": config.ime,
            "stopReady": stopCheck.ready, "tested": verified, "review": voice.reviewing, "voice": voice.dictating,
            "memo": voice.recording, "language": Copy.language, "step": config.step, "problem": error
        ] as [String:Any]) { _, new in new }
        return frame
    }

    private func receive(_ action: String, _ value: String) {
        checkOutputOwner()
        if action == "ready" { nextInventory = 0; return }
        guard dashboard.window.isKeyWindow || action == "pause" else { return }
        if voice.reviewing && ["hide", "step", "skip", "enable"].contains(action) { return }
        switch action {
        case "enable":
            refreshPermissions()
            guard admission.accept(value, ticket: &ticket) else { return }
            drain()
            enabled = true
            toDesktop()
        case "pause": pause()
        case "hide":
            guard enabled else { return }
            toDesktop()
        case "focus":
            dashboard.show()
            focusChanged()
            refreshPermissions()
        case "bluetooth":
            if let page = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                NSWorkspace.shared.open(page)
            }
        case "accessibility":
            refreshPermissions()
            guard !access else { return }
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            if !trusted { _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) }
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case "pulse":
            guard connected, !outputBlocked(), !suspended, !inGame, !retiring else { notice("noPulse"); return }
            if descriptor.link == "usb" {
                guard let id = backend.physicalSession, testWiredGrips?(id) == true else { notice("noPulse"); return }
            } else if !backend.pulse(locality: "default") { notice("noPulse") }
        case "quit":
            // The containing application may still be in use by another controller.
            pause()
            dashboard.window.close()
        case "playMemo": voice.playMemo()
        case "saveMemo": voice.saveMemo()
        case "discardMemo": voice.discardMemo()
        case "source","ime","sound","step","skip","language":
            var next = config
            switch action {
            case "source":
                guard !voice.recording, value.isEmpty || sources.contains(where: { $0["id"] == value }) else { return }
                next.source = value
            case "language":
                guard ["zh-Hans", "en"].contains(value) else { return }
                next.language = value
            case "ime": next.ime = value == "true"
            case "sound": next.sound = value == "true"
            default:
                guard let step = Int(value),
                      next.navigate(to: step, skip: action == "skip", tested: verified) else { return }
                pause()
            }
            do {
                try store.save(next)
                config = next
                error = ""
                if action == "language" { applyLanguage() }
            }
            catch { self.error = Copy["config"] }
        default: break
        }
    }
}
