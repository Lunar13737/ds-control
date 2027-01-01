// AppParts.swift — what one system hands to the application. Everything the application
// does is written once, in this module; what only a system can do is a part here.
//
// The rules that keep both systems complete:
// - No part has a default value, and no initializer here has a default argument: a new part does not compile on a system
//   until that system gives it.
// - What a system really does not have is `Part.absent(because:)`, with the reason, where the part is handed over.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import VoiceCoil

/// Something only one system may have. The reason is for whoever reads the wiring.
package enum Part<Value> {
    case here(Value), absent(because: String)
    package var value: Value? { if case .here(let value) = self { value } else { nil } }
}

package struct AppParts {
    package let controller: ControllerParts
    package let voice: VoiceParts
    package init(controller: ControllerParts, voice: VoiceParts) { self.controller = controller; self.voice = voice }
}

/// The controller, the desktop it drives and the other computer it may be lent to.
package struct ControllerParts {
    package let hid: () -> HIDConnection
    package let output: PadOutput
    package let desk: () -> DesktopControl
    /// The application in front, under the name the configuration has for it.
    package let foreground: any ForegroundApp
    /// The same as the rules for handing the controller back see it. Asked for at every report.
    package let details: () -> HandBack.App?
    /// The USB output that plays the voice coils.
    package let coils: (HapticSynth) -> VoiceCoilHaptics.Output
    package let microphoneAllowed: () -> Bool
    package let peer: PeerParts
    package init(hid: @escaping () -> HIDConnection, output: PadOutput, desk: @escaping () -> DesktopControl, foreground: any ForegroundApp,
                 details: @escaping () -> HandBack.App?, coils: @escaping (HapticSynth) -> VoiceCoilHaptics.Output,
                 microphoneAllowed: @escaping () -> Bool, peer: PeerParts) {
        self.hid = hid; self.output = output; self.desk = desk; self.foreground = foreground; self.details = details
        self.coils = coils; self.microphoneAllowed = microphoneAllowed; self.peer = peer
    }
}

/// What driving another computer, or being driven by one, needs of this one.
package struct PeerParts {
    package let link: (PeerLinkSettings) -> PeerLink?
    /// This computer's name, as the other one shows it.
    package let name: () -> String
    /// All screens together, in the coordinates the pointer moves in.
    package let bounds: () -> CGRect
    package let warp: (CGPoint) -> Void
    package let releaseMouseButtons: () -> Void
    /// This computer's own IPv4 addresses on real network interfaces.
    package let addresses: () -> [String]
    package init(link: @escaping (PeerLinkSettings) -> PeerLink?, name: @escaping () -> String, bounds: @escaping () -> CGRect,
                 warp: @escaping (CGPoint) -> Void, releaseMouseButtons: @escaping () -> Void, addresses: @escaping () -> [String]) {
        self.link = link; self.name = name; self.bounds = bounds; self.warp = warp
        self.releaseMouseButtons = releaseMouseButtons; self.addresses = addresses
    }
}

package struct VoiceParts {
    /// The key of the user's own dictation program goes down, and up again.
    package let hold: (Bool) throws -> Void
    /// Whether there is a key to hold.
    package let holdable: () -> Bool
    /// The key that turns dictation on and off, down and up.
    package let toggle: (Bool) throws -> Void
    /// Deliver the start of dictation once the destination can receive it.
    package let prepareDictation: (@escaping () -> Void) -> Void
    package let meter: VoiceMeter
    /// How long the controller's sound takes to the dictation program now, in ms: a dictation ends that much after the button.
    package let tail: () -> Int
    /// Where the sound of a Bluetooth controller's microphone goes.
    package let bluetooth: BluetoothAudioRegion
    /// Opens the controller's own USB microphone: 48 kHz mono, on any thread, until cancelled.
    package let usbMicrophone: (@escaping ([Float]) -> Void) throws -> Cancellation
    /// The program that carries the controller's sound to every other program.
    package let helper: Part<AudioHelperParts>
    package init(hold: @escaping (Bool) throws -> Void, holdable: @escaping () -> Bool, toggle: @escaping (Bool) throws -> Void,
                 prepareDictation: @escaping (@escaping () -> Void) -> Void, meter: VoiceMeter, tail: @escaping () -> Int,
                 bluetooth: BluetoothAudioRegion, usbMicrophone: @escaping (@escaping ([Float]) -> Void) throws -> Cancellation, helper: Part<AudioHelperParts>) {
        self.prepareDictation = prepareDictation
        self.hold = hold; self.holdable = holdable; self.toggle = toggle; self.meter = meter; self.tail = tail
        self.bluetooth = bluetooth; self.usbMicrophone = usbMicrophone; self.helper = helper
    }
}

package struct AudioHelperParts {
    /// A Bluetooth controller is there, or gone.
    package let presence: (Bool) -> Void
    package let quietRadio: (Bool) -> Void
    /// Starts it; it says when a program opens the controller's microphone or speaker.
    package let start: (_ lease: @escaping (_ microphone: Bool, _ speaker: Bool) -> Void) -> Void
    package init(presence: @escaping (Bool) -> Void, quietRadio: @escaping (Bool) -> Void, start: @escaping (@escaping (Bool, Bool) -> Void) -> Void) {
        self.presence = presence; self.quietRadio = quietRadio; self.start = start
    }
}

/// How loud the voice is, from this system's microphone, for the light that follows it. The sums are `VoiceLoudness`.
package struct VoiceMeter {
    package let start: () -> Void, stop: () -> Void
    /// nil while no microphone is open: the light breathes then.
    package let level: () -> Float?
    package let configure: (Configuration.Light) -> Void
    package init(start: @escaping () -> Void, stop: @escaping () -> Void, level: @escaping () -> Float?, configure: @escaping (Configuration.Light) -> Void) {
        self.start = start; self.stop = stop; self.level = level; self.configure = configure
    }
}

/// What the program was started with, most of it for development.
package struct LaunchOptions {
    /// The application; false for the Mac's bare command line, which has no page, no notes and no other computer.
    package let app: Bool
    /// `--test-feedback`: the light's colours and one cue, on every connection.
    package let testsFeedback: Bool
    /// `--show-level`: the voice's loudness as a bar of text.
    package let showsLevel: Bool
    /// `--button`: what one speaks with.
    package let voiceButton: String
    /// `--gap-ms`: between the two presses of a dictation that does not start with the touchpad.
    package let gap: Int
    package init(arguments: [String], app: Bool) {
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).flatMap { arguments.dropFirst($0 + 1).first } }
        self.app = app
        testsFeedback = arguments.contains("--test-feedback"); showsLevel = arguments.contains("--show-level")
        voiceButton = (value("--button") ?? "touchpad").lowercased(); gap = value("--gap-ms").flatMap { Int($0) } ?? 60
    }
    /// B9: whether the controller's input reaches the desktop at all this run. In the application a desktop that starts off is
    /// only off, and R3+R2, the menu and the page turn it on; the bare command line's `--no-desktop` is voice only for the whole run.
    package func routesInput(desktopAtLaunch: Bool) -> Bool { desktopAtLaunch || app }
}
