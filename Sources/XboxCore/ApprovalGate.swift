// Deliberately no .direct, scripting, typing, drag, or persistent permission.
// The entire set of permitted operations is a single signed scroll delta.
package final class ApprovalGate {
    private struct Request {
        let actions: [Int]
        let target: String
        let session: String
        let generation: Int
        let start: Double
        var index: Int?
        var armed = false
    }
    private var requestState: Request?
    package init() {}
    package var pending: Bool { requestState != nil }
    package var choice: Int? {
        guard let r = requestState, let i = r.index else { return nil }
        return r.actions[i]
    }

    @discardableResult
    package func request(_ mode: String, actions: [Int], target: String,
                         session: String, generation: Int, now: Double, trusted: Bool) -> Bool {
        // Reject competing/queued requests and invalidate any earlier approval.
        guard requestState == nil, trusted, now.isFinite, !session.isEmpty, !target.isEmpty,
              actions.allSatisfy({ $0 == 240 || $0 == -240 }),
              (mode == "confirm" && actions.count == 1)
                || (mode == "guide" && actions.count == 2 && Set(actions).count == 2)
        else { cancel(); return false }
        requestState = Request(actions: actions, target: target, session: session,
                               generation: generation, start: now, index: mode == "confirm" ? 0 : nil)
        return true
    }

    package func choose(_ delta: Int) {
        guard var r = requestState, r.actions.count == 2, delta == 1 || delta == -1 else { return }
        r.index = r.index.map { ($0 + delta + r.actions.count) % r.actions.count }
            ?? (delta == 1 ? 0 : r.actions.count - 1)
        r.armed = false
        requestState = r
    }

    /// Call for every frame, including neutral. Approval requires the selected
    /// prompt to have been visible with A released before a fresh local edge.
    package func decide(_ buttons: Set<String>, target: String, session: String, generation: Int,
                        now: Double, visible: Bool, trusted: Bool) -> Int? {
        guard var r = requestState, trusted, visible, r.target == target,
              r.session == session, r.generation == generation,
              now >= r.start, now < r.start + 60,
              buttons.isDisjoint(with: ["b", "view", "menu"]) else {
            cancel()
            return nil
        }
        if buttons.contains("a") {
            defer { cancel() }
            guard buttons == ["a"], r.armed, now > r.start else { return nil }
            return choice
        }
        r.armed = buttons.isEmpty && r.index != nil
        requestState = r
        return nil
    }

    package func cancel() { requestState = nil }
}

/// Cancellation and presentation are independent. A hidden response can
/// complete, but a cancelled generation can never append to a later session.
package final class AssistantRun {
    private var serial = 0
    package private(set) var busy = false
    package private(set) var visible = false
    package init() {}
    package func show() { visible = true }
    package func hide() { visible = false }
    package func begin() -> Int? {
        guard visible, !busy else { return nil }
        serial &+= 1
        busy = true
        return serial
    }
    @discardableResult
    package func finish(_ id: Int) -> Bool {
        guard busy, serial == id else { return false }
        busy = false
        return true
    }
    package func stop() {
        serial &+= 1
        busy = false
    }
}
