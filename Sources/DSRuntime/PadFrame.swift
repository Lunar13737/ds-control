import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// One input report from either link, decoded the same way: Bluetooth 0x31 is checked (length, CRC, control frame
/// rather than microphone audio) and its 63-byte state block is the USB 0x01 layout, so both go through
/// `InputReport.parse`. Business code only sees this frame, never the transport.
package struct PadFrame {
    package let sample: DesktopInput.Snapshot
    package let touch: TouchpadInput.Frame
    package let pressed: Bool
    package let state: InputState
    package let isXbox: Bool
    package init(sample: DesktopInput.Snapshot, touch: TouchpadInput.Frame, pressed: Bool, state: InputState, isXbox: Bool = false) {
        self.sample = sample; self.touch = touch; self.pressed = pressed; self.state = state
        self.isXbox = isXbox
    }

    package static func usbState(_ report: HIDInputReport) -> [UInt8]? {
        PadReport.usbState(reportID: report.reportID, bytes: report.bytes)
    }
    package static func bluetoothState(_ report: HIDInputReport) -> [UInt8]? {
        PadReport.bluetoothState(reportID: report.reportID, bytes: report.bytes)
    }

    /// The voice-button names users choose (`--button`, settings). "options" is the Create button and "menu" the
    /// Options button, as GameController named them when these names were introduced.
    package static let voiceButtons: [String: Buttons] = [
        "touchpad": .touchpad, "l1": .l1, "r1": .r1, "l2": .l2, "r2": .r2, "cross": .cross, "a": .cross,
        "circle": .circle, "b": .circle, "square": .square, "x": .square, "triangle": .triangle, "y": .triangle,
        "options": .create, "menu": .options]
    package static func pressed(_ voiceButton: String, _ state: InputState) -> Bool {
        voiceButtons[voiceButton].map { state.buttons.contains($0) } ?? false
    }

    /// Movement macOS's idle timer counts (design 6.1): sticks beyond noise, triggers, touchpad. Motion does not count.
    package static func moved(_ a: InputState, _ b: InputState) -> Bool {
        max(abs(a.leftX-b.leftX),abs(a.leftY-b.leftY),abs(a.rightX-b.rightX),abs(a.rightY-b.rightY)) > 0.04
            || a.l2 != b.l2 || a.r2 != b.r2 || a.touch != b.touch
    }

    /// The controller's buttons (the report's bits) as desktop input names them: the same name on both sides.
    package static let buttonMap:[(Buttons,DesktopInput.Button)] = [
        (.cross,.cross),(.circle,.circle),(.square,.square),(.triangle,.triangle),(.l1,.l1),(.r1,.r1),
        (.create,.create),(.options,.options),(.l3,.l3),(.ps,.home),(.dpadUp,.up),(.dpadDown,.down),(.dpadLeft,.left),(.dpadRight,.right)]

    package static func decode(_ report: HIDInputReport, voiceButton: String) -> Self? {
        guard report.result == 0, report.type == .input,
              let bytes=report.transport == .usb ? usbState(report):bluetoothState(report),
              bytes[8] & 15 <= 8, let state=InputReport.parse(bytes) else {return nil}
        return make(state, touch: report.touchFrame, voiceButton: voiceButton)
    }

    /// Decoded physical inputs share the binding slots and axes used throughout the desktop runtime.
    /// Only HID reports go through the byte decoder.
    static func make(_ state: InputState, touch: TouchpadInput.Frame, voiceButton: String, isXbox: Bool = false) -> Self {
        let mapping=buttonMap
        let voice=voiceButtons[voiceButton]
        let buttons=Set(mapping.compactMap { state.buttons.contains($0.0) && $0.0 != voice ? $0.1:nil })
        let sample=DesktopInput.Snapshot(buttons:buttons,l2:Float(state.l2),r2:Float(state.r2),
            leftX:Float(state.leftX),leftY:Float(-state.leftY),rightX:Float(state.rightX),rightY:Float(-state.rightY),
            l2IsVoice:voiceButton == "l2",r2IsVoice:voiceButton == "r2",actualR3:state.buttons.contains(.r3))
        return Self(sample:sample,touch:touch,pressed:state.buttons.contains(.touchpad),state:state,isXbox:isXbox)
    }
}

/// The connected controller as business code sees it: one HID endpoint, its link, and the latest decoded frame.
/// A new connection is a new object, so anything holding an old one (a usage record, a pending touch) goes stale.
package final class PadDevice {
    package let id: UInt64
    package let transport: ControllerTransport
    package let isXbox: Bool
    package var name: String { isXbox ? "Xbox" : "DualSense" }
    package var frame: PadFrame?
    package init(id: UInt64, transport: ControllerTransport, isXbox: Bool = false) {
        self.id=id; self.transport=transport; self.isXbox=isXbox
    }
}

extension DesktopInput.Snapshot {
    package var controlsReleased: Bool {
        actualButtons.isEmpty && actualR3 != true && l2 < 0.1 && actualR2 < 0.1 &&
            hypot(leftX,leftY) < 0.15 && hypot(rightX,rightY) < 0.15
    }
}

extension HIDInputReport {
    package var touchFrame: TouchpadInput.Frame {
        guard type == .input else { return .ignored }
        guard result == 0 else { return .invalid }
        return TouchpadInput.decode(reportID:reportID,bytes:bytes,transport:transport)
    }
}
