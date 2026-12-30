// The audio seam, with the corrections XP-008 measured on Windows.
//
// What the system gives the app about sound: the voice-coil stream of a USB controller, the microphones, the
// controller's speaker over USB, the system's default input, the optional virtual devices for a Bluetooth controller,
// the link rhythm and the privileged helper behind them. What is played, when, and to whom is the shared code's
// (DSAudio, DSRuntime, VoiceCoil); over Bluetooth the coil, speaker and microphone go as HID reports, packed and coded
// in the shared layer (DSProtocol, PadCodec), and the platform only writes them on the PrecisionTicker's beat.
//
// macOS: Core Audio and AVFoundation (PlatformMac), and the root helper with its HAL plug-in (Drivers/BluetoothAudio).
// Windows: WASAPI, Media Foundation, and for the virtual devices usbip-win2 (decision D4).

import Foundation

// MARK: - Voice coils (USB)

/// One pull of the coil stream: `frames` samples into each of the four channels, on the platform's audio thread. The
/// callback must not wait on a lock or allocate. Channels 3 and 4 of the controller are the left and right coil
/// (XP-008: measured on Windows, as on macOS); 1 and 2 are the headphone jack / speaker.
public typealias CoilRender = (_ frames: Int, _ coilLeft: UnsafeMutablePointer<Float>, _ coilRight: UnsafeMutablePointer<Float>,
                               _ audioLeft: UnsafeMutablePointer<Float>, _ audioRight: UnsafeMutablePointer<Float>) -> Void

/// Why a coil stream did not open, in the platform's own words kept as a code.
public enum CoilAudioError: Error, Equatable, Sendable {
    /// No four-channel output of this controller (not on USB, or on Bluetooth only: there is no audio endpoint then).
    case noDevice
    case notEnoughChannels(Int)
    /// The system refused; its own status code.
    case system(Int32)
}

/// What the stream is doing, for the status page and the self-check.
public struct CoilAudioState: Equatable, Sendable {
    public var running: Bool
    /// The rate the platform pulls at (the system's mix format; the app does not choose it).
    public var sampleRate: Double
    /// The share of the app's own volume-mixer slot (Windows): 1 is full. XP-008: this slot DOES scale the coils
    /// (0.5 gave half the motion, 0 none), unlike the endpoint's volume and mute. nil where the system has no such slot.
    public var sessionVolume: Double?
    public init(running: Bool, sampleRate: Double, sessionVolume: Double? = nil) {
        self.running = running; self.sampleRate = sampleRate; self.sessionVolume = sessionVolume
    }
}

/// `CoilAudioOut`: the coil stream of the controller on USB.
///
/// Contract (design §3.4 with XP-008):
/// - The platform pulls `render` on its audio thread. macOS: the system's (AVAudioEngine). Windows: event-driven
///   WASAPI in shared mode opens no thread for you; the platform starts one and registers it with MMCSS "Pro Audio"
///   (without it, a loaded machine left the queue one period short 6 times a minute).
/// - Use the system's mix format (Windows: 4 channels, 48 kHz, 32-bit float, mask 0x33), never exclusive mode.
/// - Default buffer (Windows: 22 ms, period 10 ms). The low-latency stream (`IAudioClient3`, 2 ms period) is an option,
///   not the default, and cannot take `AUDCLNT_STREAMFLAGS_NOPERSIST`.
/// - Keep the stream open while the controller is in use (opening takes ~31 ms idle, up to a quarter second loaded),
///   and close it after a while idle: an open stream keeps the machine from sleeping on its own (XP-009).
/// - Find the endpoint from the USB HID interface's ContainerId. The Bluetooth interface of the same controller has a
///   different ContainerId (XP-008), so a Bluetooth handle never finds it.
/// - Neither read nor change the system's endpoint volume and mute: they do not reach the coils. Read the app's own
///   volume-mixer slot when the stream opens (`state.sessionVolume`); when it is not 1, set it back or tell the user.
/// - While the Bluetooth link is alive the coils go over Bluetooth: an endpoint and a running stream do not mean the
///   USB coils move (XP-008: after Bluetooth use, USB ran without error and the coils stayed still).
/// - Report the device going away (`onGone`), once, on any thread.
public protocol CoilAudioOut: AnyObject {
    var state: CoilAudioState { get }
    /// Opens (or reopens) the stream for the controller whose USB HID interface is `container` (nil: the first
    /// four-channel controller output, as macOS always did).
    func start(container: String?, render: @escaping CoilRender) throws
    func stop()
    var onGone: () -> Void { get set }
}

