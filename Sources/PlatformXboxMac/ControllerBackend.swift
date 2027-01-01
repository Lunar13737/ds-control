import CoreHaptics
import Foundation
import GameController
import PAL

/// Owned by the application delegate on the main thread. Both the CLI observer
/// and the app exercise this same path. GC alone delivers controller events.
package final class XboxControllerBackend: ControllerBackend {
    package var onSample: (ControllerSample) -> Void = { _ in }
    package var onStatus: (String, String, String) -> Void = { _, _, _ in }

    private static let background = ControllerBackgroundLease(
        read: { GCController.shouldMonitorBackgroundEvents },
        write: { GCController.shouldMonitorBackgroundEvents = $0 }
    )
    private var notifications = [NSObjectProtocol]()
    private var monitor: Timer?
    private var controller: GCController?
    private var input: GCControllerLiveInput?
    private var subscribedToUnmapped = false
    private var previousDepth = 1
    private var previousQueue: DispatchQueue?
    private var registryID: UInt64?
    package var physicalSession: UInt64? { registryID }
    private var epoch = ControllerEpoch()
    private var status: (String, String, String)?
    private let pulses = ControllerPulses()
    private var check = DeliveryCheck()
    private var hadState = false
    private var running = false
    private var monitoring = false

    package init() {}

    package func start() {
        precondition(Thread.isMainThread)
        guard !running else { return }
        running = true
        let nc = NotificationCenter.default
        notifications.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) {
            [weak self] _ in self?.reconcile()
        })
        notifications.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) {
            [weak self] notification in
            guard let self, let device = notification.object as? GCController else { return }
            if device === self.controller {
                // Never wait for controllers() to update before cancelling a held key.
                self.detach()
                self.publish("xbox", "disconnected", "unknown")
            } else {
                self.reconcile()
            }
        })
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.reconcile() }
        monitor = timer
        RunLoop.main.add(timer, forMode: .common)
        reconcile()
    }

    package func stop() {
        precondition(Thread.isMainThread)
        guard running else { return }
        running = false
        monitor?.invalidate()
        monitor = nil
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
        detach()
        publish("xbox", "disconnected", "unknown")
        status = nil
    }

    deinit {
        if running { stop() }
    }

    private func publish(_ family: String, _ state: String, _ link: String) {
        if let status, status == (family, state, link) { return }
        status = (family, state, link)
        onStatus(family, state, link)
    }

    private static func isXbox(_ device: GCController) -> Bool {
        device.extendedGamepad is GCXboxGamepad || device.productCategory == GCProductCategoryXboxOne
    }

    // A background remap can change the available physical input view.
    // Never carry a successful View+Menu check over to another mapping.
    private func mappingIsCurrent(_ device: GCController) -> Bool {
        let hasUnmapped = device.input.unmapped != nil
        return subscribedToUnmapped == hasUnmapped &&
            (hasUnmapped || !device.physicalInputProfile.hasRemappedElements)
    }

    private func reconcile() {
        guard running else { return }
        let devices = GCController.controllers()
        let candidates = devices.filter(Self.isXbox)
        let inventory = ControllerInventory.current()
        guard let device = candidates.first,
              inventory.accepts(xboxCount: candidates.count, isSnapshot: device.isSnapshot) else {
            if controller != nil { detach() }
            if !candidates.isEmpty || inventory.microsoftIDs.count > 1 {
                publish("xbox", "conflict", "unknown")
            } else if let family = inventory.sonyFamily {
                // Visual family only. Never subscribe to, or send feedback to, another family.
                publish(family, "connected", inventory.sonyLink)
            } else {
                publish("xbox", "disconnected", "unknown")
            }
            return
        }

        if controller === device, registryID == inventory.target,
           GCController.shouldMonitorBackgroundEvents, mappingIsCurrent(device) {
            if let input, !check.consistent(with: Self.sample(input.capture())) {
                detach()
                publish("xbox", "conflict", "unknown")
            }
            return
        }
        if controller != nil {
            detach()
            publish("xbox", "disconnected", "unknown")
            // Let the next inventory pass attach from fresh state. The status
            // callback may itself stop or restart observation.
            return
        }
        let unmapped = device.input.unmapped
        let stream = unmapped ?? device.input
        guard (unmapped != nil || !device.physicalInputProfile.hasRemappedElements),
              stream.inputStateAvailableHandler == nil,
              let initial = Self.sample(stream.capture()) else {
            publish("xbox", "conflict", "unknown")
            return
        }

        Self.background.acquire()
        monitoring = true
        guard GCController.shouldMonitorBackgroundEvents else {
            detach()
            publish("xbox", "conflict", "unknown")
            return
        }
        controller = device
        input = stream
        subscribedToUnmapped = unmapped != nil
        registryID = inventory.target
        previousQueue = device.handlerQueue
        device.handlerQueue = .main
        previousDepth = stream.inputStateQueueDepth
        stream.inputStateQueueDepth = 64
        // Drain pre-admission edges. The host neutral gate must see all low
        // before accepting a new action. Never replay an edge across sessions.
        while stream.nextInputState() != nil {}
        let token = epoch.advance()
        hadState = false
        stream.inputStateAvailableHandler = { [weak self] _ in
            if Thread.isMainThread {
                self?.drain(token)
            } else {
                DispatchQueue.main.async { [weak self] in self?.drain(token) }
            }
        }
        publish("xbox", "connected", inventory.xboxLink)
        if epoch.accepts(token) {
            let current = Self.sample(stream.capture()) ?? initial
            check.received(current)
            onSample(current)
        }
    }

    private func drain(_ token: UInt64) {
        guard let controller, let input else { return }
        while epoch.accepts(token), let state = input.nextInputState() {
            // The first remapped event can arrive before the inventory timer.
            guard mappingIsCurrent(controller) else {
                detach()
                publish("xbox", "disconnected", "unknown")
                return
            }
            // A gap can hide a release or takeover chord. Fail closed rather
            // than advance a hold with a stale edge. Idle silence isn't loss.
            guard state.lastEventLatency <= 0.250,
                  (!hadState || state.changedElements() != nil),
                  let snapshot = Self.sample(state) else {
                detach()
                publish("xbox", "conflict", "unknown")
                return
            }
            hadState = true
            check.received(snapshot)
            onSample(snapshot)
        }
    }

    // Preserve per-element preferences. macOS must regain its own shortcuts
    // while the app is paused, while gaming and after the device is detached.
    private var gestures: [(GCControllerElement, GCControllerElement.SystemGestureState)] = []
    package func captureGestures(_ capture: Bool) {
        if !capture {
            for (element, previous) in gestures { element.preferredSystemGestureState = previous }
            gestures.removeAll()
        } else if gestures.isEmpty, let controller {
            for element in controller.physicalInputProfile.allElements where element.isBoundToSystemGesture {
                gestures.append((element, element.preferredSystemGestureState))
                element.preferredSystemGestureState = .disabled
            }
        }
    }

    private func detach() {
        captureGestures(false)
        epoch.advance()
        input?.inputStateAvailableHandler = nil
        input?.inputStateQueueDepth = previousDepth
        if let previousQueue { controller?.handlerQueue = previousQueue }
        previousQueue = nil
        input = nil
        subscribedToUnmapped = false
        controller = nil
        registryID = nil
        if monitoring {
            monitoring = false
            Self.background.release()
        }
        pulses.disconnect()
    }

    private static let names: [(GCButtonElementName, String)] = [
        (.a, "a"), (.b, "b"), (.x, "x"), (.y, "y"),
        (.leftShoulder, "lb"), (.rightShoulder, "rb"),
        (.leftThumbstickButton, "l3"), (.rightThumbstickButton, "r3"),
        (.options, "view"), (.menu, "menu")
    ]

    private static func sample(_ state: GCControllerInputState) -> ControllerSample? {
        guard let left = state.dpads[.leftThumbstick], let right = state.dpads[.rightThumbstick],
              let pad = state.dpads[.directionPad],
              let lt = state.buttons[.leftTrigger]?.pressedInput,
              let rt = state.buttons[.rightTrigger]?.pressedInput else { return nil }
        var pressed = Set<String>()
        for (name, key) in names {
            guard let button = state.buttons[name] else { return nil }
            if button.pressedInput.isPressed { pressed.insert(key) }
        }
        if state.buttons[.home]?.pressedInput.isPressed == true { pressed.insert("guide") }
        if state.buttons[.share]?.pressedInput.isPressed == true { pressed.insert("share") }
        if pad.up.isPressed { pressed.insert("up") }
        if pad.down.isPressed { pressed.insert("down") }
        if pad.left.isPressed { pressed.insert("left") }
        if pad.right.isPressed { pressed.insert("right") }
        let axes = [left.xAxis.value, left.yAxis.value, right.xAxis.value, right.yAxis.value]
        guard axes.allSatisfy({ (-1...1).contains($0) }), (0...1).contains(lt.value),
              (0...1).contains(rt.value) else { return nil }
        return ControllerSample(buttons: pressed, lx: Double(axes[0]), ly: Double(axes[1]),
                                rx: Double(axes[2]), ry: Double(axes[3]),
                                lt: Double(lt.value), rt: Double(rt.value))
    }

    private static let localities: [String: GCHapticsLocality] = [
        "default": .default, "all": .all, "handles": .handles, "triggers": .triggers,
        "leftHandle": .leftHandle, "rightHandle": .rightHandle,
        "leftTrigger": .leftTrigger, "rightTrigger": .rightTrigger
    ]

    package var hapticLocalities: [String] {
        guard let haptics = controller?.haptics else { return [] }
        return Self.localities.compactMap { haptics.supportedLocalities.contains($1) ? $0 : nil }.sorted()
    }

    package func pulse() {
        _ = pulse(locality: "default")
    }

    package var hapticDiagnostics: [String: Any] { pulses.diagnostics }

    /// An accepted pattern does not imply perceived vibration or mechanical resistance.
    @discardableResult package func pulse(locality: String, intensity: Double = 0.25,
                                          sharpness: Double = 0.5, duration: Double = 0.10) -> Bool {
        precondition(Thread.isMainThread)
        let haptics = running ? controller?.haptics : nil
        return pulses.play(locality, intensity: intensity, sharpness: sharpness, duration: duration,
                           wired: status?.2 == "usb", supported: haptics == nil ? [] : hapticLocalities) { name, interrupted in
            guard let target = Self.localities[name], let engine = haptics?.createEngine(withLocality: target) else { return nil }
            let motor = name == "leftHandle" || name == "rightHandle"
            if !motor {
                engine.playsHapticsOnly = true
                engine.isAutoShutdownEnabled = true
            }
            engine.stoppedHandler = { reason in DispatchQueue.main.async { interrupted(.stopped(reason.rawValue)) } }
            engine.resetHandler = { DispatchQueue.main.async { interrupted(.reset) } }
            return .init(start: { try engine.start() }, stop: { engine.stop(completionHandler: nil) }, make: { effect in
                guard !engine.isMutedForHaptics else { return nil }
                // With individual handle engines the locality selects the physical
                // motor. Drive its amplitude directly, without a frequency filter.
                var parameters = [CHHapticEventParameter(parameterID: .hapticIntensity,
                                                         value: motor ? 1 : Float(effect.intensity))]
                if !motor {
                    parameters.append(CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(effect.sharpness)))
                }
                let event = CHHapticEvent(eventType: .hapticContinuous, parameters: parameters,
                                          relativeTime: 0, duration: effect.duration)
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                let player = try engine.makePlayer(with: pattern)
                return .init(start: { finished in
                    if motor {
                        let level = CHHapticDynamicParameter(parameterID: .hapticIntensityControl,
                                                            value: Float(effect.intensity), relativeTime: 0)
                        try player.sendParameters([level], atTime: CHHapticTimeImmediate)
                    }
                    try player.start(atTime: CHHapticTimeImmediate)
                    engine.notifyWhenPlayersFinished { error in
                        let code = (error as NSError?)?.code
                        DispatchQueue.main.async { finished(code) }
                        return .leaveEngineRunning
                    }
                }, stop: { try player.stop(atTime: CHHapticTimeImmediate) })
            })
        }
    }

    package func stopPulse() { pulses.stop() }
}

