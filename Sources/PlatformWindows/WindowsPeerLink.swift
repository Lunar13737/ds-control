// PAL's PeerLink on Windows (XP-307): what MacPeerLink does with Network.framework, here with Winsock, Schannel's
// TLS 1.2 PSK and the system's DNS-SD (CWinShim/peer.c). The behaviour is the Mac's: listen on the fixed port and
// ask for it again while it is taken, advertise and browse, only the side with the smaller id dials, try every candidate
// by itself and typed addresses as well, and make a connection a link only once its handshake proved the passphrase.
//
// The blocking calls run on threads of their own; every callback and every change of state happens on the engine.
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsPeerLink: PeerLink, @unchecked Sendable {
    public var onConnected: (PeerConnectionID, String?, String?) -> Void = { _, _, _ in }
    public var onBytes: (PeerConnectionID, Data) -> Void = { _, _ in }
    public var onDisconnected: (PeerConnectionID) -> Void = { _ in }
    public var onState: () -> Void = {}
    public private(set) var listening = false
    public var problems: [String: PeerProblem] = [:]
    public var linked: Set<String> = []
    public var retryEvery: Double = 2
    /// Tests: listen on this computer only, which never asks the firewall, and advertise nothing.
    var loopbackOnly = false

    public let id = UUID().uuidString
    private let settings: PeerLinkSettings, engine: any EngineLoop
    private var running = false, retry: Cancellation?, dials = PeerDials()
    /// Those whose handshake passed, and what each was dialled as.
    private var connections: [PeerConnectionID: (connection: Connection, dialled: String?)] = [:], last = 0
    private var advert: OpaquePointer?, browser: OpaquePointer?, acceptor: Thread?
    /// Instances seen by discovery (full names), written by the system's thread.
    private let found = Lock(initialState: Set<String>())
    private static let handshake: UInt32 = 4000
    /// Windows answers a refused connection only after its own retries, about two seconds.
    private static let dialWait: UInt32 = 4000
    /// From one adapter: Windows needs a little over 2 s to say that a port is refused.
    private static let directWait: UInt32 = 2500

    public init(_ settings: PeerLinkSettings, engine: any EngineLoop) { self.settings = settings; self.engine = engine }

    private var domain: String { settings.service + ".local" }

    /// This computer's IPv4 addresses on real adapters, for typing into the other computer.
    public static func addresses() -> [String] {
        final class Found { var list: [String] = [] }
        let found = Found()
        ds5_peer_addresses({ context, text in
            guard let context, let text else { return }
            Unmanaged<Found>.fromOpaque(context).takeUnretainedValue().list.append(String(cString: text))
        }, Unmanaged.passUnretained(found).toOpaque())
        return withExtendedLifetime(found) { found.list }
    }

    // MARK: Problems

    /// Why a try did not link, for the page.
    static func problem(socket error: UInt32) -> PeerProblem? {
        switch error {
        case 10061: return .refused                                     // WSAECONNREFUSED
        case 10060, 10065, 10051, 10050, 11001, 11004: return .unreachable  // timed out, host or network unreachable, no such name
        case 10013: return .denied                                      // WSAEACCES: blocked by policy
        default: return nil
        }
    }
    static func problem(handshake status: UInt32) -> PeerProblem? {
        switch status {
        // The other one closed during the handshake (a Windows server does on a wrong key), or Schannel said the
        // records do not decrypt: the passphrases differ.
        case 0xFFFF_FFFF, 0x8009_0330, 0x8009_030F, 0x8009_0326, 0x8009_0304: return .passphrase
        // SEC_E_ALGORITHM_MISMATCH, dialling or answering: a policy sets this computer's cipher suites and has none with
        // a pre-shared key (as GitHub's Windows Server images do). Windows as it is installed has them.
        case 0x8009_0331: return .cipher
        default: return nil
        }
    }
    /// `row`: the typed address it is about, "" for the others.
    private func report(_ found: PeerProblem?, _ row: String) {
        guard running, let found, found != problems[row] else { return }
        problems[row] = found; onState()
    }

    // MARK: Start and stop

    public func start() {
        guard !running else { return }
        running = true
        listen()
        browser = Self.wide(domain) { name in
            ds5_peer_browse(name, { context, instance, ttl in
                guard let context, let instance else { return }
                let link = Unmanaged<WindowsPeerLink>.fromOpaque(context).takeUnretainedValue()
                let name = String(decodingCString: instance, as: UTF16.self)
                link.found.withLock { if ttl == 0 { $0.remove(name) } else { $0.insert(name) } }
                link.engine.post { [weak link] in link?.dial() }
            }, Unmanaged.passUnretained(self).toOpaque())
        }
        retry = engine.schedule(after: retryEvery, repeating: retryEvery, tolerance: 0.2) { [weak self] in
            guard let self, self.running else { return }
            if self.acceptor == nil { self.listen() }
            self.dial()
        }
    }

    public func stop() {
        guard running else { return }
        running = false
        retry?.cancel(); retry = nil
        if let browser { ds5_peer_browse_end(browser); self.browser = nil }
        if let advert { DispatchQueue.global().async { ds5_peer_advert_end(advert) }; self.advert = nil }
        acceptor = nil   // its thread sees `running` false within half a second and closes the listener
        if listening { listening = false }
        found.withLock { $0 = [] }
        dials = PeerDials()
        let old = connections; connections = [:]
        for (_, entry) in old { entry.connection.interrupt() }
    }

    private static func wide<T>(_ text: String, _ body: (UnsafePointer<UInt16>) -> T) -> T {
        Array(text.utf16 + [0]).withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    // MARK: Listening

    private func listen() {
        var error: UInt32 = 0
        guard let listener = ds5_peer_listen(settings.port, loopbackOnly ? 1 : 0, &error) else {
            if listening { listening = false; onState() }
            return   // the port is taken (a link being let go): the retry asks again
        }
        if advert == nil, !loopbackOnly { advert = Self.wide(id + "." + domain) { ds5_peer_advertise($0, settings.port) } }
        let thread = Thread { [weak self] in
            while let self, self.running, self.acceptor === Thread.current {
                var error: UInt32 = 0
                guard let incoming = ds5_peer_accept(listener, 500, &error) else {
                    if error == 10060 { continue }
                    break
                }
                // On a thread of its own: one that says nothing must not keep the next computer out.
                Thread.detachNewThread { [weak self] in
                    guard let self else { ds5_peer_close(incoming); return }
                    self.handshake(incoming, dialled: nil, row: "")
                }
            }
            ds5_peer_listener_close(listener)
            self?.engine.post { [weak self] in
                guard let self, self.acceptor == nil || self.acceptor?.isFinished == true || !self.running else { return }
                self.acceptor = nil
                if self.listening { self.listening = false; self.onState() }
            }
        }
        thread.name = "DS Control.handoff-listen"
        acceptor = thread
        thread.start()
        if !listening { listening = true; onState() }
    }

    // MARK: Dialling

    /// Both sides advertise and browse; only the one with the smaller id dials, so there is one link between two of them.
    private func dial() {
        guard running else { return }
        let suffix = "." + domain
        var names: [String: String] = [:]       // id → the full name to resolve
        for full in found.withLock({ $0 }) where full.lowercased().hasSuffix(suffix.lowercased()) {
            let other = String(full.dropLast(suffix.count))
            if other > id { names[other] = full }
        }
        // Discovery does not cross subnets or some Wi-Fi and VPN setups; a typed address always can be tried.
        // This computer itself is never the other one (it would link to its own listener).
        let hosts = settings.hosts.filter { loopbackOnly || !Self.isThisComputer($0) }
        let linked = linked.union(connections.values.compactMap(\.dialled))
        for (name, turn) in dials.next(hosts + names.keys.sorted(), linked: linked) {
            dial(name, service: names[name], anyWay: turn % (PeerPath.directRounds + 1) == PeerPath.directRounds)
        }
    }
    /// `service`: the discovered name to resolve first; nil for a typed address.
    private func dial(_ dialled: String, service: String?, anyWay: Bool) {
        let port = settings.port, row = service == nil ? dialled : ""
        Thread.detachNewThread { [weak self] in
            var host: String? = dialled, at = port
            if let service {
                var buffer = [CChar](repeating: 0, count: 256)
                let status = Self.wide(service) { ds5_peer_resolve($0, 2000, &buffer, UInt32(buffer.count), &at) }
                host = status == 0 ? String(cString: buffer) : nil
            }
            var error: UInt32 = 0
            // From this computer's real adapters, so that a VPN's or a proxy's virtual one does not carry the link.
            // None while the Wi-Fi is away: that try fails too.
            let ways: [String?] = !anyWay && host.map(PeerPath.isLocal) == true ? Self.addresses() : [nil]
            var outgoing: OpaquePointer?
            if let host {
                for from in ways where outgoing == nil {
                    outgoing = ds5_peer_connect(host, at, from, from == nil ? Self.dialWait : Self.directWait, &error)
                }
            }
            guard let self else { if let outgoing { ds5_peer_close(outgoing) }; return }
            if let outgoing { self.handshake(outgoing, dialled: dialled, row: row) }
            self.engine.post { [weak self] in
                guard let self else { return }
                self.dials.end(dialled)
                if outgoing == nil, host != nil { self.report(Self.problem(socket: error), row) }
            }
        }
    }

    static func isThisComputer(_ host: String) -> Bool {
        let name = host.lowercased()
        return name == "localhost" || name.hasPrefix("127.")
    }

    // MARK: Handshake and the link

    /// On the calling thread; a connection whose handshake passed becomes a link. `dialled`: nil when the other one dialled.
    private func handshake(_ peer: OpaquePointer, dialled: String?, row: String) {
        let status = settings.key.withUnsafeBytes { key in
            settings.identity.withUnsafeBytes { identity in
                ds5_peer_handshake(peer, dialled == nil ? 1 : 0, key.bindMemory(to: UInt8.self).baseAddress, UInt32(key.count),
                                   identity.bindMemory(to: UInt8.self).baseAddress, UInt32(identity.count), Self.handshake)
            }
        }
        guard status == 0 else {
            ds5_peer_close(peer)
            engine.post { [weak self] in self?.report(Self.problem(handshake: status), row) }
            return
        }
        let candidate = Connection(peer)
        engine.post { [weak self] in
            guard let self, self.running else {
                candidate.interrupt(); candidate.read { _ in } ended: {}; return
            }
            self.last += 1
            let number = self.last
            self.connections[number] = (candidate, dialled)
            self.onConnected(number, candidate.host.isEmpty ? nil : candidate.host, dialled)
            candidate.read({ [weak self] data in
                self?.engine.post { [weak self] in
                    guard let self, self.connections[number] != nil else { return }
                    self.onBytes(number, data)
                }
            }, ended: { [weak self] in
                self?.engine.post { [weak self] in self?.disconnect(number) }
            })
        }
    }

    public func disconnect(_ connection: PeerConnectionID) {
        guard let old = connections.removeValue(forKey: connection) else { return }
        dials.restart(); old.connection.interrupt()
        onDisconnected(connection)
    }

    public func send(_ bytes: Data, to connection: PeerConnectionID) { connections[connection]?.connection.send(bytes) }

    /// One linked connection: a reading thread, a serial queue for sending, and closing once both are done.
    final class Connection: @unchecked Sendable {
        private let peer: OpaquePointer, sending = DispatchQueue(label: "DS Control.handoff-send")
        private let state = Lock(initialState: false)   // interrupted
        /// The address at the other end.
        let host: String
        init(_ peer: OpaquePointer) {
            self.peer = peer
            var text = [CChar](repeating: 0, count: 64)
            ds5_peer_host(peer, &text, UInt32(text.count))
            host = String(cString: text)
        }

        func send(_ bytes: Data) {
            sending.async { [self] in
                guard !state.withLock({ $0 }) else { return }
                let status = bytes.withUnsafeBytes { ds5_peer_send(peer, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) }
                if status != 0 { interrupt() }
            }
        }
        func interrupt() {
            let first = state.withLock { done in defer { done = true }; return !done }
            if first { ds5_peer_interrupt(peer) }
        }
        /// Reads until the connection ends, then closes it; `ended` after that.
        func read(_ bytes: @escaping (Data) -> Void, ended: @escaping () -> Void) {
            let thread = Thread { [self] in
                var buffer = [UInt8](repeating: 0, count: 65536)
                while true {
                    let count = buffer.withUnsafeMutableBufferPointer { ds5_peer_receive(peer, $0.baseAddress, UInt32($0.count)) }
                    guard count > 0 else { break }
                    bytes(Data(buffer[0..<Int(count)]))
                }
                state.withLock { $0 = true }
                sending.sync {}
                ds5_peer_close(peer)
                ended()
            }
            thread.name = "DS Control.handoff-read"
            thread.start()
        }
    }
}

/// XP-307: whether Windows Firewall lets the other computer reach this program (the hand-off page says what to do).
public enum WindowsFirewall: String, Sendable {
    /// Nobody has answered yet: Windows asks the first time this program listens on all addresses.
    case ask
    case allowed
    /// A standard user answered the question (or someone blocked it): only an administrator can let it in.
    case blocked

    /// The state of `program` (this program by default), or nil when the rules cannot be read.
    public static func state(of program: String? = nil) -> WindowsFirewall? {
        let result = Array((program ?? thisProgram).utf16) + [0]
        switch result.withUnsafeBufferPointer({ ds5_firewall_state($0.baseAddress) }) {
        case 0: return .ask
        case 1: return .allowed
        case 2: return .blocked
        default: return nil
        }
    }
    static var thisProgram: String {
        var buffer = [UInt16](repeating: 0, count: 32_768)
        let count = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        return String(decoding: buffer.prefix(Int(count)), as: UTF16.self)
    }
}
