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
    private var pulseEngine: CHHapticEngine?
    private var pulsePlayer: CHHapticPatternPlayer?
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
        publish("xbox", "connected", "ble")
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

    private func detach() {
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
        stopPulse()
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
        "default": .default, "leftHandle": .leftHandle, "rightHandle": .rightHandle,
        "leftTrigger": .leftTrigger, "rightTrigger": .rightTrigger
    ]

    package var hapticLocalities: [String] {
        guard let haptics = controller?.haptics else { return [] }
        return Self.localities.compactMap { haptics.supportedLocalities.contains($1) ? $0 : nil }.sorted()
    }

    package func pulse() {
        _ = pulse(locality: "default")
    }

    /// Explicit H7 probe only. A true result means that Core Haptics accepted
    /// the pattern. It conveys neither perceived vibration nor trigger resistance.
    @discardableResult package func pulse(locality: String) -> Bool {
        precondition(Thread.isMainThread)
        guard running, let device = controller else { return false }
        reconcile()
        guard controller === device, let target = Self.localities[locality],
              let haptics = device.haptics, haptics.supportedLocalities.contains(target),
              let engine = haptics.createEngine(withLocality: target) else { return false }
        stopPulse()
        pulseEngine = engine
        do {
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.25),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
            ], relativeTime: 0, duration: 0.10)
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            try engine.start()
            let player = try engine.makePlayer(with: pattern)
            pulsePlayer = player
            try player.start(atTime: CHHapticTimeImmediate)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak engine] in
                if self?.pulseEngine === engine { self?.stopPulse() }
            }
            return true
        } catch {
            stopPulse()
            return false
        }
    }

    private func stopPulse() {
        try? pulsePlayer?.stop(atTime: CHHapticTimeImmediate)
        pulsePlayer = nil
        pulseEngine?.stop(completionHandler: nil)
        pulseEngine = nil
    }
}
