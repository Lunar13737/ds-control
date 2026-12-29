import Foundation

/// AC-COVER B8 (coverage.md §二 5): two-Mac handoff. `dsctl handoff` says whether it is on, this Mac's address, the
/// other Mac, whether they are linked (and if not, why and what to do), and how the controller is sent over;
/// `handoff edge`, `handoff host` and `handoff reconnect` change this Mac's side. They live in `local.json` (this Mac
/// only), so there is no version to undo: each reply gives the command that puts it back.
///
/// The passphrase, and so turning handoff on or off, is the user's (`handoff-passphrase`): the App never hands it to
/// this tool and nothing here writes it.
package enum CLIHandoff {
    static let edges = ["left", "right", "top", "bottom", "none"]

    static let commands: [CLICommand] = [
        .read("handoff", "dsctl handoff", most: 0) { c in try show(c) },
        .act("handoff edge", "dsctl handoff edge left|right|top|bottom|none [--check]", options: ["--check"], most: 1) { c, done in done(try edge(c)) },
        .act("handoff host", "dsctl handoff host <address>...|auto [--check]", options: ["--check"], most: 7) { c, done in done(try host(c)) },
        .act("handoff computer", "dsctl handoff computer <computer>|this [--name N|auto] [--symbol S] [--place P] [--check]",
             options: ["--name", "--symbol", "--place", "--check"], most: 1) { c, done in done(try computer(c)) },
        // Like `alarm timer`: it acts on the App now and changes no setting.
        .read("handoff reconnect", "dsctl handoff reconnect", most: 0) { c in try reconnect(c) },
    ]

    static func service(_ c: CLICall) throws -> CLIHandoffService { try c.service(CLIHandoffService.self, for: L10n.t("cli.handoff.what.label")) }

    // MARK: Reading

    static func show(_ c: CLICall) throws -> CLIReply {
        let handoff = try service(c), s = handoff.handoffState
        var lines = [s.on ? L10n.t("cli.handoff.on.title") : L10n.t("cli.handoff.off.title")]
        lines.append(thisMac(s))
        guard s.on else {
            lines += turnOn(c)
            lines.append(L10n.t("cli.handoff.then.hint"))
            return CLIReply(lines: lines, data: data(s, switches: []))
        }
        lines.append(s.host.isEmpty ? L10n.t("cli.handoff.otherAuto.status") : L10n.t("cli.handoff.other.status", ["host": spaced(s.host)]))
        if s.hosts.count > 1 { lines += s.hosts.map { "  " + $0.address + ": " + row($0) } }
        lines += state(s)
        if s.computers.count > 1 { lines.append(L10n.t("cli.handoff.computers.title")); lines += CLIText.columns(s.computers.map(cells), indent: "  ") }
        let ways = switches(s, in: c.current)
        lines.append(ways.isEmpty ? L10n.t("cli.handoff.switchNone.status") : L10n.t("cli.handoff.switch.status", ["ways": ways.joined(separator: " · ")]))
        if let reach = reach(s.edge, handoff) { lines.append("  " + reach) }
        lines.append(L10n.t("cli.handoff.passphraseSet.status"))
        lines.append(L10n.t("cli.handoff.reconnect.hint"))
        return CLIReply(lines: lines, data: data(s, switches: ways))
    }

    static func thisMac(_ s: CLIHandoffState) -> String {
        s.addresses.isEmpty ? L10n.t("cli.handoff.noAddress.status") : L10n.t("cli.handoff.thisMac.status", ["addresses": s.addresses.joined(separator: ", ")])
    }
    /// How the user turns it on: the passphrase, where it is typed (as the App shows it, too).
    static func turnOn(_ c: CLICall) -> [String] {
        guard let row = CLIHumanOnly.row("handoff-passphrase") else { return [] }
        var lines = [L10n.t("cli.handoff.turnOn.hint", ["place": row.whereEnglish])]
        if let shown = row.whereShown(c.ui) { lines.append("  " + L10n.t("cli.handoff.shown.hint", ["place": shown])) }
        return lines
    }
    /// Addresses as they are typed after `handoff host`; they are stored joined by commas.
    static func spaced(_ host: String) -> String { host.split(separator: ",").joined(separator: " ") }
    /// One of several computers: linked, or why not.
    static func row(_ host: CLIHandoffState.Host) -> String {
        if let peer = host.peer { return L10n.t("cli.handoff.linked.status", ["peer": peer]) }
        if host.peerVersion != nil { return L10n.t("cli.handoff.version.hint") }
        if let problem = host.problem, problems.contains(problem) { return L10n.of("cli.handoff.problem", problem + ".status") }
        return L10n.t("cli.handoff.searching.status")
    }
    static let problems = ["passphrase", "refused", "unreachable", "denied", "cipher"]
    /// Linked, and where the controller is; or why not, and the next step.
    static func state(_ s: CLIHandoffState) -> [String] {
        var lines: [String] = []
        let link = s.controllerLink.map { " (" + ($0 == "bluetooth" ? "Bluetooth" : "USB") + ")" } ?? ""   // l10n: data (link names)
        if let peer = s.peer {
            // The names of all of them; below, the one the controller drives.
            lines.append(L10n.t("cli.handoff.linked.status", ["peer": s.peers.count > 1 ? s.peers.joined(separator: ", ") : peer]))
            switch s.target {
            case "remote": lines.append("  " + L10n.t("cli.handoff.remote.status", ["peer": peer, "link": link]))
            case "controlled": lines.append("  " + L10n.t("cli.handoff.controlled.status", ["peer": peer, "link": link]))
            default: lines.append("  " + L10n.t("cli.handoff.here.status"))
            }
        } else if let other = s.peerVersion {
            lines.append(L10n.t("cli.handoff.version.status", ["peer": other, "own": s.version]))
            lines.append("  " + L10n.t("cli.handoff.version.hint"))
        } else if let problem = s.problem, problems.contains(problem) {
            lines.append(L10n.of("cli.handoff.problem", problem + ".status"))
            lines.append("  " + L10n.of("cli.handoff.problem", problem + ".hint"))
        } else {
            lines.append(L10n.t("cli.handoff.searching.status"))
        }
        if !s.listening { lines.append("  " + L10n.t("cli.handoff.notListening.status")) }
        return lines
    }
    /// The ways the controller is sent over: the screen edge, and every place bound to `hop` (formerly `other-mac`).
    static func switches(_ s: CLIHandoffState, in c: Configuration) -> [String] {
        var out: [String] = []
        if s.edge != "none" { out.append(L10n.t("cli.handoff.switchEdge.status", ["edge": s.edge])) }
        let places = CLIKeys.uses(.handoff, in: c).map { ($0.app.map { CLISpell.appName($0) + " " } ?? "") + $0.phrase }
        if !places.isEmpty { out.append(L10n.t("cli.handoff.switchKey.status", ["places": places.joined(separator: ", ")])) }
        return out
    }
    /// Said only when some displays do not reach the edge: the cursor crosses from the ones that do.
    static func reach(_ edge: String, _ handoff: CLIHandoffService) -> String? {
        guard edge != "none" else { return nil }
        let (reaching, all) = handoff.displays(reaching: edge)
        guard all > 1, reaching < all else { return nil }
        return L10n.t("cli.handoff.reach.status", ["reaching": reaching, "all": all, "edge": edge])
    }
    static func data(_ s: CLIHandoffState, switches: [String]) -> [String: Any] {
        ["on": s.on, "edge": s.edge, "host": s.host.isEmpty ? "auto" : s.host, "addresses": s.addresses, "peer": s.peer ?? NSNull(), "peers": s.peers,
         "problem": s.problem ?? NSNull(), "peerVersion": s.peerVersion ?? NSNull(), "version": s.version, "target": s.target,
         "switches": switches,
         "computers": s.computers.map { c in
             ["name": c.shown, "address": c.address ?? NSNull(), "symbol": c.computer.icon, "place": c.computer.slot.map(CLIWheels.word) ?? NSNull(),
              "this": c.computer.isOwn, "linked": c.linked, "here": c.here] as [String: Any]
         }]
    }

    // MARK: Writing

    static func facing(_ edge: String) -> String {
        ["left": "right", "right": "left", "top": "bottom", "bottom": "top"][edge] ?? "none"
    }

    /// `handoff edge <side>`.
    static func edge(_ c: CLICall) throws -> CLIReply {
        guard let word = c.rest.first?.lowercased() else { throw CLIProblem.usage("handoff edge") }
        guard edges.contains(word) else {
            throw CLIProblem("BAD_VALUE", subject: word, [L10n.t("cli.handoff.edge.error", ["edge": word]), CLIHelp.usageLine("handoff edge")])
        }
        let handoff = try service(c), s = handoff.handoffState
        guard word != s.edge else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = word == "none" ? L10n.t("cli.handoff.edgeNone.status", ["was": s.edge]) : L10n.t("cli.handoff.edgeChanged.status", ["edge": word, "was": s.edge])
        var notes: [String] = []
        if let reach = reach(word, handoff) { notes.append(reach) }
        if word != "none" { notes.append(L10n.t("cli.handoff.facing.hint", ["command": "dsctl handoff edge " + facing(word)])) }
        if !s.on { notes.append(L10n.t("cli.handoff.kept.status")) }
        if c.args.check { return checked(line, notes) }
        guard handoff.setHandoff(edge: word, host: nil) else { throw notSaved() }
        return CLIReply(lines: [L10n.t("cli.local.changed.status")] + (["  " + line] + notes.map { "  " + $0 })
                        + [L10n.t("cli.undo.hint", ["command": "dsctl handoff edge " + s.edge])], data: ["edge": word, "was": s.edge])
    }

    /// `handoff host <address>...|auto`: addresses the App can dial (`Handoff.Runtime.configure`'s check), all of them, in
    /// the order the controller goes round.
    static func host(_ c: CLICall) throws -> CLIReply {
        guard !c.rest.isEmpty else { throw CLIProblem.usage("handoff host") }
        let given = c.rest.joined(separator: " "), auto = given.lowercased() == "auto"
        let all = c.rest.flatMap { $0.split(separator: ",").map(String.init) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let word = auto ? "" : all.joined(separator: ",")
        guard auto || (1..<HopComputer.most).contains(all.count) && !all.contains(where: { $0.lowercased() == "auto" }), word.utf8.count <= 253, HopComputer.validAddress(word) else {
            throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.handoff.host.error", ["host": given]), CLIHelp.usageLine("handoff host")])
        }
        let handoff = try service(c), s = handoff.handoffState
        if let own = all.first(where: s.addresses.contains) {
            throw CLIProblem("BAD_VALUE", subject: given, [L10n.t("cli.handoff.hostSelf.error", ["host": own]), L10n.t("cli.handoff.hostOther.hint")])
        }
        guard word != s.host else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        func said(_ host: String) -> String { host.isEmpty ? L10n.t("cli.handoff.auto.label") : spaced(host) }
        let line = L10n.t("cli.handoff.hostChanged.status", ["was": said(s.host), "now": said(word)])
        var notes: [String] = []
        if let mine = s.addresses.first, !word.isEmpty { notes.append(L10n.t("cli.handoff.otherHost.hint", ["command": "dsctl handoff host " + mine])) }
        if !s.on { notes.append(L10n.t("cli.handoff.kept.status")) }
        if c.args.check { return checked(line, notes) }
        guard handoff.setHandoff(edge: nil, host: word) else { throw notSaved() }
        var lines = [L10n.t("cli.local.changed.status"), "  " + line]
        // The App dials the new address at once: how it stands now (most often still looking).
        if s.on { lines += state(handoff.handoffState).map { "  " + $0 }; lines.append("  " + L10n.t("cli.handoff.again.hint")) }
        lines += notes.map { "  " + $0 }
        lines.append(L10n.t("cli.undo.hint", ["command": "dsctl handoff host " + (s.host.isEmpty ? "auto" : s.host.split(separator: ",").map { CLISpell.quoted(String($0)) }.joined(separator: " "))]))
        return CLIReply(lines: lines, data: ["host": word.isEmpty ? "auto" : word, "was": s.host.isEmpty ? "auto" : s.host])
    }

    /// `up · 书房的 Mac · 192.168.1.20 · linked`.
    static func cells(_ c: CLIHandoffState.Computer) -> [String] {
        [c.computer.slot.map(CLIWheels.word) ?? "", "‹" + c.computer.icon + "› " + c.shown, c.computer.isOwn ? "this" : c.address ?? "",   // l10n: data (the word the command takes)
         c.here ? L10n.t("cli.handoff.computerHere.status") : c.linked ? "" : L10n.t("cli.handoff.computerOff.status")]
    }
    /// `handoff computer <computer>`: what it is called, its symbol, and its place on the wheel of computers (a taken place
    /// trades). The places are the round: `hop` goes clockwise from this computer.
    static func computer(_ c: CLICall) throws -> CLIReply {
        guard let word = c.rest.first, c.args.values["--name"] != nil || c.args.values["--symbol"] != nil || c.args.values["--place"] != nil else { throw CLIProblem.usage("handoff computer") }
        let handoff = try service(c), s = handoff.handoffState
        guard let at = s.computers.firstIndex(where: { $0.computer.isOwn ? word.lowercased() == "this" || $0.shown == word : $0.shown == word || $0.address == word }) else {
            throw CLIProblem("NOT_FOUND", subject: word, [L10n.t("cli.handoff.noComputer.error", ["computer": word]),
                                                          L10n.t("cli.handoff.computerList.hint", ["list": s.computers.map { $0.computer.isOwn ? "this" : CLISpell.quoted($0.shown) }.joined(separator: " · ")])])   // l10n: data (the word the command takes)
        }
        let was = s.computers[at]
        var all = s.computers.map(\.computer), undo: [String] = [], parts: [String] = []
        if let text = c.args.values["--name"] {
            let name = text.lowercased() == "auto" ? nil : text.trimmingCharacters(in: .whitespaces)
            guard name.map(HopComputer.validName) ?? true else { throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.handoff.computerName.error", ["max": HopComputer.longestName])]) }
            if name != all[at].name { undo.append("--name " + CLISpell.quoted(all[at].name ?? "auto")); parts.append(L10n.t("cli.handoff.computerNamed.status", ["name": name ?? "auto"])); all[at].name = name }
        }
        if let text = c.args.values["--symbol"] {
            let symbol = try CLIWheels.symbol(text)
            if symbol != all[at].icon { undo.append("--symbol " + all[at].icon); parts.append(L10n.t("cli.handoff.computerSymbol.status", ["symbol": symbol])); all[at].symbol = symbol }
        }
        if let text = c.args.values["--place"] {
            let places = WheelSlot.layout(HopComputer.places(all.count))
            guard let slot = CLIWheels.slot(text), places.contains(slot) else {
                throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.handoff.computerPlace.error", ["place": text, "places": places.map(CLIWheels.word).joined(separator: " ")])])
            }
            if slot != all[at].slot {
                if let old = all[at].slot { undo.append("--place " + CLIWheels.word(old)) }
                if let other = all.firstIndex(where: { $0.slot == slot }) {
                    all[other].slot = all[at].slot
                    parts.append(L10n.t("cli.handoff.computerTraded.status", ["place": CLIWheels.word(slot), "other": s.computers[other].shown]))
                } else { parts.append(L10n.t("cli.handoff.computerPlaced.status", ["place": CLIWheels.word(slot)])) }
                all[at].slot = slot
            }
        }
        guard !parts.isEmpty else { return CLIReply(code: "UNCHANGED", lines: [L10n.t("cli.unchanged.status")]) }
        let line = was.shown + ": " + parts.joined(separator: " · ")
        if c.args.check { return checked(line, []) }
        guard handoff.setComputers(all) else { throw notSaved() }
        let name = was.computer.isOwn ? "this" : CLISpell.quoted(was.address ?? (all[at].name ?? was.computer.called()))
        return CLIReply(lines: [L10n.t("cli.local.changed.status"), "  " + line, L10n.t("cli.undo.hint", ["command": "dsctl handoff computer " + name + " " + undo.joined(separator: " ")])],
                        data: ["computer": was.shown, "changes": parts])
    }

    /// `handoff reconnect`: the page's 「重新连接」.
    static func reconnect(_ c: CLICall) throws -> CLIReply {
        let handoff = try service(c)
        guard handoff.handoffState.on, handoff.reconnectHandoff() else {
            throw CLIProblem("NOT_ON", [L10n.t("cli.handoff.notOn.error")] + turnOn(c))
        }
        return CLIReply(lines: [L10n.t("cli.handoff.reconnecting.status"), L10n.t("cli.handoff.again.hint")])
    }

    static func checked(_ line: String, _ notes: [String]) -> CLIReply {
        CLIReply(code: "CHECKED", lines: [L10n.t("cli.checked.status"), "  " + line] + notes.map { "  " + $0 }, data: ["changes": [line]])
    }
    static func notSaved() -> CLIProblem { CLIProblem("NOT_SAVED", [L10n.t("cli.local.notSaved.error")]) }
}

/// What the App says about handoff (`Handoff.Runtime.status`), without the passphrase.
package struct CLIHandoffState {
    /// A passphrase is set.
    package var on: Bool
    /// `none`, `left`, `right`, `top`, `bottom`.
    package var edge: String
    /// The other computers' addresses, joined by commas; empty when found on the network.
    package var host: String
    /// How each of them stands.
    package struct Host {
        package var address: String, peer: String?, problem: String?, peerVersion: Int?
        package init(address: String, peer: String? = nil, problem: String? = nil, peerVersion: Int? = nil) {
            self.address = address; self.peer = peer; self.problem = problem; self.peerVersion = peerVersion
        }
    }
    package var hosts: [Host] = []
    /// HOP-WHEEL: all of them on the wheel of computers, this one first, then clockwise.
    package struct Computer {
        package var computer: HopComputer, shown: String, linked: Bool, here: Bool
        package var address: String? { computer.isOwn || computer.isFound ? nil : computer.key }
        package init(_ computer: HopComputer, shown: String, linked: Bool, here: Bool) { self.computer = computer; self.shown = shown; self.linked = linked; self.here = here }
    }
    package var computers: [Computer] = []
    /// This Mac's own IPv4 addresses.
    package var addresses: [String]
    /// The one the controller drives or that drives this one; else the first linked.
    package var peer: String?
    /// All linked ones, in the order the controller goes round.
    package var peers: [String] = []
    /// The other Mac answered with another protocol version.
    package var peerVersion: Int?
    package var version: Int
    /// `passphrase`, `refused`, `unreachable`, `denied`, `cipher`, nil.
    package var problem: String?
    package var listening: Bool
    /// `local`, `remote` (the controller drives the other Mac), `controlled` (the other Mac's controller drives this one).
    package var target: String
    /// `usb`, `bluetooth`: how the controller is connected while it drives the other side.
    package var controllerLink: String?
    package init(on: Bool, edge: String, host: String, addresses: [String], peer: String? = nil, peerVersion: Int? = nil, version: Int,
                 problem: String? = nil, listening: Bool = true, target: String = "local", controllerLink: String? = nil) {
        self.on = on; self.edge = edge; self.host = host; self.addresses = addresses; self.peer = peer; self.peerVersion = peerVersion
        self.version = version; self.problem = problem; self.listening = listening; self.target = target; self.controllerLink = controllerLink
    }
}

/// The App's handoff (`Handoff.shared`); `dsctl` alone has none (`NEEDS_APP`).
package protocol CLIHandoffService {
    var handoffState: CLIHandoffState { get }
    /// How many of this Mac's displays reach `edge` of their arrangement (the cursor crosses only from those), of all.
    func displays(reaching edge: String) -> (reaching: Int, all: Int)
    /// Stores the edge or the other computers' addresses (joined by commas; empty: find them on the network); false when the App refused it.
    func setHandoff(edge: String?, host: String?) -> Bool
    /// Names, symbols and places of the computers (`Handoff.Runtime.setComputers`); false when the App refused them.
    func setComputers(_ computers: [HopComputer]) -> Bool
    /// False when there is no passphrase, so nothing to connect.
    func reconnectHandoff() -> Bool
}
