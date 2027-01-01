// The controller at work, whole, with nothing of a system behind it: PadSession and the hosts of the input rules on fakes.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import HandoffProtocol
import PAL
import PALTesting
import VoiceCoil

/// Everything a system hands over, on fakes: reports go in at the bottom, and what is written to the controller comes out.
final class PadRig {
    let injector = FakeInjector(), clock = VirtualLoop(), session = FakeSession(), pads = FakeHID()
    let apps = FakeDesktopApps(installed: [.init(id: "editor", name: "Editor")])
    var loudness: Float?, tail = 0, metering = false, said: [String] = [], held: [Bool] = [], toggled: [Bool] = [], usb: [String] = [], take: (([Float]) -> Void)?
    /// What the scroll bar under the pointer answers, and the events played on the coils.
    var bar: Double?, asked = 0, played: [String] = []
    private(set) var pad: PadSession!, desk: DesktopControl!, output: PadOutput!
    var feedback: DesktopFeedback { pad.feedback }
    private let kept = (AppEngine.loop, AppEngine.clock, Configuration.live, HapticEvents.shared.playCoils)

    /// What `ControllerParts.wire()` points at the controller: put back, so that a later test in the same process finds it as
    /// it was, and nothing asks for a desktop that is gone.
    private let wired = (handoff: Handoff.system, usage: UsageRuntime.system, control: UsageRuntime.control, light: LightFeedback.environment,
                         indicators: LightFeedback.indicators, stored: TriggerCalibration.stored, store: TriggerCalibration.store,
                         confirm: PhysicalConfirm.shared.environment, stillness: AgentStillnessGuard.shared.environment,
                         stops: RecordingStops.shared.log, microphone: RecordingStops.microphoneAllowed)

    init(arguments: [String] = [], configuration: Configuration = .shipped) {
        AppEngine.loop = clock; AppEngine.clock = clock
        Configuration.live = configuration
        let clock = clock, session = session, apps = apps, injector = injector
        let hid = HIDConnection(system: HIDSystem(pads))
        let output = PadOutput.app(connection: { hid })
        self.output = output
        let pointer = PointerOutput(injector: injector, clock: clock, bounds: { CGRect(x: 0, y: 0, width: 1920, height: 1080) })
        let peer = PeerParts(link: { _ in nil }, name: { "test" }, bounds: { .zero }, warp: { _ in }, releaseMouseButtons: {}, addresses: { [] })
        let controller = ControllerParts(
            hid: { hid }, output: output, desk: { [unowned self] in desk }, foreground: apps, details: { nil },
            coils: { _ in .init(start: {}, running: { true }) }, microphoneAllowed: { true }, peer: peer)
        controller.wire()
        HapticEvents.shared.playCoils = { _, _ in true }
        let parts = DeskParts(open: { _ in false }, media: { _ in }, lockScreen: { _ in }, switchWindow: .absent(because: "a test"),
                              dictationAllowed: .absent(because: "a test"),
                              scrollBar: { [unowned self] _, _, answer in asked += 1; answer(bar) })
        let coordinator = InputCoordinator(
            configuration: .builtIn, keyboard: KeyOutput(injector: injector), host: .app(parts, output: output, desk: { [unowned self] in desk }),
            surroundings: .init(foreground: apps, session: session, appExited: { _ in Cancellation {} }),
            target: { .init(pid: 1, launch: 1) }, sessionAvailable: { session.isActive }, optionsScheduler: .on(clock, clock: clock))
        desk = DesktopControl(host: .app(parts, output: output, scroll: { pointer.scroll(dx: $0, dy: $1) }, location: { CGPoint(x: 5, y: 5) }),
                              coordinator: { coordinator }, pointer: { pointer })
        pad = PadSession(parts: AppParts(controller: controller, voice: .init(
            hold: { [unowned self] in held.append($0) }, holdable: { true }, toggle: { [unowned self] in toggled.append($0) },
            prepareDictation: { $0() },
            meter: .init(start: { [unowned self] in metering = true }, stop: { [unowned self] in metering = false },
                         level: { [unowned self] in metering ? loudness : nil }, configure: { _ in }), tail: { [unowned self] in tail },
            bluetooth: .none, usbMicrophone: { [unowned self] take in
                self.take = take; usb.append("open")
                return Cancellation { [unowned self] in usb.append("closed") }
            }, helper: .absent(because: "a test"))),
            options: LaunchOptions(arguments: ["--gap-ms", "10"] + arguments, app: true), configuration: configuration, say: { [unowned self] in said.append($0) })
        pad.connection.start()
    }
    /// A pad whose controls a test presses; its reports reach the controller plugged in.
    private(set) lazy var controller: FakePad = {
        let pad = FakePad()
        pad.deliver = { [unowned self] in pads.deliver(1, $0) }
        return pad
    }()
    func report(more: UInt8 = 0) {
        var bytes = controller.bytes
        bytes[10] |= more
        pads.deliver(1, HIDInputReport(reportID: 1, bytes: bytes, transport: .usb))
    }
    func plugIn() { pads.attach(id: 1); report() }
    func close() {
        pad.connection.stop()
        (AppEngine.loop, AppEngine.clock, Configuration.live, HapticEvents.shared.playCoils) = kept
        Handoff.system = wired.handoff; UsageRuntime.system = wired.usage; UsageRuntime.control = wired.control
        LightFeedback.environment = wired.light; LightFeedback.indicators = wired.indicators
        TriggerCalibration.stored = wired.stored; TriggerCalibration.store = wired.store
        PhysicalConfirm.shared.environment = wired.confirm; AgentStillnessGuard.shared.environment = wired.stillness
        RecordingStops.shared.log = wired.stops; RecordingStops.microphoneAllowed = wired.microphone
    }
    /// The last whole report written: the light's three bytes together, and R2's effect.
    var light: Int { (pads.writes.last { $0.bytes[2] & 0x04 != 0 }?.bytes[45...47]).map { $0.reduce(0) { $0 + Int($1) } } ?? -1 }
    var rightTrigger: UInt8 { pads.writes.last?.bytes[11] ?? 0 }
}
