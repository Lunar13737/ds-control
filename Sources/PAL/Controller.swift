/// A normalized snapshot. Positive Y points up. No touch, motion or Sony report fields.
package struct ControllerSample: Codable, Equatable {
    package var buttons: Set<String>
    package var lx, ly, rx, ry, lt, rt: Double
    package init(buttons: Set<String> = [], lx: Double = 0, ly: Double = 0,
                 rx: Double = 0, ry: Double = 0, lt: Double = 0, rt: Double = 0) {
        self.buttons = buttons
        self.lx = lx; self.ly = ly; self.rx = rx; self.ry = ry
        self.lt = lt; self.rt = rt
    }
}

package enum PresenceEvidence: Equatable {
    case unknown, localStopVerified
}

package struct ControllerCapabilities: Codable, Equatable {
    package var hasTouchpad = false, hasIMU = false, hasAdaptiveTriggers = false
    package var hasVoiceCoil = false, hasBuiltinMic = false, hasLightbar = false
    package var hapticLocalities: [String] = []
    package init() {}
}

package struct ControllerDescriptor: Equatable {
    package var family, state, link: String
    package var capabilities = ControllerCapabilities()
    package init(family: String, state: String, link: String) {
        self.family = family; self.state = state; self.link = link
    }
}

package protocol ControllerFeedbackSink: AnyObject {
    func pulse()
}

package protocol ControllerBackend: ControllerFeedbackSink {
    var onSample: (ControllerSample) -> Void { get set }
    var onStatus: (String, String, String) -> Void { get set }
    func start()
    func stop()
}

/// Explicit unsupported provider for hosts without the macOS input adapter.
package final class UnavailableControllerBackend: ControllerBackend {
    package var onSample: (ControllerSample) -> Void = { _ in }
    package var onStatus: (String, String, String) -> Void = { _, _, _ in }
    package init() {}
    package func start() { onStatus("xbox", "unavailable", "unknown") }
    package func stop() {}
    package func pulse() {}
}