/// One short, finite pulse at a time. An engine belongs to one locality of
/// one admitted controller. All callbacks enter here on the main thread.
final class ControllerPulses {
    struct Effect {
        let intensity, sharpness, duration: Double
    }
    enum Interruption { case stopped(Int), reset }
    struct Engine {
        let start: () throws -> Void
        let stop: () -> Void
        let make: (Effect) throws -> Player?
    }
    struct Player {
        let start: (@escaping (Int?) -> Void) throws -> Void
        let stop: () throws -> Void
    }
    typealias Open = (String, @escaping (Interruption) -> Void) -> Engine?
    private let now: () -> Double
    private var engines: [String: (id: Int, engine: Engine)] = [:]
    private var players: [String: Player] = [:]
    private var serial = 0, generation = 0
    private var requests = 0, accepted = 0, starts = 0, stops = 0, resets = 0, failures = 0
    private var cancellations = 0, early = 0, fallbacks = 0, errorCode = 0, stopReason = 0
    private var stage = "idle", failure = "", locality = ""
    private var intensity = 0.0, duration = 0.0, until = 0.0

    init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    /// Fixed categories and numbers only. Success means the player accepted
    /// the request. Core Haptics cannot confirm that a motor actually turned.
    var diagnostics: [String: Any] {
        ["requests": requests, "accepted": accepted, "failures": requests - accepted,
         "stage": stage, "lastFailure": failure, "errorCode": errorCode, "engineFailures": failures,
         "engineStarts": starts, "engineStops": stops, "engineResets": resets, "stopReason": stopReason,
         "stops": cancellations, "earlyStops": early, "lastLocality": locality, "fallbacks": fallbacks,
         "lastIntensity": intensity, "lastDurationMS": Int((duration * 1000).rounded())]
    }

