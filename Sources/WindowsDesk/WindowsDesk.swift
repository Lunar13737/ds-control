// The runtime put onto Windows: the controller drives this desktop. What ds-pad's main,
// Desktop.swift and ConnectionLifecycle.swift are on macOS; everything it decides is DSRuntime's, everything it does
// PlatformWindows'. Engine only, except where said. ONE-APP 2.2: what both systems do with the controller is DSApp's
// (ControllerWiring, DesktopHosts, PadSession); here is this system's side of it, and how Windows reaches a dictation program.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PlatformWindows
import VoiceCoil
import WinSDK

package final class WindowsDesk {
    package let desk: DesktopControl
    package var connection: ConnectionRuntime { pad.connection }
    package let foreground: ConfiguredForeground
    package let output: PadOutput
    package let pad: PadSession
    var feedback: DesktopFeedback { pad.feedback }
    private let audio: WindowsPadAudio
    /// XP-302, D4: the controller's microphone as a USB microphone, when usbip-win2 is installed.
    private var usbMicrophone: WindowsUSBIPMicrophone?, usbFollow: Cancellation?, voiceKeyboard: WindowsUSBIPKeyboard?
    /// The tap that ends a dictation and still waits for the last words goes out now.
    private var endVoice: () -> Void = {}

    package init(engine: any EngineLoop, clock: any EngineClock, hid: HIDConnection, injector: any InputInjector, screens: any Screens,
                 session: any SessionEvents, apps: WindowsApps, configuration: Configuration, notice: @escaping (String) -> Void = { print($0) },
                 tell: @escaping (_ title: String, _ text: String) -> Void = { print("⚠️ \($0)：\($1)") }) {
        // Starting a program or bringing a window forward waits for that program: not on the engine.
        let outside = DispatchQueue(label: "ds-control.apps", qos: .userInitiated)
        let pointer = PointerOutput(injector: injector, clock: clock, bounds: {
            let union = screens.all.reduce(CGRect.null) { $0.union($1.frame) }
            return union.isNull ? CGRect(x: 0, y: 0, width: 1920, height: 1080) : union
        })
        pointer.permitted = { session.isActive }
        pointer.crossed = { Handoff.shared.crossed(location: $0, dx: $1, dy: $2) }
        pointer.unitsPerPoint = { screens.screen(at: $0)?.unitsPerPoint ?? 1 }
        var made: DesktopControl!
        let output = PadOutput.app(connection: { hid })
        self.output = output
        foreground = ConfiguredForeground(apps)
        var audio: WindowsPadAudio!, known: (app: RunningApp, details: HandBack.App)?
        let controller = ControllerParts(
            hid: { hid }, output: output, desk: { made }, foreground: foreground,
            details: {
                guard let app = apps.current else { return nil }
                if known?.app != app { known = (app, ConfiguredForeground.details(app)) }
                return known?.details
            },
            coils: { synth in
                let made = WindowsPadAudio { frames, coilLeft, coilRight, left, right in
                    synth.render(frames: frames, coilLeft: coilLeft, coilRight: coilRight, audioLeft: left, audioRight: right)
                }
                audio = made
                return .init(start: { try made.start() }, running: { made.running })
            }, microphoneAllowed: { WindowsPrivacy.microphone == "authorized" },
            peer: WindowsHandoff.peer(pointer: pointer, injector: injector, screens: screens, engine: engine))
        controller.wire()
        self.audio = audio
        let reader = WindowsScrollBar()
        let parts = DeskParts(
            open: { target in
                guard let item = Self.item(target) else { return false }
                // Our own script is waited for: not in the way of the next thing to open.
                (WindowsApps.isOwnScript(item) ? DispatchQueue.global(qos: .userInitiated) : outside).async {
                    guard !apps.open(item) else { return }
                    let name = item.split(whereSeparator: { "\\/".contains($0) }).last.map(String.init) ?? item
                    tell(L10n.t("app.input.open.error", ["target": name]), item)
                }
                return true
            },
            media: { key in
                let key = Self.media(key)
                try? injector.submit([.key(key, down: true, modifiers: [], report: .key), .key(key, down: false, modifiers: [], report: .key)])
            },
            lockScreen: { _ in LockWorkStation() },
            switchWindow: .here({ outside.async { _ = apps.switchWindow(forward: true) }; return true }),
            dictationAllowed: .absent(because: "no system device has to be ready first: a program records from the microphone it is set to, and the lock moves the default one"),
            scrollBar: { reader.read(at: $0, vertical: $1, $2) })
        let host = InputHost.app(parts, output: output, desk: { made })
        let surroundings = InputSurroundings(foreground: apps, session: session) { exited in apps.onExit { _ in exited() } }
        let coordinator = InputCoordinator(
            configuration: configuration, keyboard: KeyOutput(configuration: configuration, injector: injector), host: host, surroundings: surroundings,
            target: { apps.current.map { .init(pid: $0.processID, launch: $0.startedAt) } }, sessionAvailable: { session.isActive },
            optionsScheduler: .on(engine, clock: clock))
        made = DesktopControl(host: .app(parts, output: output, scroll: { pointer.scroll(dx: $0, dy: $1) }, location: { injector.pointerLocation }),
                              coordinator: { coordinator }, pointer: { pointer })
        desk = made
        // The key of the user's own dictation program. One this keyboard does not have (Fn, the default) is no key here.
        let voiceKey: () -> Configuration.KeyPlan? = { [unowned made] in
            made!.session.configuration.macros["dictation"].flatMap { $0.mode == .hold && !KeyOutput.keys(of: $0).isEmpty ? $0 : nil }
        }
        // 2026-12-22: Doubao 1.2 answers the start through rpc.dll but no longer records from it, and skips injected
        // keys. A key pressed on DS Control's own USB keyboard (usbip-win2, as the controller's microphone) is a real
        // key to it: the maintainer saw its voice bar. Both voice actions press their configured keys there; without
        // that keyboard they are injected, which other dictation programs take.
        let voiceKeyboard: WindowsUSBIPKeyboard? = WindowsUSBIPMicrophone.installed ? WindowsUSBIPKeyboard() : nil
        if let voiceKeyboard, voiceKeyboard.start() { voiceKeyboard.attach() }
        self.voiceKeyboard = voiceKeyboard
        /// Presses or releases a chord; true when it went out on the USB keyboard, where its release goes too.
        let press: ([Key], Bool, Bool) throws -> Bool = { keys, down, onKeyboard in
            if down || onKeyboard, let voiceKeyboard, voiceKeyboard.press(keys, down) { return true }
            if !down, onKeyboard { return true }      // the keyboard went away, and its keys with it
            var held: InputModifiers = []
            for key in down ? keys : keys.reversed() {
                let modifier = KeyOutput.modifier(for: key)
                if let modifier { if down { held.insert(modifier) } else { held.remove(modifier) } }
                try injector.submit([.key(KeyOutput.systemKey(key)!, down: down, modifiers: held, report: modifier == nil ? .key : .modifierChange)])
            }
            return false
        }
        // 2026-12-23: what stops Doubao is said on the screen; a hold that does nothing looks like a broken controller.
        let help: (DoubaoHelp, [Key]) -> Void = { why, keys in
            let said = why.text(keys)
            print("豆包：\(why.rawValue)（\(keys.map(\.name).joined(separator: "+"))）")
            HapticEvents.shared.emit(WebCue.deny.event)
            tell(said.title, said.text)
        }
        let before: ([Key]?, [Key], DoubaoKeys) -> DoubaoHelp? = { own, theirs, doubao in
            .before(own: own, doubao: theirs, enabled: doubao.enabled, driver: WindowsUSBIPMicrophone.installed, keyboard: voiceKeyboard?.ready ?? false)
        }
        /// Doubao listening only while it is the chosen input method shows no wave when another one is.
        let expectWave: (DoubaoKeys, [Key], @escaping () -> Bool) -> Void = { doubao, keys, still in
            guard doubao.everywhere == false else { return }
            _ = engine.schedule(after: 1) { if still(), !DoubaoKeys.recording { help(.onlyItself, keys) } }
        }
        // Over Hop the sound is a cushion and a network behind the button (USBIPMicrophone).
        let usb = WindowsUSBIPMicrophone.installed ? WindowsUSBIPMicrophone() : nil
        let tail: () -> Int = { hid.transport == .remote ? Int((usb?.behind ?? 0) * 1000) + 60 : 0 }
        var heldOnKeyboard = false
        // Without a key of its own the hold is Doubao's, as Doubao is set now.
        let voiceOutput = VoiceKeyOutput(plan: { voiceKey() ?? DoubaoKeys.current().map { .init(chord: $0.hold, mode: .hold, source: .win) } }) { plan, down in
            heldOnKeyboard = try press(KeyOutput.keys(of: plan), down, heldOnKeyboard) && down
        }
        // The toggle action's own keys (right Alt+Space here by default), for a combo and for the note panel alike. A tap is
        // as long as a hand's, off the input loop: the press brings its release, and a tap that follows waits for it.
        let taps = DispatchQueue(label: "ds-control.voice-toggle")
        var ending: (wait: Cancellation, tap: () -> Void)?                          // the engine's
        let finish: (_ keysUp: Bool) -> Void = { keysUp in
            if let last = ending { ending = nil; last.wait.cancel(); last.tap() }
            if keysUp { taps.sync {} }                                              // before others go down, or the program ends
        }
        endVoice = { finish(true) }
        let toggle: (Bool) throws -> Void = { [unowned made] down in
            guard down else { return }
            let ended = ending != nil                                               // then this one starts, though the program still records
            finish(false)
            usb?.away(hid.transport == .remote)
            var keys = made!.session.configuration.macros["dictation_toggle"].map(KeyOutput.keys) ?? []
            if let doubao = DoubaoKeys.current() {
                // The key as it ships stands for Doubao's own, whatever that is set to; one chosen here stays.
                let own = keys == DoubaoKeys().toggle ? nil : keys
                if let why = before(own, doubao.toggle, doubao) { help(why, doubao.toggle); throw why }
                keys = own ?? doubao.toggle
                if own == nil, !DoubaoKeys.recording { expectWave(doubao, keys) { true } }
            }
            guard !keys.isEmpty else { throw VoiceKeyOutput.Error.unbound }
            let tap = { taps.async {
                let onKeyboard = (try? press(keys, true, false)) ?? false
                print("切换语音：\(keys.map(\.name).joined(separator: "+"))\(onKeyboard ? "" : "（没有语音键盘，按键是模拟的）")")
                Thread.sleep(forTimeInterval: 0.06)
                _ = try? press(keys, false, onKeyboard)
                Thread.sleep(forTimeInterval: 0.04)
            } }
            // The tap that ends it comes after the last words, while the microphone is still open (`BluetoothCapture.needTail`).
            let wait = DoubaoKeys.recording && !ended ? min(1500, tail()) : 0
            guard wait > 0 else { return tap() }
            ending = (engine.schedule(after: Double(wait) / 1000) { finish(false) }, tap)
        }
        // XP-310: a Doubao before 1.2 also starts through its own interface; later ones answer that they did and record nothing.
        let older = WindowsDoubao().flatMap { ($0.version ?? "").compare("v1.2", options: .numeric) == .orderedAscending ? $0 : nil }
        let doubaoSaid: (WindowsDoubao.Failure?) -> Void = { failure in
            guard let failure else { return }
            engine.post { notice("⚠️ " + L10n.t("app.desktopVoice.doubao.error", ["reason": "\(failure)"])) }
        }
        enum Holding { case keys, interface }
        var holding: Holding?, holds = 0
        let hold: (Bool) throws -> Void = { down in
            guard down else {
                switch holding {
                case .keys: try voiceOutput.send(false)
                case .interface: older?.stop(doubaoSaid)
                case nil: break                                                     // it never went down
                }
                holding = nil                                                       // not after a failed release: it is tried again
                return
            }
            finish(true)
            usb?.away(hid.transport == .remote)     // before the program begins to listen
            let own = voiceKey().map(KeyOutput.keys)
            if let doubao = DoubaoKeys.current() {
                if let why = before(own, doubao.hold, doubao) {
                    if why != .off, own == nil, let older { holding = .interface; older.start(doubaoSaid); return }
                    help(why, doubao.hold); throw why
                }
                holds += 1
                let this = holds
                if own == nil { expectWave(doubao, doubao.hold) { holding != nil && holds == this } }
            }
            holding = .keys
            try voiceOutput.send(true)
        }
        let voiceLevel = WindowsVoiceLevel()
        pad = PadSession(
            parts: AppParts(controller: controller, voice: .init(
                hold: hold, holdable: { voiceKey() != nil || WindowsDoubao.installed() != nil }, toggle: toggle,
                prepareDictation: { $0() },
                meter: .init(start: { voiceLevel.start() }, stop: { voiceLevel.stop() }, level: { voiceLevel.level }, configure: { voiceLevel.loudness.apply($0) }), tail: tail,
                bluetooth: ControllerMicrophone.shared.region, usbMicrophone: { WindowsHandoff.usbMicrophone($0) },
                helper: .absent(because: "Windows has no audio plug-in: DS Control's USB microphone is fed from this program's own capture"))),
            options: LaunchOptions(arguments: Configuration.launchArguments, app: true), configuration: configuration, say: notice)
        ControllerMicrophone.shared.inUse = { hid.transport?.viaPlugin == true }
        if let usb {
            // One microphone however the controller is connected: a program that was set to it keeps hearing it.
            usbMicrophone = usb
            ControllerMicrophone.shared.listen { usb.write($0) }
            var follow = USBIPFollow()
            usbFollow = engine.schedule(after: 1, repeating: 2) {
                usb.wired(hid.transport == .usb)
                switch follow.tick(controller: hid.transport != nil, serve: { usb.start() }) {
                case .attach: usb.attach { status in let connected = usb.attached; engine.post { follow.ended(status, connected: connected) } }
                case .detach: usb.detach()
                case nil: break
                }
            }
        }
    }

    /// Whether Windows has DS Control's own USB keyboard now.
    var voiceKeyboardReady: Bool { voiceKeyboard?.ready ?? false }
    package func start() { connection.start() }
    /// Everything that is down comes up; nothing goes down any more.
    /// After the connection has stopped.
    package func stop() { endVoice(); audio.stop() }

    /// What the shell is asked to open; nil for an application of the other system.
    static func item(_ target: String) -> String? {
        switch OpenTarget(target) {
        case .app(let id) where !AppRef.isPrefixed(id): return OpenTarget.onWindows(id)
        case .app(let id): return AppRef.isElsewhere(id, on: .win) ? nil : String(id.dropFirst(AppRef.winPrefix.count))
        // A path from a Mac ("/Applications") names nothing here.
        case .file(let path): return Paths.isMacPath(path) ? nil : Paths.expandingTilde(path)
        case .url(let address): return address
        }
    }
    /// Scan codes of the keys every multimedia keyboard has.
    static func media(_ key: MediaKey) -> InputKey {
        switch key {
        case .volume_up: InputKey(name: "AudioVolumeUp", code: 0xE030)
        case .volume_down: InputKey(name: "AudioVolumeDown", code: 0xE02E)
        case .volume_mute: InputKey(name: "AudioVolumeMute", code: 0xE020)
        case .media_play: InputKey(name: "MediaPlayPause", code: 0xE022)
        case .media_next: InputKey(name: "MediaTrackNext", code: 0xE019)
        case .media_prev: InputKey(name: "MediaTrackPrevious", code: 0xE010)
        }
    }
}

