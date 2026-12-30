@testable import PlatformWindows
import XCTest

final class WindowsFetchTests: XCTestCase {
    /// Made with `scripts/update-key.mjs sign`, the way a release is.
    func testTheSignatureOfARelease() throws {
        let list = Data("""
        0263829989b6fd954f72baaf2fc64bc2e2f01d692d4de72986ea808f6e99813f  DS-Control-0.6.8-windows-x64.exe
        87428fc522803d31065e7bce3cf03fe475096631e5e07bbd7a0fde60c4cf25c7  DS-Control-Wireless-0.6.8.dmg

        """.utf8)
        let signature = try XCTUnwrap(Data(base64Encoded: "evYmv2vhESR4V2MFENKHy7It3pNW1S5U5aJkYPaTsZLICm/EKooU2hIvcfV9PZDI3rfr14CsiOB7RibmpTEGMg=="))
        let key = try XCTUnwrap(Data(base64Encoded: "6J/wbqesl54D5Da/76fkI5bWsLl5cjTcJZtCPRt85OrpKdKh1eeZSnkOYDVaDosTJNWDN55M2ubZZUWlGQl3iw=="))
        XCTAssertTrue(WindowsFetch.signed(list, signature, by: key))
        XCTAssertFalse(WindowsFetch.signed(list + Data([10]), signature, by: key))
        XCTAssertFalse(WindowsFetch.signed(list, Data(signature.reversed()), by: key)); XCTAssertFalse(WindowsFetch.signed(list, signature, by: Data(key.reversed())))
        XCTAssertFalse(WindowsFetch.signed(list, Data(), by: key)); XCTAssertFalse(WindowsFetch.signed(list, signature, by: Data()))
    }
    func testWhatIsNotEncryptedIsNotLoaded() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ds-fetch-" + UUID().uuidString)
        XCTAssertFalse(WindowsFetch.file(URL(string: "http://127.0.0.1:9/x")!, to: file) { _, _ in true }); XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
