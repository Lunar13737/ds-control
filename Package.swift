// swift-tools-version: 5.9
import PackageDescription

// XP-102: the targets are put together for the system the package is built on. `swift build` and `swift test` build
// every target in the package, so a target whose sources name macOS frameworks must not be in the package at all on
// Windows; an `#if` inside its sources is not enough.
//
// On macOS the package is what it was, plus the new modules below. On Windows it is the first list only.

// Built on every system. A target moves up here once it builds, and its tests pass, on Windows too; the same names are
// in scripts/xplat/portable-targets.json (Tests/XPlatRulesTests/PortableTargetsTests.swift keeps the two in step).
var targets: [Target] = [
    .target(name: "XboxCore", dependencies: ["PAL"]),
    .target(name: "AHAPConversion", path: "Sources/AHAPConversion"),
    // Opus v1.6.1, portable float build (scripts/vendor-opus.sh): the controller's Bluetooth mic and speaker codec.
    .target(
        name: "COpus", path: "Vendor/opus", exclude: ["COPYING", "VERSION.txt"],
        cSettings: [
            .define("OPUS_BUILD"), .define("USE_ALLOCA"), .define("HAVE_LRINT"), .define("HAVE_LRINTF"),
            .define("FLOAT_APPROX"), .headerSearchPath("celt"), .headerSearchPath("silk"),
            .headerSearchPath("silk/float"), .headerSearchPath("src"), .unsafeFlags(["-w"])
        ]
    ),
    // Bluetooth audio shared region (rings, wire helpers): the App's side here; the HAL plug-in compiles the same
    // files (Drivers/BluetoothAudio, scripts/package-app.sh). Elsewhere only the protocol helpers, which the codec needs.
    .target(name: "PadAudioShared", path: "Drivers/BluetoothAudio/shared"),
    // Upstream speaker encoder and gap-concealing microphone decoder over COpus.
    .target(name: "PadCodec", dependencies: ["COpus", "PadAudioShared"], path: "Drivers/BluetoothAudio/codec"),
    .executableTarget(name: "ds-haptic-convert", dependencies: ["AHAPConversion"], path: "Sources/ds-haptic-convert"),
    // The shared modules: the same code on macOS and Windows.
    // DSBase: locks, SHA-256 and HMAC, strict JSON, paths, atomic files, deterministic math (XP-103). The one shared
    // module that may branch on the system.
    .target(name: "DSBase", path: "Sources/DSBase"),
    .testTarget(name: "DSBaseTests", dependencies: ["DSBase"], path: "Tests/DSBaseTests", exclude: ["Fixtures"]),
    // DSProtocol: the DualSense byte protocol — reports in, reports out, CRC, the Bluetooth audio packets (XP-107).
    // PAL: the platform interfaces and their neutral types; PALTesting: a fake of each, the virtual loop, record and replay.
    .target(name: "PAL", dependencies: ["DSBase"], path: "Sources/PAL"),
    .target(name: "DSProtocol", dependencies: ["DSBase", "PAL", "VoiceCoil"], path: "Sources/DSProtocol"),
    // XP-107: the protocol's tests, and the fake controller system against the same reports.
    .testTarget(name: "DSProtocolTests", dependencies: ["DSProtocol", "PAL", "PALTesting", "VoiceCoil"], path: "Tests/DSProtocolTests"),
    .target(name: "PALTesting", dependencies: ["PAL", "DSBase"], path: "Sources/PALTesting"),
    // XP-106: the virtual loop, and the engine's contract against the virtual loop and this system's real one.
    .testTarget(name: "PALTests", dependencies: ["PAL", "PALTesting", "PlatformHost", "DSBase"], path: "Tests/PALTests"),
    // DSRuntime: everything the app does, with no system call in it. It gains its other dependencies (DSConfig,
    // VoiceCoil, …) as they become portable.
    .target(name: "DSRuntime", dependencies: ["DSBase", "DSProtocol", "PAL", "PlatformHost", "DSConfig", "VoiceCoil", "HandoffProtocol"], path: "Sources/DSRuntime"),
    // XP-119: the tests of what has moved into DSRuntime, run on every system.
    .testTarget(name: "DSRuntimeTests", dependencies: ["DSTesting", "DSRuntime", "DSConfig", "VoiceCoil", "PAL", "PALTesting", "DSBase", "DSProtocol", "HandoffProtocol", "DSAudio"], path: "Tests/DSRuntimeTests"),
    // XP-101: where system code may live (PlatformBoundaryTests). Depends on nothing, so it builds on every system.
    .testTarget(name: "XPlatRulesTests", path: "Tests/XPlatRulesTests", exclude: ["Fixtures"]),
    // XP-115: the handoff protocol (messages, frames, the session over PAL's PeerLink); the transports are the platforms'.
    .target(name: "HandoffProtocol", dependencies: ["DSBase", "DSConfig", "DSProtocol", "PAL"], path: "Sources/HandoffProtocol"),
    .testTarget(name: "HandoffProtocolTests", dependencies: ["HandoffProtocol", "PAL", "DSBase"], path: "Tests/HandoffProtocolTests", exclude: ["Fixtures"]),
    // XP-113: the Agent's view of another program's interface — elements, the reader of the interface tree over PAL's
    // UITreeTransport, the direction rules — apart from the system calls (PlatformMac's MacUITree on macOS).
    .target(name: "PickCore", dependencies: ["DSBase", "DSConfig", "DSProtocol", "DSRuntime", "PAL", "WebWire"], path: "Sources/PickCore"),
    .testTarget(name: "PickCoreTests", dependencies: ["DSTesting", "PickCore", "DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "PAL", "PALTesting", "VoiceCoil", "WebWire"], path: "Tests/PickCoreTests"),
    // XP-110: the audio orchestration — the Bluetooth microphone and speaker sessions, the microphone lock, Workshop's
    // audio, the helper's self-check rules — over PAL's audio seam; the devices and the codec are the platforms'.
    .target(name: "DSAudio", dependencies: ["PadAudioShared", "PadCodec", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "PAL", "WebWire", "VoiceCoil", "PickCore"], path: "Sources/DSAudio"),
    .testTarget(name: "DSAudioTests", dependencies: ["DSTesting", "DSAudio", "DSConfig", "DSRuntime", "DSProtocol", "PAL", "PALTesting", "DSBase", "VoiceCoil"], path: "Tests/DSAudioTests"),
    // ONE-APP: the application itself, put together once from the parts each system hands it (AppParts.swift).
    .target(name: "DSApp", dependencies: ["DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "HandoffProtocol", "PAL", "PickCore", "VoiceCoil", "WebWire"], path: "Sources/DSApp"),
    .testTarget(name: "DSAppTests", dependencies: ["DSTesting", "DSApp", "DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "PAL", "PALTesting", "PickCore", "VoiceCoil", "WebWire"], path: "Tests/DSAppTests"),
    // ONE-DEV 4.2: what the tests of the shared targets put them on, whole: a pad to press, a connection, a desktop, a page,
    // the Agent's pick service. Without XCTest, so that it is an ordinary target on every system.
    .target(name: "DSTesting", dependencies: ["DSApp", "DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "HandoffProtocol", "PAL", "PALTesting", "PickCore", "VoiceCoil", "WebWire", "COpus", "PadCodec"], path: "Sources/DSTesting"),
    // TSK-VIMIUM: frames between the browser extension (browser-extension/) and the app, and the Chrome native
    // messaging host that relays them (embedded in DS Control.app by scripts/package-app.sh).
    .target(name: "WebWire", dependencies: ["DSBase"], path: "Sources/WebWire"),
    // 音圈直驱（TSK-COIL，来自 research/voice-coil 的 TSK-PROTO）：合成、报告格式。说明见 docs/voice-coil/README.md。
    // XP-103: the two files that talk to the device (IOHID, Core Audio) are in PlatformMac.
    .target(name: "VoiceCoil", dependencies: ["DSBase"], path: "Sources/VoiceCoil"),
    .testTarget(name: "VoiceCoilTests", dependencies: ["VoiceCoil"], path: "Tests/VoiceCoilTests", exclude: ["Fixtures"]),
    // AC-CORE: the configuration as a library — model, validation, defaults, catalog, references, atomic operations,
    // plan / commit and the version history. The App and `dsctl` (AC-CLI) both read and write it only through this.
    // XP-103: it reads audio files through PAL's AudioDecode, whose implementation PlatformHost gives.
    .target(name: "DSConfig", dependencies: ["DSBase", "PAL", "PlatformHost", "VoiceCoil", "AHAPConversion"], path: "Sources/DSConfig"),
    .testTarget(name: "DSConfigTests", dependencies: ["DSTesting", "DSConfig", "DSBase", "PAL"], path: "Tests/DSConfigTests", exclude: ["Fixtures"]),
    // AC-CLI: `dsctl`, the Agents' command line (embedded in DS Control.app by scripts/package-app.sh). It asks the
    // running App over a local socket (PlatformHost's LocalSocketClient), or answers read-only commands from the file itself.
    .executableTarget(name: "dsctl", dependencies: ["XboxCore", "DSConfig", "WebWire", "DSBase", "PAL", "PlatformHost"], path: "Sources/dsctl"),
    // XP-114: dsctl's and the browser host's tests: the built programs with no App, or with a stand-in App on the
    // local channel.
    .testTarget(name: "dsctlTests", dependencies: ["DSConfig", "dsctl", "ds-control-web-host", "DSBase", "PAL", "PlatformHost", "WebWire"], path: "Tests/dsctlTests"),
    // TSK-VIMIUM: the browser's native messaging host. XP-114: portable (the local channel is PlatformHost's).
    .executableTarget(name: "ds-control-web-host", dependencies: ["WebWire", "DSBase", "PAL", "PlatformHost"], path: "Sources/ds-control-web-host"),
]

// Tests of AHAPConversion that go through the app (`@testable import ds_pad`); they move with the code they test.
let ahapTestsOnTheApp = ["AHAPCommandTests.swift", "AHAPConverterTests.swift", "AHAPSamplesTests.swift"]

#if os(macOS)
// Not portable yet (P1 moves these up one by one), and what stays on macOS.
targets += [
    .target(name: "PlatformXboxMac", dependencies: ["PAL"]),
    .target(name: "XboxDesk", dependencies: ["XboxCore", "PlatformXboxMac", "PAL"], exclude: ["HUD.json", "Assistant.json", "Overlays.json"]),
    .testTarget(name: "XboxTests", dependencies: ["XboxCore", "PlatformXboxMac", "PAL", "XboxDesk"]),
    .testTarget(name: "AHAPConversionTests", dependencies: ["AHAPConversion", "ds-pad"], path: "Tests/AHAPConversionTests"),
    // dsctl's packaging tests lay the program out the way scripts/package-app.sh does (an .app's folders, a shell
    // script standing in for it): macOS only. The rest of dsctl's tests are portable (XP-114).
    .testTarget(name: "dsctlPackageTests", dependencies: ["DSConfig", "dsctl"], path: "Tests/dsctlPackageTests"),
    // 诊断工具:同时从 HID 层和 GameController 层看手柄,定位"看不到"出在哪一层
    .executableTarget(
        name: "ds-probe",
        path: "Sources/ds-probe"
    ),
    // PlatformMac: the macOS half of every platform interface. Empty until the P1 tasks move the system calls into it.
    // XP-103: it holds VoiceCoil's two device files (USB link, four-channel output) and the AVFoundation audio decoder.
    .target(name: "PlatformMac", dependencies: ["PAL", "DSBase", "VoiceCoil"], path: "Sources/PlatformMac"),
    // PlatformHost: the platform of the system being built, under one name on every system, for the shared targets
    // that cannot be handed it by a composition root (DSConfig's audio decoder, dsctl's local socket). XP-103.
    .target(name: "PlatformHost", dependencies: ["PAL", "PlatformMac"], path: "Sources/PlatformHostMac"),
    // The USB voice coils' output, in a process of its own (embedded in DS Control.app by scripts/package-app.sh).
    .executableTarget(name: "ds-control-coils", dependencies: ["PlatformMac", "VoiceCoil"], path: "Sources/ds-control-coils"),
    // 手柄办公控制:按住说话(豆包)+ 灯条随人声 + 鼠标 / 滚动 / 回车 / 切窗口
    .executableTarget(
        name: "ds-pad",
        dependencies: ["XboxDesk", "PlatformXboxMac", "DSConfig", "VoiceCoil", "PadAudioShared", "PadCodec", "WebWire", "AHAPConversion",   // CFG-HAPTIC: AHAP cue layers (maintainer 2026-11-24)
                       "DSBase", "DSProtocol", "PAL", "DSRuntime", "PlatformMac", "PlatformHost", "HandoffProtocol", "PickCore", "DSAudio", "DSApp"],   // XP-102; PlatformHost XP-109; XP-115; XP-113; XP-110
        path: "Sources/ds-pad"
    ),
    // 自适应扳机诊断:依次尝试各种模式并把过程写进 logs/trigger-test.log
    .executableTarget(
        name: "ds-trigger-test",
        path: "Sources/ds-trigger-test"
    ),
    // Root helper embedded in DS Control.app (Sources/ds-control-audiod): relays the HAL plug-in to the App.
    .target(name: "AudioHelperCore", path: "Sources/AudioHelperCore"),
    .executableTarget(name: "ds-control-audiod", dependencies: ["AudioHelperCore", "PadAudioShared"], path: "Sources/ds-control-audiod"),
    .testTarget(name: "AudioHelperTests", dependencies: ["AudioHelperCore", "PadAudioShared", "PadCodec", "COpus"], path: "Tests/AudioHelperTests"),
    .testTarget(
        name: "ds-padTests",
        dependencies: ["ds-pad", "DSConfig", "VoiceCoil", "PadCodec", "COpus", "WebWire", "ds-control-web-host", "PALTesting", "DSTesting",
                       "PAL", "PlatformMac"],   // XP-113: AXFake and MacAXVocabularyTests name the vocabulary and its Mac table
        path: "Tests/ds-padTests", exclude: ["Fixtures"]
    ),
]
#else
// The region shared with the HAL plug-in is macOS's; the codec needs the protocol helpers beside it.
targets.first { $0.name == "PadAudioShared" }!.exclude = ["ds5_app.c", "ds5_port.c", "ds5_ring.c", "ds5_shm.c"]
targets += [
    // PlatformHost on the other systems. What PlatformWindows does not have yet is written here (XP-110 and on).
    .target(name: "PlatformHost", dependencies: ["PAL", "DSBase", "PlatformWindows"], path: "Sources/PlatformHostWindows"),
    .testTarget(name: "AHAPConversionTests", dependencies: ["AHAPConversion"], path: "Tests/AHAPConversionTests", exclude: ahapTestsOnTheApp),
]
#endif

#if os(Windows)
// Windows only (P2, XP-201 and on), the way the macOS block above is macOS only.
let webView2 = Context.packageDirectory + "/.build/webview2/1.0.4314.35"
// XP-212: an ARM64 build (`--triple aarch64-unknown-windows-msvc`) links the loader of its own architecture.
let webView2Arch = Context.environment["DS_CONTROL_ARCH"] == "arm64" ? "/arm64" : "/x64"
targets += [
    // The system calls the WinSDK module does not export (design.md §11).
    .target(name: "CWinShim", path: "Sources/CWinShim", linkerSettings: [.linkedLibrary("avrt"), .linkedLibrary("setupapi"), .linkedLibrary("hid"), .linkedLibrary("cfgmgr32"), .linkedLibrary("bthprops"),
                             .linkedLibrary("shcore"), .linkedLibrary("wtsapi32"), .linkedLibrary("user32"),
                             .linkedLibrary("ole32"), .linkedLibrary("shell32"), .linkedLibrary("dwmapi"), .linkedLibrary("propsys"),
                             .linkedLibrary("windowscodecs"), .linkedLibrary("uuid"), .linkedLibrary("imm32"), .linkedLibrary("sapi"),
                             .linkedLibrary("ws2_32"), .linkedLibrary("secur32"), .linkedLibrary("dnsapi"), .linkedLibrary("iphlpapi"), .linkedLibrary("oleaut32"), .linkedLibrary("shlwapi"),
                             .linkedLibrary("winhttp"), .linkedLibrary("bcrypt")]),
    // WebView2 (XP-207). Its SDK comes from scripts/win/webview2.ps1, not from the repository.
    .target(name: "CWinWeb", path: "Sources/CWinWeb", cSettings: [.unsafeFlags(["-I", webView2 + "/include"])],
            linkerSettings: [.unsafeFlags(["-L", webView2 + webView2Arch]), .linkedLibrary("WebView2LoaderStatic"),
                             .linkedLibrary("ole32"), .linkedLibrary("shlwapi"), .linkedLibrary("advapi32"), .linkedLibrary("version")]),
    // XP-314: what DS Control and its helper for administrators' windows share, and the helper itself (CElevated.h).
    .target(name: "CElevated", path: "Sources/CElevated",
            linkerSettings: [.linkedLibrary("advapi32"), .linkedLibrary("user32"), .linkedLibrary("shell32"), .linkedLibrary("ole32")]),
    .executableTarget(name: "ds-control-elevated", dependencies: ["CElevated"], path: "Sources/ds-control-elevated",
                      linkerSettings: [.unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"])]),
    // PlatformWindows: the Windows half of every platform interface.
    .target(name: "PlatformWindows", dependencies: ["CWinShim", "CWinWeb", "CElevated", "PAL", "DSBase"], path: "Sources/PlatformWindows",
            linkerSettings: [.linkedLibrary("user32"), .linkedLibrary("shell32"), .linkedLibrary("crypt32"), .linkedLibrary("gdi32"), .linkedLibrary("dwmapi"), .linkedLibrary("shcore")]),
    .testTarget(name: "PlatformWindowsTests", dependencies: ["PlatformWindows", "CElevated", "PAL", "PALTesting", "DSBase"], path: "Tests/PlatformWindowsTests"),
    // The runtime on this desktop: what the program below puts together, apart from it so that it can be tested.
    .target(name: "WindowsDesk", dependencies: ["CWinShim", "DSApp", "DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "PAL", "PickCore", "PlatformHost", "PlatformWindows", "VoiceCoil", "WebWire"], path: "Sources/WindowsDesk"),
    .testTarget(name: "WindowsDeskTests", dependencies: ["WindowsDesk", "DSApp", "DSAudio", "DSBase", "DSConfig", "DSProtocol", "DSRuntime", "HandoffProtocol", "PAL", "PALTesting", "PlatformHost", "PlatformWindows"], path: "Tests/WindowsDeskTests"),
    // The App's composition root on Windows. scripts/win/build-app.ps1 builds it with its icon, manifest and version.
    .executableTarget(
        name: "ds-control-windows", dependencies: ["DSApp", "DSBase", "DSConfig", "DSRuntime", "PAL", "PickCore", "PlatformWindows", "WindowsDesk"], path: "Sources/ds-control-windows",
        // A windowed program: no console window. Swift's `main` stays the entry point.
        linkerSettings: [.unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"])]
    ),
]
#endif

let package = Package(
    name: "ds-control",
    platforms: [.macOS(.v14)],
    targets: targets
)
