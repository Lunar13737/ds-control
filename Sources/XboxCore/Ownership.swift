import PAL

/// The desktop is armed by a fully neutral snapshot from the selected session.
/// Call reset on every source/focus change. Emergency recognition precedes admission.
package struct NeutralGate {
    package private(set) var armed = false
    package init() {}
    package mutating func reset() { armed = false }

    package mutating func admit(_ s: ControllerSample) -> Bool {
        guard [s.lx, s.ly, s.rx, s.ry].allSatisfy({ (-1...1).contains($0) }),
              (0...1).contains(s.lt), (0...1).contains(s.rt) else {
            armed = false
            return false
        }
        if !armed {
            armed = s.buttons.isEmpty && s.lt < 0.2 && s.rt < 0.2
                && s.lx * s.lx + s.ly * s.ly <= 0.10 * 0.10
                && s.rx * s.rx + s.ry * s.ry <= 0.12 * 0.12
        }
        return armed
    }
}

/// Only outputs accepted by our sink are eligible for release. The host serializes
/// calls and does not arm a replacement session while cleanup is outstanding.
package final class OwnershipLedger {
    package init() {}
    package private(set) var held: [String] = []
    private var retiringAt: Double?
    private var attempt = 0
    private static let retry = [0.050, 0.150, 0.500]
    package var draining: Bool { retiringAt != nil }
    package var faulted: Bool { draining && attempt >= Self.retry.count }

    @discardableResult
    package func submit(_ intent: Intent, now: Double, send: (Intent) -> Bool) -> Bool {
        guard !draining else { return false }
        switch intent {
        case let .down(key):
            if held.contains(key) { return true }
            guard send(intent) else { return false }
            held.append(key)
        case let .up(key):
            guard let index = held.lastIndex(of: key) else { return true }
            guard send(intent) else {
                // The failed up *was* the first attempt. Retire other owners
                // immediately but keep this one for the scheduled retry.
                retire(now: now, skipping: key, send: send)
                return false
            }
            held.remove(at: index)
        case let .tap(key):
            let parts = key.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
            guard let base = parts.last, !base.isEmpty, !held.contains(base),
                  parts.dropLast().allSatisfy({ ["cmd", "ctrl", "option", "shift"].contains($0) })
            else { return false }
            // A switcher step borrows an already-held command key. Only the
            // modifiers acquired here are released when the tap ends.
            let fresh = parts.filter { !held.contains($0) }
            for part in fresh {
                guard submit(.down(part), now: now, send: send) else {
                    drain(now: now, send: send)
                    return false
                }
            }
            for part in fresh.reversed() {
                guard submit(.up(part), now: now, send: send) else { return false }
            }
        default:
            return send(intent)
        }
        return true
    }

    package func drain(now: Double, send: (Intent) -> Bool) {
        guard !draining, !held.isEmpty else { return }
        retire(now: now, skipping: nil, send: send)
    }

    private func retire(now: Double, skipping key: String?, send: (Intent) -> Bool) {
        retiringAt = now
        attempt = 0
        release(skipping: key, send: send)
    }

    private func release(skipping key: String?, send: (Intent) -> Bool) {
        for index in held.indices.reversed() {
            let name = held[index]
            if name != key && send(.up(name)) { held.remove(at: index) }
        }
        if held.isEmpty { retiringAt = nil }
    }

    /// A delayed tick never replays a burst of releases. No new deadlines
    /// are created by duplicate drains or by repeated loss notifications.
    package func tick(now: Double, send: (Intent) -> Bool) {
        guard let start = retiringAt, !faulted, now >= start + Self.retry[attempt] else { return }
        attempt += 1
        release(skipping: nil, send: send)
    }
}

package enum GameDisposition: Equatable {
    case desktop, drain, waiting, force, handedBack, rearm
}

/// Every result except desktop inhibits new desktop output. The retiring
/// session may still emit release events. A busy timeout forces cancellation,
/// never unconditional hand-back of a dirty ledger.
package struct GameHandoff {
    package init() {}
    private var entered: Double?
    private var nextCheck = 0.0

    package mutating func update(game: Bool, busy: Bool, now: Double) -> GameDisposition {
        guard game else {
            guard entered != nil else { return .desktop }
            entered = nil
            return .rearm
        }
        if entered == nil {
            entered = now
            nextCheck = now
        }
        guard busy else { return .handedBack }
        if let entered, now >= entered + 1.5 { return .force }
        guard now >= nextCheck else { return .waiting }
        nextCheck = now + 0.25
        return .drain
    }
}

/// A capture taken as the controller connects might already contain a
/// held chord. It must stop output but cannot establish physical readiness.
package struct StopCheck {
    private var neutral = NeutralGate()
    package var ready: Bool { neutral.armed && !held }
    private var held = false
    package private(set) var evidence: PresenceEvidence = .unknown

    package init() {}
    package mutating func observe(_ sample: ControllerSample) -> Bool {
        let ready = neutral.admit(sample)
        if sample.buttons.isSuperset(of: ["view","menu"]) {
            guard !held else { return false }
            held = true
            if ready { evidence = .localStopVerified }
            neutral.reset()
            return true
        }
        if ready { held = false }
        return false
    }
}

/// Resume only an uninterrupted physical connection. Never transfer an
/// in-flight gesture, a pending decision or an authorization to the next app.
package struct DesktopResume {
    private var endpoint: UInt64?
    package init() {}
    package mutating func leave(_ id: UInt64?, enabled: Bool) {
        endpoint = enabled ? id : nil
    }
    package mutating func consume(_ id: UInt64?) -> Bool {
        defer { endpoint = nil }
        return id != nil && id == endpoint
    }
}

/// A queued WebKit reply can only activate the page that requested it.
package struct EnableTicket {
    package private(set) var value = ""
    package init() {}
    package mutating func revoke() { value = "" }
    package mutating func update(eligible: Bool, issue: () -> String) {
        if !eligible { revoke() }
        else if value.isEmpty { value = issue() }
    }
    package mutating func consume(_ candidate: String) -> Bool {
        guard !value.isEmpty, candidate == value else { return false }
        revoke()
        return true
    }
}

/// One decision powers the visible action and the native ticket. A completed
/// controller test says nothing about this process's macOS permissions.
package enum DesktopAdmission: String {
    case paused, offline, accessibility, posting, stop, unlock, release, focus, ready

    package static func evaluate(blocked: Bool, connected: Bool, trusted: Bool, posting: Bool,
                                 tested: Bool, locked: Bool, armed: Bool, focused: Bool) -> Self {
        if blocked { return .paused }
        if !connected { return .offline }
        if !trusted { return .accessibility }
        if !posting { return .posting }
        if !tested { return .stop }
        if locked { return .unlock }
        if !armed { return .release }
        return focused ? .ready : .focus
    }

    package func refresh(_ ticket: inout EnableTicket, issue: () -> String) {
        ticket.update(eligible: self == .ready, issue: issue)
    }

    package func accept(_ reply: String, ticket: inout EnableTicket) -> Bool {
        guard self == .ready else { ticket.revoke(); return false }
        return ticket.consume(reply)
    }
}
