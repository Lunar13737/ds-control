import CoreGraphics
import Foundation

/// The one place a real keyboard / mouse event leaves this process for the desktop. Under XCTest it posts nothing:
/// a test that reaches the real desktop would press keys in whatever app is in front (an Escape there stops the
/// person's own work, such as a Claude turn or a terminal command). It prints a line instead, and the test runner
/// (`scripts/swift-test-fast.mjs`) fails the run on it, naming the test.
enum LiveEvents {
    static let underTest = NSClassFromString("XCTestCase") != nil
    static let marker = "DS-LIVE-EVENT-UNDER-TEST"

    static func post(_ event: CGEvent) {
        guard !underTest else { return refuse("\(event.type.rawValue) key \(event.getIntegerValueField(.keyboardEventKeycode))") }
        event.post(tap: .cghidEventTap)
        if XboxOutputObservation.enabled, Desktop.sender(of: event) == .controller {
            XboxOutputObservation.posted(event.type)
        }
    }

    static func warp(_ point: CGPoint) {
        guard !underTest else { return refuse("cursor warp") }
        CGWarpMouseCursorPosition(point)
    }

    private static func refuse(_ what: String) {
        FileHandle.standardError.write(Data("\(marker): \(what)\n\(Thread.callStackSymbols.prefix(12).joined(separator: "\n"))\n".utf8))
    }
}
