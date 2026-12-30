// MicrophoneNoticePage.swift — the small window of `MicrophoneNotice`: which microphone the dictation uses, and a button to
// hear no more of it. A little above the pointer, where the loadout opens too, over the program they speak into, which keeps
// the keyboard.
// Its page is there only while it is seen.
import DSAudio
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// On the engine.
package final class MicrophoneNoticePage {
    package static let size = CGSize(width: 440, height: 52)
    /// Between the pointer and the window, in points.
    package static let gap = 20.0
    private let windows: any PageWindows
    private var page: FloatingPage?, ready = false, said: [String: Any] = [:], frame = CGRect.zero
    package var quiet: () -> Void = {}

    package init(in windows: any PageWindows) { self.windows = windows }

    package func show(_ used: String, _ controller: String) {
        said = ["used": used, "controller": controller]
        guard page == nil else { if ready { stand() }; return }
        page = FloatingPage("microphone.html", size: Self.size, shadow: true, in: windows, pressed: { [weak self] in self?.pressed($0) }) { [weak self] in
            self?.ready = true
            self?.stand()
        }
    }
    package func hide() {
        guard let page else { return }
        guard ready else { drop(); return }
        fade(page, to: 0) { [weak self] in self?.drop() }
    }

    private func drop() { page?.window.hide(); page = nil; ready = false }
    private func stand() {
        guard let page, let (frame, scale) = Self.place(windows) else { return }
        page.call("window.__dsMicrophone?.show", said)
        if !up, page.look == nil { page.window.fade(0) }
        self.frame = frame
        page.window.put(frame, scale: scale)
        page.window.show()
        fade(page, to: 1)
    }
    private var up = false
    private func fade(_ page: FloatingPage, to end: Double, _ done: @escaping () -> Void = {}) {
        let from = page.look?.alpha ?? (up ? 1 : 0), time = ThemeScale.Motion.focus / 1000, frame = frame
        up = end > 0
        page.animate(for: time, { PageWindowLook(frame: frame, alpha: from + (end - from) * ThemeCurve.ease($0 / time)) }) { [weak page] in
            page?.window.fade(end)
            done()
        }
    }
    /// The page knows what stands there.
    private func pressed(_ at: CGPoint) {
        guard let page, let place = PageCall.json([Double(at.x), Double(at.y)]) else { return }
        page.window.run("window.__dsMicrophone?.press(...\(place)) ?? false") { [weak self] answer in
            if answer.map({ String(decoding: $0, as: UTF8.self) }) == "true" { self?.quiet() }
        }
    }

    /// Above the pointer; under it where there is no room above.
    static func place(_ windows: any PageWindows) -> (CGRect, Double)? {
        FloatingPage.place(size, pointer: windows.pointer, screens: windows.screens) { pointer, size, screen in
            let away = gap * screen.unitsPerPoint + size.height / 2
            return CGPoint(x: pointer.x, y: pointer.y + (pointer.y - away - size.height / 2 < screen.visibleFrame.minY ? away : -away))
        }
    }
}

extension MicrophoneNotice {
    /// Over the pages' windows, for the dictation of this connection.
    /// The connection keeps it.
    @discardableResult static func over(_ windows: any PageWindows, lock: MicrophoneLock, connection: ConnectionRuntime, transport: @escaping () -> ControllerTransport?, local: LocalStore) -> MicrophoneNotice {
        let page = MicrophoneNoticePage(in: windows)
        let notice = MicrophoneNotice(port: .init(
            uses: { lock.uses($0) }, device: { id in lock.devices.first { $0.id == id } }, controller: { lock.hearing(transport()) },
            quiet: { local.object(forKey: "micNoticeQuiet") as? [String] ?? [] }, setQuiet: { local.set($0.isEmpty ? nil : $0, forKey: "micNoticeQuiet") },
            cue: { HapticEvents.shared.emit($0) }, show: { page.show($0, $1) }, hide: { page.hide() }))
        page.quiet = { [weak notice] in notice?.quiet() }
        let started = connection.onVoiceStarted, stopped = connection.onVoiceStopped, lost = connection.onVoiceLost
        connection.onVoiceStarting = { notice.starting() }
        connection.onVoiceStarted = { started(); notice.started() }
        connection.onVoiceStopped = { stopped(); notice.ended() }
        connection.onVoiceLost = { lost(); notice.ended() }
        Configuration.observeLive { [weak notice] in notice?.configure(on: $0.dictation.micNotice) }
        return notice
    }
}