    /// A wired Series controller can expose individual handles without the
    /// grouped locality. Keep explicit probes exact and leave triggers alone.
    private func routes(_ name: String, wired: Bool, supported: [String]) -> [[String]] {
        if name != "default" { return supported.contains(name) ? [[name]] : [] }
        // Some wired pads report successful grouped playback but stay silent.
        // Try their independent grip motors before the grouped engine.
        let handles = [["leftHandle", "rightHandle"], ["handles"]]
        let order = wired ? handles + [["default"]] : [["default"]] + handles
        return (order + [["all"]]).map { $0.filter(supported.contains) }.filter { !$0.isEmpty }
    }

    func play(_ name: String, intensity: Double, sharpness: Double, duration: Double,
              wired: Bool, supported: [String], open: Open) -> Bool {
        requests += 1
        guard intensity.isFinite, sharpness.isFinite, duration.isFinite, duration > 0, intensity > 0 else {
            stage = "invalid"; failure = stage; errorCode = 0; return false
        }
        let routes = routes(name, wired: wired, supported: supported)
        guard !routes.isEmpty else { stage = "unsupported"; failure = stage; errorCode = 0; return false }
        let effect = Effect(intensity: min(1, intensity), sharpness: min(1, max(0, sharpness)), duration: min(0.25, duration))
        stop()
        self.intensity = effect.intensity; self.duration = effect.duration
        let token = generation
        for (index, route) in routes.enumerated() {
            if index != 0 { fallbacks += 1 }
            // Prepare both before starting either: engine startup can exceed
            // the entire length of a short cue.
            let ready = route.compactMap { key in prepare(key, effect, open).map { (key, $0) } }
            for (key, player) in ready {
                do {
                    try player.start { [weak self] error in
                        guard let self, generation == token, players.removeValue(forKey: key) != nil else { return }
                        if let error { failed(key, "playback", error) }
                        else if players.isEmpty { stage = "finished" }
                    }
                    players[key] = player
                } catch { failed(key, "playerStart", (error as NSError).code) }
            }
            guard !players.isEmpty else { continue }
            locality = route.filter { players[$0] != nil }.joined(separator: "+")
            until = now() + effect.duration
            stage = "accepted"; accepted += 1
            return true
        }
        return false
    }