// MARK: - Microphones and speaker

/// An audio input the system lists. `id` is the platform's handle for this run (Core Audio's `AudioDeviceID`; on
/// Windows an index the platform keeps for the endpoint's id string); `uid` stays the same across runs.
public struct AudioInputDevice: Equatable, Hashable, Sendable {
    public let id: UInt32
    public let uid: String
    public let name: String
    public init(id: UInt32, uid: String, name: String) { self.id = id; self.uid = uid; self.name = name }
}

/// A program that records now, and the input it records from (`AudioInputDevice.id`).
public struct AudioInputUse: Equatable, Hashable, Sendable {
    public let program: Int32, device: UInt32
    public init(program: Int32, device: UInt32) { self.program = program; self.device = device }
}

/// An audio output the system lists: its id, the same across runs (Core Audio's device UID; the endpoint id on Windows),
/// and its name as the system's sound settings show it.
public struct AudioOutputDevice: Equatable, Hashable, Sendable {
    public let uid: String
    public let name: String
    public init(uid: String, name: String) { self.uid = uid; self.name = name }
}

/// `MicCapture`: PCM and level from the controller's microphone or the system's default input.
///
/// macOS: AudioQueue and Core Audio. Windows: WASAPI capture in the system's format (XP-008: 480-frame packets every
/// 10 ms, levels normal). The controller's mute button and light are the app's own work on both systems (an output
/// report), not the system's.
public protocol MicCapture: AnyObject {
    /// Starts delivering 48 kHz mono float samples from `device` (nil: the system default) on any thread.
    func start(device: AudioInputDevice?, samples: @escaping ([Float]) -> Void) throws
    func stop()
    var running: Bool { get }
}

/// `SpeakerOut`: the controller's own speaker, over USB.
///
/// macOS: Core Audio. Windows: channel 2 of the controller's playback endpoint, after the output report that switches
/// the sound to the speaker (XP-008: channel 1 is not heard; the jack takes channel 2 back). Over Bluetooth the speaker
/// is HID reports (`BluetoothSpeaker` in DSAudio); with only Bluetooth there is no endpoint at all. The speaker's
/// loudness is the output report's `report[6]` (0x64 loudest, about 1 dB a step, silent at 0x30 and below): the
/// system's volume and mute do not reach it, so the app gives its own slider.
public protocol SpeakerOut: AnyObject {
    /// Plays 48 kHz mono samples; false when there is no USB speaker now.
    func play(_ samples: [Float]) -> Bool
    func stop()
    var playing: Bool { get }
}

/// `AudioEncode`: PCM to a compressed file (m4a). macOS: AVFoundation. Windows: Media Foundation.
/// The other way is `AudioDecode` (AudioDecode.swift); WAV needs neither.
public protocol AudioEncode: Sendable {
    /// Writes 48 kHz mono `samples` to `url` as AAC in an m4a container.
    func m4a(_ samples: [Float], rate: Double, to url: URL) throws
}

// MARK: - The system's default input

/// `DefaultInputPin`: read, set and watch the system's default input device (the microphone lock, design VOICE R1).
///
/// macOS: Core Audio's `kAudioHardwarePropertyDefaultInputDevice`. Windows: `IPolicyConfig::SetDefaultEndpoint`
/// (not documented, used everywhere), for the "default" and "default communications" roles both. XP-008: a USB
/// controller becomes the system's default playback AND recording device when plugged in, so the lock matters there too.
///
/// Every call may block for a long time (macOS: coreaudiod answers nobody for a minute or two after it restarts):
/// callers run them off the main thread, as `MicrophoneLock` does.
public protocol DefaultInputPin: AnyObject {
    /// Every device with at least one input channel.
    func inputDevices() -> [AudioInputDevice]
    func defaultInput() -> UInt32?
    /// 0 on success, otherwise the system's status.
    func setDefaultInput(_ id: UInt32) -> Int32
    /// Every program that records now, this one too, and from what; no sound is read for it. Empty when the system does not say.
    func inputUses() -> [AudioInputUse]
    /// Calls `changed` on `queue` whenever the default input or the device list changes.
    func watch(on queue: DispatchQueue, _ changed: @escaping () -> Void)
}

