import Foundation
@testable import DSTesting
@testable import ds_pad

/// One page context on this Mac's own parts, for a test: the page's messages go in as the page sends them.
extension PageHost {
    static func onThisMac(access: AppSystemAccess = .init(), logs: URL) -> PageHost {
        PageHost(.thisMac(access: access, logs: logs), login: LoginSwitch(.thisMac(access)), update: .none(), haptics: { DualSenseHID.haptics }, play: { _ in false }, pad: nil, handoff: .init())
    }
    /// The commands as the App has them.
    static let app = onThisMac(logs: FileManager.default.temporaryDirectory)
    static func bridge(store: ConfigurationStore, runtime: ConnectionRuntime, refresher: ConnectionRefresher,
                       access: AppSystemAccess = .init(), logs: URL) -> PageBridge {
        onThisMac(access: access, logs: logs).bridge(store: store, runtime: runtime, refresher: refresher, coordinator: Desktop.coordinator,
                                                     snapshot: { [:] }, startupArguments: [])
    }
}