    private func prepare(_ key: String, _ effect: Effect, _ open: Open) -> Player? {
        if engines[key] == nil {
            serial += 1
            let id = serial
            guard let engine = open(key, { [weak self] event in
                // A stop/reset from a retired engine must not remove the new one.
                guard let self, engines[key]?.id == id else { return }
                engines[key] = nil; players[key] = nil
                switch event {
                case .stopped(let reason): stops += 1; stopReason = reason; stage = "engineStopped"
                case .reset: resets += 1; stage = "engineReset"
                }
            }) else { failed(key, "create"); return nil }
            do { try engine.start() }
            catch { engine.stop(); failed(key, "engineStart", (error as NSError).code); return nil }
            starts += 1
            engines[key] = (id, engine)
        }
        do {
            guard let player = try engines[key]?.engine.make(effect) else { failed(key, "muted"); return nil }
            return player
        } catch { failed(key, "makePlayer", (error as NSError).code); return nil }
    }

    private func failed(_ key: String, _ operation: String, _ code: Int = 0) {
        failures += 1; stage = operation; failure = operation; errorCode = code; locality = key
        if let old = engines.removeValue(forKey: key) { old.engine.stop(); stops += 1 }
    }

    func stop() {
        generation &+= 1
        guard !players.isEmpty else { return }
        cancellations += 1
        if now() < until { early += 1 }
        stage = "stopped"
        let current = players
        players.removeAll()
        for (key, player) in current {
            do { try player.stop() }
            catch { failed(key, "playerStop", (error as NSError).code) }
        }
    }

    func disconnect() {
        stop()
        for channel in engines.values { channel.engine.stop(); stops += 1 }
        engines.removeAll()
    }
}
