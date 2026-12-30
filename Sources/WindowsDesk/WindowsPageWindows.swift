// The windows of the interface's floating pages on Windows (`PageWindows`, PAL): WindowsOverlay, with its answers on the engine.
import DSApp
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformWindows
import WinSDK

package final class WindowsPageWindows: PageWindows {
    private let engine: WindowsEngineLoop, environment: WindowsWebEnvironment, resources: AppResources
    package let screens: any Screens
    package init(engine: WindowsEngineLoop, environment: WindowsWebEnvironment, resources: AppResources, screens: any Screens) {
        self.engine = engine; self.environment = environment; self.resources = resources; self.screens = screens
    }
    package var pointer: CGPoint? { WindowsOverlay.pointer }
    package var working: Screen? {
        var frame = RECT()
        guard let front = GetForegroundWindow(), GetWindowRect(front, &frame) else { return nil }
        return screens.screen(at: CGPoint(x: Double(frame.left + frame.right) / 2, y: Double(frame.top + frame.bottom) / 2))
    }
    package func onFront(_ changed: @escaping () -> Void) -> Any {
        let engine = engine
        return WindowsFront(interface: environment.interface) { engine.post { changed() } }
    }
    package var reduceMotion: Bool {
        var moving: WindowsBool = true
        SystemParametersInfoW(UINT(SPI_GETCLIENTAREAANIMATION), 0, &moving, 0)
        return !moving.boolValue
    }
    package func panel(_ spec: PagePanelSpec, _ events: PagePanelEvents) -> any PagePanel {
        let engine = engine, resources = resources, size = (Int32(spec.size.width), Int32(spec.size.height))
        let panel = Panel(engine, "dscontrol://app/" + spec.page, events)
        let clear = spec.card == nil ? WindowsPanelWindow.Clear(solid: spec.solid, handle: spec.handle) : nil
        let card = spec.card.map { WindowsPanelWindow.Card(margin: Int32($0.margin), least: (Int32($0.least.width), Int32($0.least.height))) }    // the system rounds it
        panel.window = WindowsPanelWindow(environment: environment, title: spec.title, size: size, events: .init(
            message: { [weak panel] data in engine.post { panel?.message(data) } }, resource: { WindowsAppWindow.answer(resources, $0) },
            terminated: { engine.post { events.ended() } }, closing: { engine.post { events.closing() } }, moved: { frame in engine.post { events.moved(frame) } }), clear: clear, card: card)
        return panel
    }
    package func overlay(_ page: String, size: CGSize, shadow: Bool, pressed: ((CGPoint) -> Void)?, loaded: @escaping () -> Void) -> any PageWindow {
        let engine = engine, resources = resources
        return Overlay(engine, WindowsOverlay(environment: environment, url: "dscontrol://app/" + page, size: size, pressed: pressed.map { pressed in { at in engine.post { pressed(at) } } },
                                              resource: { WindowsAppWindow.answer(resources, $0) }, loaded: { engine.post { loaded() } }))
    }

    package func group(_ page: String, part: String, _ events: PageGroupEvents) -> any PageGroup {
        let engine = engine, resources = resources
        return Group(engine, screens, WindowsOverlayGroup(environment: environment, url: "dscontrol://app/" + page, part: "dscontrol://app/" + part,
                                                 resource: { WindowsAppWindow.answer(resources, $0) }, events: .init(
            message: { message in
                nonisolated(unsafe) let said = message
                engine.post { events.message(said) }
            }, loaded: { engine.post { events.loaded() } }, ended: { engine.post { events.ended() } })))
    }

    /// The parts lie in one window over each screen: here is where each is, told to the page together.
    private final class Group: PageGroup {
        private let engine: WindowsEngineLoop, screens: any Screens, group: WindowsOverlayGroup
        private var over: [(screen: Screen, overlay: WindowsOverlay, seen: Bool)] = [], spots: [String: Spot] = [:], changed: Set<String> = [], loaded = false
        init(_ engine: WindowsEngineLoop, _ screens: any Screens, _ group: WindowsOverlayGroup) { self.engine = engine; self.screens = screens; self.group = group }

        func load(_ scripts: [String], parts names: [String]) {
            let now = screens.all
            for (_, overlay, _) in over.dropFirst(now.count) { overlay.close() }
            over = now.enumerated().map { index, screen in
                let overlay = index < over.count ? over[index].overlay : group.overlay(first: index == 0)
                overlay.place(screen.frame, scale: screen.unitsPerPoint)
                return (screen, overlay, false)
            }
            spots = Dictionary(uniqueKeysWithValues: names.map { name in (name, Spot { [weak self] in self?.change(name) }) })
            changed = []; loaded = !over.isEmpty
            // 128: Chromium draws no shadow wider, so that is how the glow has looked here; the page works it out itself now.
            group.load(scripts, over.map(\.overlay), begin: PageCall.json([names, over.count, 128]).map { "window.__dsOver?.(...\($0))" } ?? "")
        }
        func unload() { loaded = false; changed = []; spots.values.forEach { $0.seen = false }; for index in over.indices { over[index].seen = false }; group.unload() }
        func run(_ script: String, _ answer: ((Data?) -> Void)?) {
            settle()
            guard loaded, let page = over.first?.overlay else { answer?(nil); return }
            page.run(script, answer.map { answer in { [engine] value in engine.post { answer(value) } } })
        }
        func spot(_ name: String) -> (any PageSpot)? { spots[name] }
        func close() { unload(); over.forEach { $0.overlay.close() }; over = [] }

        /// Several change together: the page is told once.
        private func change(_ name: String) {
            guard loaded else { return }
            if changed.isEmpty { engine.post { [weak self] in self?.settle() } }
            changed.insert(name)
        }
        private func settle() {
            guard loaded, !changed.isEmpty else { return }
            var places: [String: [[Double]]] = [:]
            for name in changed {
                guard let spot = spots[name] else { continue }
                places[name] = !spot.seen ? [] : over.enumerated().filter { $1.screen.frame.intersects(spot.frame) }.map { index, one in
                    let frame = one.screen.frame, unit = one.screen.unitsPerPoint
                    return [Double(index), (spot.frame.minX - frame.minX) / unit, (spot.frame.minY - frame.minY) / unit, spot.frame.width / unit, spot.frame.height / unit]
                }
            }
            changed = []
            if let arguments = PageCall.json([places]) { over.first?.overlay.run("window.__dsPut?.(...\(arguments))") }
            for index in over.indices {
                let seen = spots.values.contains { $0.seen && $0.frame.intersects(over[index].screen.frame) }
                // Each time: a menu that opened since lies on top.
                if seen { over[index].overlay.show() } else if over[index].seen { over[index].overlay.hide() }
                over[index].seen = seen
            }
        }
    }
    private final class Spot: PageSpot {
        var frame = CGRect.zero, seen = false
        private let changed: () -> Void
        init(_ changed: @escaping () -> Void) { self.changed = changed }
        func put(_ frame: CGRect, scale: Double) { self.frame = frame; changed() }
        func appear() { seen = true; changed() }
        func rise() { if seen { changed() } }
        func vanish() { if seen { seen = false; changed() } }
    }

    private final class Overlay: PageWindow {
        private let engine: WindowsEngineLoop
        let overlay: WindowsOverlay
        init(_ engine: WindowsEngineLoop, _ overlay: WindowsOverlay) { self.engine = engine; self.overlay = overlay }
        func load(_ scripts: [String]) { overlay.load(scripts) }
        func unload() { overlay.unload() }
        func run(_ script: String, _ answer: ((Data?) -> Void)?) {
            guard let answer else { overlay.run(script); return }
            overlay.run(script) { [engine] value in engine.post { answer(value) } }
        }
        func put(_ frame: CGRect, scale: Double) { overlay.place(frame, scale: scale) }
        func animate(_ path: @escaping @Sendable (Double) -> PageWindowLook?, _ done: @escaping () -> Void) {
            overlay.animate({ path($0).map { ($0.frame, $0.alpha) } }) { [engine] in engine.post { done() } }
        }
        func fade(_ alpha: Double) { overlay.fade(alpha) }
        func appear() { overlay.show() }
        func rise() { overlay.rise() }
        func vanish() { overlay.hide() }
        func close() { overlay.close() }
    }

    private final class Panel: PagePanel {
        private let engine: WindowsEngineLoop, url: String, events: PagePanelEvents
        var window: WindowsPanelWindow!
        init(_ engine: WindowsEngineLoop, _ url: String, _ events: PagePanelEvents) { self.engine = engine; self.url = url; self.events = events }

        func load(_ scripts: [String]) {
            window.load(url, filter: "dscontrol://*", scripts: scripts + [
                // Esc closes the panel, unless something in the page or the input method has taken it.
                """
                window.addEventListener('keydown', event => { if (event.key === 'Escape' && !event.defaultPrevented && !event.isComposing && event.keyCode !== 229)
                  window.chrome.webview.postMessage({channel: 'memoEditor', id: 0, message: {type: 'cancel'}}) })
                """,
            ], loaded: { [engine, events] in engine.post { events.loaded() } })
        }
        func unload() { window.unload() }
        /// `{channel, id, message}` (ui/src/core/panelChannel.ts). Only the page's own document can post here.
        func message(_ data: Data) {
            guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], envelope["channel"] as? String == "memoEditor",
                  let id = envelope["id"] as? Int, let message = envelope["message"] as? [String: Any] else { return }
            if id == 0, message["type"] as? String == "cancel" { events.closing(); return }
            events.message(message) { [weak self] value, error in
                guard id > 0, let json = PageCall.json([id, value ?? NSNull(), error ?? NSNull()]) else { return }
                self?.window.run("window.__dsMemoReply?.(...\(json))")
            }
        }
        func run(_ script: String, _ answer: ((Data?) -> Void)?) {
            guard let answer else { window.run(script); return }
            window.run(script) { [engine] value in engine.post { answer(value) } }
        }
        /// The page's scale is its screen's: the browser follows that by itself.
        func put(_ frame: CGRect, scale: Double) { window.put(frame) }
        func fade(_ alpha: Double) { window.fade(alpha) }
        func animate(_ path: @escaping @Sendable (Double) -> PageWindowLook?, _ done: @escaping () -> Void) {
            window.animate({ path($0).map { ($0.frame, $0.alpha) } }) { [engine] in engine.post { done() } }
        }
        func appear() { window.present() }
        func rise() { window.rise() }
        func vanish() { window.hide() }
        func handBack() { window.handBack() }
        func focus() { window.focus() }
        var focused: Bool { window.focused }
        func dress(_ ground: PageGround) {
            func byte(_ value: Double) -> UInt8 { UInt8((max(0, min(1, value)) * 255).rounded()) }
            window.dress(paper: (byte(ground.red), byte(ground.green), byte(ground.blue)), dark: ground.dark)
        }
        func close() { window.close() }
    }
}