// MARK: - Bluetooth: virtual devices, link rhythm, privileged helper

/// What the virtual devices' clients need now (the system's apps recording from, or playing to, the controller).
public struct AudioLease: Equatable, Sendable {
    public var microphone: Bool
    public var speaker: Bool
    public init(microphone: Bool, speaker: Bool) { self.microphone = microphone; self.speaker = speaker }
    public static let none = AudioLease(microphone: false, speaker: false)
}

/// `VirtualAudioDevices` (optional capability): the Bluetooth controller's microphone and speaker as system audio
/// devices. macOS: the HAL plug-in "DualSense Microphone" / "DualSense Speaker", fed through the root helper's shared
/// region. Windows: usbip-win2 and an in-app USB/IP server presenting a UAC1 microphone (decision D4, not built).
///
/// The region's rings are plain memory: the app writes decoded microphone PCM and reads speaker PCM; the sample
/// clocks are the plug-in's. Calls come from the HID thread (microphone) and the sender (speaker).
public protocol VirtualAudioDevices: AnyObject {
    /// The clients' needs, as they change (main thread).
    var onLease: (AudioLease) -> Void { get set }
    /// Starts a microphone session; its start time on the plug-in's clock.
    func micBegin() -> UInt64
    /// When the plug-in last delivered microphone audio to a client.
    func micPulled() -> UInt64
    func micWrite(_ pcm: UnsafePointer<Float>, _ frames: UInt32)
    func speakerAvailable() -> UInt32
    func speakerRead(_ out: UnsafeMutablePointer<Float>, _ frames: UInt32) -> UInt32
    func speakerSkip()
    /// Whether a Bluetooth controller is there to serve the devices (they show silence otherwise).
    func setPresence(_ bluetooth: Bool)
}

/// `LinkTuning`: the radio rhythm a Bluetooth controller needs while audio flows (macOS: the 7.5 ms connection
/// interval, asked through the root helper). Windows sets no such thing from an app: an implementation may do nothing.
/// The rhythm actually seen is watched by `LinkRhythmWatch` (DSRuntime), not trusted from here.
public protocol LinkTuning: AnyObject {
    func setLink(fast: Bool)
    /// Holds the peer-to-peer radio (AirDrop / Handoff) down while two machines are linked; false gives it back.
    func quietRadio(_ on: Bool)
}

/// The privileged helper's self-check, in the order it is looked at. The same codes on every system, so the page and
/// the logs name them alike.
public enum HelperCheck: String, Equatable, Sendable, CaseIterable {
    case ok
    /// No helper installed for this copy of the app.
    case missing
    /// The installed helper is not the one this app carries: its self-update did not happen.
    case helperDiffers
    /// The audio plug-in or driver is not in place.
    case pluginMissing
    /// The audio plug-in or driver is another version than the one this app carries.
    case pluginDiffers
    /// Installed as it should be, but the helper does not answer.
    case notAnswering
}

/// `PrivilegedHelper`: the part that needs an administrator once (macOS: a launch daemon in
/// /Library/PrivilegedHelperTools installed with one password prompt; Windows: the installer's service, XP-012).
/// The app never runs elevated itself. What it is asked to do is in `VirtualAudioDevices` and `LinkTuning`.
public protocol PrivilegedHelper: AnyObject {
    /// The installed files compared with this app's own (reads files only; off the main thread).
    func checkFiles() -> HelperCheck
    /// Whether the helper answers now.
    var connected: Bool { get }
    /// Installs or repairs it: asks the user for an administrator once.
    func install()
    /// Asks the helper to restart the system's audio service; false when it is not connected.
    func restartAudio() -> Bool
}