/// The application in front under the name the configuration has for it: a running application has several names on
/// Windows, and a setting may use any of them.
package struct ConfiguredForeground: ForegroundApp {
    private let apps: any ForegroundApp
    package init(_ apps: any ForegroundApp) { self.apps = apps }

    package static func named(_ app: RunningApp, in configuration: Configuration = .live) -> RunningApp {
        var app = app
        if app.processID == Int32(bitPattern: GetCurrentProcessId()) { app.id = Configuration.selfApp }
        else {
            app.id = AppRef.key(for: app.names, in: configuration.apps.keys, on: .win)
                ?? AppRef.key(for: app.names, in: configuration.handBack.keys, on: .win) ?? AppRef.winPrefix + app.id
        }
        return app
    }
    package var current: RunningApp? { apps.current.map { Self.named($0) } }
    package func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation { apps.onChange { app in changed(app.map { Self.named($0) }) } }

    /// As the hand-back rules see it. Windows programs name no category; a Steam game is known by its folder.
    package static func details(_ app: RunningApp) -> HandBack.App {
        let program = app.names.first { $0.hasPrefix("path:") }.map { String($0.dropFirst(5)).lowercased().replacingOccurrences(of: "\\", with: "/") }
        let configuration = Configuration.live
        let choice = AppRef.key(for: app.names, in: configuration.handBack.keys, on: .win)
        let isSteam = program.map { $0.hasSuffix("/steam.exe") || $0.hasSuffix("/steamwebhelper.exe") } ?? false
        let own = app.processID == Int32(bitPattern: GetCurrentProcessId())
        return .init(bundleID: own ? Configuration.selfApp : choice ?? (isSteam ? HandBack.steam : AppRef.winPrefix + app.id), category: nil, executable: program)
    }
}

