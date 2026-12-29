// PeerLink (XP-115, design.md §3.5): the transport under the handoff between computers. The platform finds the
// others (Bonjour on macOS), listens and dials on a fixed port, and runs TLS 1.2 with a pre-shared key over TCP
// (Network.framework on macOS; Schannel on Windows, XP-010), so only a peer given the same passphrase gets through
// and nothing travels in the clear. It carries bytes; the handoff protocol on top (HandoffProtocol's Session) frames
// them, says hello and checks versions.
import Foundation

/// Why two computers do not link, for the page.
public enum PeerProblem: String, Sendable {
    /// The other one was reached but the encrypted handshake failed: the two passphrases differ.
    case passphrase
    /// Nothing answers on the other one's port (it is reachable, DS Control there is not listening).
    case refused
    /// The other one's address does not answer at all (another network, asleep, a wrong address).
    case unreachable
    /// The system does not let DS Control use the local network.
    case denied
    /// This computer's policy leaves out the encryption the link needs (a company's cipher order on Windows).
    case cipher
}

public struct PeerLinkSettings: Equatable, Sendable {
    /// The service both advertise and browse for.
    public var service: String
    public var port: UInt16
    public var identity: Data
    public var key: Data
    /// The one TLS cipher suite offered and accepted.
    public var cipherSuite: UInt16
    /// Addresses typed by the person, tried as well as what discovery finds (they cross subnets, Bonjour does not).
    public var hosts: [String]
    public init(service: String, port: UInt16, identity: Data, key: Data, cipherSuite: UInt16, hosts: [String]) {
        self.service = service; self.port = port; self.identity = identity; self.key = key
        self.cipherSuite = cipherSuite; self.hosts = hosts
    }
}

/// What both systems' links decide the same way (2026-12-27: a link that had died held the controller for 16 seconds while
/// the other computer dialled again six times and was refused; the next one ran through a proxy's virtual adapter).
public enum PeerPath {
    /// A connection on which nothing gets through is given up after this many seconds. Keep-alive only asks while nothing
    /// is on its way, and the controller's reports always are.
    public static let dropAfter = 5
    /// The other computer dials only when it has no link. So when it does, a link to it that has been quiet for this long
    /// is one it no longer has, and the new connection takes its place.
    public static let quiet = 2.0

    /// An address of the local network. It is dialled past VPN and proxy adapters, which may take the route to it all the
    /// same. After `directRounds` tries that failed, whichever way the system chooses gets one (a company network behind a
    /// VPN has such addresses too); not sooner, or a short stall of the Wi-Fi would put the link through the proxy, which
    /// says "connected" by itself and hides the next stall from both ends.
    public static let directRounds = 3
    public static func isLocal(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 10 || a == 172 && (16...31).contains(b) || a == 192 && b == 168 || a == 169 && b == 254
    }
}

/// Whom to dial next (HOP-MANY). Every computer has tries of its own, side by side, so one that is switched off never keeps
/// the others waiting; when more are waiting than `atOnce`, those tried least go first.
public struct PeerDials: Sendable {
    public static let atOnce = 8
    private var tries: [String: Int] = [:]
    public private(set) var dialling: Set<String> = []
    public init() {}
    /// The ones to dial now, each with how many tries it has had. `end` closes a try.
    public mutating func next(_ candidates: [String], linked: Set<String>) -> [(name: String, turn: Int)] {
        var seen: Set<String> = []
        let waiting = candidates.filter { !linked.contains($0) && !dialling.contains($0) && seen.insert($0).inserted }
        let room = max(0, Self.atOnce - dialling.count)
        let chosen = waiting.enumerated().sorted { (tries[$0.element] ?? 0, $0.offset) < (tries[$1.element] ?? 0, $1.offset) }.prefix(room)
        return chosen.map { _, name in
            let turn = tries[name] ?? 0
            tries[name] = turn + 1; dialling.insert(name)
            return (name, turn)
        }
    }
    public mutating func end(_ name: String) { dialling.remove(name) }
    /// A link ended: the next tries take the direct ways again.
    public mutating func restart() { tries = [:] }
}

/// One connection of a `PeerLink`, by number.
public typealias PeerConnectionID = Int

/// The links to the other computers, one connection each (HOP-MANY: any number of them). Callbacks come on the thread
/// the platform runs the links on (the main queue on macOS). Which connections are to the same computer is the
/// session's to tell (HandoffProtocol): here each stands for itself.
public protocol PeerLink: AnyObject {
    /// This computer's name in discovery, unique. Of two that discover each other the one with the smaller id dials.
    var id: String { get }
    /// A connection passed the TLS handshake. `address`: the other end, as far as the system tells. `dialled`: what this
    /// side dialled, a typed address or a discovered id; nil when the other one dialled.
    var onConnected: (_ connection: PeerConnectionID, _ address: String?, _ dialled: String?) -> Void { get set }
    /// Bytes from a connection, in order.
    var onBytes: (PeerConnectionID, Data) -> Void { get set }
    /// The connection is gone (the other end closed, a failure, or `disconnect`).
    var onDisconnected: (PeerConnectionID) -> Void { get set }
    /// `listening` or `problems` changed.
    var onState: () -> Void { get set }
    /// The other computers can dial this one: the listener holds its port.
    var listening: Bool { get }
    /// Why the last try did not link: by typed address, and under "" for computers discovered and those that dial here.
    var problems: [String: PeerProblem] { get set }
    /// Addresses and discovered ids that need no dialling: they are linked already, over whichever connection.
    var linked: Set<String> { get set }
    func start()
    func send(_ bytes: Data, to connection: PeerConnectionID)
    /// Drops one connection (the peer spoke another version, sent garbage, or is linked twice); keeps looking.
    func disconnect(_ connection: PeerConnectionID)
    func stop()
}
