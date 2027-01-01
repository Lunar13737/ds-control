import PlatformXboxMac
import XCTest

/// Inventory snapshots are synthetic fixtures. Do not enumerate or open a real controller.
final class XboxWireTests: XCTestCase {
    private func observe(_ inventory: inout ControllerInventory, _ product: Int, _ transport: String,
                         vendor: Int = 0x045e, synthetic: Bool = false, id: UInt64 = 1) {
        inventory.observe(vendor: vendor, product: product, transport: transport, synthetic: synthetic, id: id)
    }

    func testWiredAndWirelessEndpointsRequireTheMatchingTransport() {
        for (product, transport, link) in [(0x0b12, "USB", "usb"), (0x0b12, "usb", "usb"),
                                           (0x0b13, "Bluetooth Low Energy", "ble"),
                                           (0x0b13, "BLE", "ble"), (0x0b13, "Bluetooth", "ble")] {
            var inventory = ControllerInventory()
            observe(&inventory, product, transport)
            observe(&inventory, product, transport)
            XCTAssertEqual(inventory.xboxLink, link)
            XCTAssertTrue(inventory.accepts(xboxCount: 1, isSnapshot: false))
            XCTAssertFalse(inventory.accepts(xboxCount: 0, isSnapshot: false))
            XCTAssertFalse(inventory.accepts(xboxCount: 2, isSnapshot: false))
            XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: true))
        }
    }

    func testWrongProductLinkOrVendorNeverAdmitsInput() {
        XCTAssertEqual(ControllerInventory().xboxLink, "unknown")
        for (vendor, product, transport) in [(0x045e, 0x0b12, "Bluetooth Low Energy"),
                                             (0x045e, 0x0b13, "USB"), (0x045e, 0x0b12, ""),
                                             (0x045e, 0x028e, "USB"), (0x045e, 0x0b13, "other"),
                                             (0x054c, 0x0b12, "USB"), (0x0001, 0x0b13, "BLE")] {
            var inventory = ControllerInventory()
            observe(&inventory, product, transport, vendor: vendor)
            XCTAssertEqual(inventory.xboxLink, "unknown")
            XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))
        }
    }

    func testWiredXboxIgnoresCompatibilityMirrorsAndDoesNotTakeTheSonyEndpoint() {
        var inventory = ControllerInventory()
        observe(&inventory, 0x028e, "", synthetic: true, id: 2)
        observe(&inventory, 0x0b12, "USB", synthetic: true, id: 3)
        observe(&inventory, 0x0b13, "BLE", synthetic: true, id: 4)
        observe(&inventory, 0x0ce6, "USB", vendor: 0x054c, id: 5)
        XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))
        XCTAssertEqual(inventory.xboxLink, "unknown")
        observe(&inventory, 0x0b12, "USB")
        XCTAssertTrue(inventory.accepts(xboxCount: 1, isSnapshot: false))
        XCTAssertEqual(inventory.xboxLink, "usb")
    }

    func testCompetingPhysicalGamepadsFailClosedEvenWithOneGameController() {
        for (product, transport) in [(0x0b13, "BLE"), (0x0b12, "USB"), (0x028e, "USB"), (0x0001, "")] {
            for primaryFirst in [true, false] {
                var inventory = ControllerInventory()
                if primaryFirst { observe(&inventory, 0x0b12, "USB") }
                observe(&inventory, product, transport, id: 2)
                if !primaryFirst { observe(&inventory, 0x0b12, "USB") }
                XCTAssertFalse(inventory.accepts(xboxCount: 1, isSnapshot: false))
                XCTAssertFalse(inventory.accepts(xboxCount: 2, isSnapshot: false))
                XCTAssertEqual(inventory.xboxLink, "unknown")
            }
        }
    }

    func testCableTransitionRequiresANewUnambiguousInventory() {
        var wireless = ControllerInventory()
        observe(&wireless, 0x0b13, "BLE")
        XCTAssertTrue(wireless.accepts(xboxCount: 1, isSnapshot: false))
        var overlap = wireless
        observe(&overlap, 0x0b12, "USB", id: 2)
        XCTAssertFalse(overlap.accepts(xboxCount: 1, isSnapshot: false))
        XCTAssertEqual(overlap.xboxLink, "unknown")
        var wired = ControllerInventory()
        observe(&wired, 0x0b12, "USB", id: 2)
        XCTAssertTrue(wired.accepts(xboxCount: 1, isSnapshot: false))
        XCTAssertEqual(wired.xboxLink, "usb")
        XCTAssertEqual(wireless.xboxLink, "ble")
    }
}
