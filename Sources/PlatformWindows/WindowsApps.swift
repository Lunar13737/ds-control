// The Windows half of PAL's ForegroundApp, AppCatalog and WindowSwitching (XP-206).
//
// What an application is called. Windows has no bundle identifier, so an application has several names, and which of them
// a program gives away differs (measured on the development machine):
//   aumid:<id>    a packaged application's own id, or the id a window carries (a web page installed as an application)
//   path:<path>   the program
//   exe:<name>    the program's file name: the same after an update that moves the program
// `RunningApp.id` is the packaged id, else the path, which is also what the list of installed applications says, so an
// application picked there is the one found in front. `RunningApp.names` has all of them, the most particular first.
import CWinShim
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsApps: ForegroundApp, AppCatalog, WindowSwitching, @unchecked Sendable {
    /// The hook's callback is a C function and finds it here.
    nonisolated(unsafe) private static weak var watching: WindowsApps?

    private let engine: any EngineLoop, interface: WindowsInterface
    private let changes: Listeners<RunningApp?>, exits: Listeners<RunningApp>
    private struct State {
        var window: Int = 0, app: RunningApp?           // the last window looked at, and whose it is
        var told: RunningApp?
        var names: [String: String] = [:]               // display names by id
        var watched: Set<Int32> = []                    // processes whose end is waited for
        var shell: [String: String] = [:]               // how the Start menu calls an application, by id
        var programs: [String: String] = [:]            // the same by the program's file name, in lower case
    }
    private let state = Lock(initialState: State())
    private var hook: HWINEVENTHOOK?

    /// On the interface thread, before it runs.
    public init(interface: WindowsInterface, engine: any EngineLoop) {
        self.engine = engine; self.interface = interface
        changes = Listeners(engine); exits = Listeners(engine)
        Self.watching = self
        hook = SetWinEventHook(DWORD(EVENT_SYSTEM_FOREGROUND), DWORD(EVENT_SYSTEM_FOREGROUND), nil, { _, _, _, _, _, _, _ in
            WindowsApps.watching?.look()
        }, 0, 0, DWORD(WINEVENT_OUTOFCONTEXT))
        let app = current
        state.withLock { $0.told = app }
    }
    deinit { if let hook { UnhookWinEvent(hook) } }

    // MARK: In front

    public var current: RunningApp? { front().app }
    public func onChange(_ changed: @escaping (RunningApp?) -> Void) -> Cancellation { changes.add(changed) }

    private func front() -> (app: RunningApp?, settled: Bool) {
        guard let window = GetForegroundWindow() else { return (nil, true) }
        // While the switcher is open the user is still in the application it was opened from.
        if ds5_window_is_switcher(UnsafeMutableRawPointer(window)) != 0 { return (state.withLock { $0.told }, true) }
        let number = Int(bitPattern: window)
        var process: DWORD = 0
        GetWindowThreadProcessId(window, &process)
        // The same window again, which is nearly always: nothing is asked of the system.
        if let app = state.withLock({ $0.window == number ? $0.app : nil }), Self.stillThere(app, window, process) { return (app, true) }
        guard let (app, settled) = look(at: window) else { return (nil, true) }
        // The lock screen is a program too, but no application the user is in.
        if app.id.lowercased().hasPrefix("aumid:microsoft.lockapp_") { return (nil, true) }
        if settled {
            state.withLock { $0.window = number; $0.app = app }
            watchEnd(of: app)
        }
        return (app, settled)
    }
    /// A window's number can be given to another program's window later. The frame of a packaged application belongs to
    /// another process than the application, so there it is the application's end that counts.
    private static func stillThere(_ app: RunningApp, _ window: HWND, _ process: DWORD) -> Bool {
        if process == DWORD(bitPattern: app.processID) { return true }
        guard let handle = OpenProcess(DWORD(SYNCHRONIZE), false, DWORD(bitPattern: app.processID)) else { return false }
        defer { CloseHandle(handle) }
        return WaitForSingleObject(handle, 0) == DWORD(WAIT_TIMEOUT)
    }

    /// On the interface thread. A packaged application's frame comes to the front before the application is in it, so
    /// it is looked at again until it is.
    private func look(again: Int = 40) {
        let (app, settled) = front()
        if !settled, again > 0 {
            _ = engine.schedule(after: 0.025) { [weak self] in self?.interface.post { self?.look(again: again - 1) } }
            return
        }
        let changed = state.withLock { state -> Bool in
            defer { state.told = app }
            return state.told != app
        }
        if changed { changes.tell(app) }
    }

    private func look(at window: HWND) -> (RunningApp, settled: Bool)? {
        let found = UnsafeMutablePointer<ds5_app>.allocate(capacity: 1)
        defer { found.deallocate() }
        guard ds5_window_app(UnsafeMutableRawPointer(window), found) != 0 else { return nil }
        let names = Self.names(package: text(&found.pointee.package_id), window: text(&found.pointee.window_id), program: text(&found.pointee.program))
        guard let id = names.first(where: { $0.hasPrefix("aumid:") && $0.contains("!") }) ?? names.first(where: { $0.hasPrefix("path:") }) ?? names.first
        else { return nil }
        // FILETIME counts tenths of microseconds since 1601.
        let started = found.pointee.started == 0 ? 0 : Double(found.pointee.started) / 1e7 - 11_644_473_600
        return (RunningApp(id: id, processID: Int32(bitPattern: found.pointee.process), name: name(of: id), names: names, startedAt: started),
                found.pointee.settled != 0)
    }
    /// The most particular first: a window of the browser that is an installed page is that page, then the browser.
    static func names(package: String, window: String, program: String) -> [String] {
        var names: [String] = []
        for id in [package, window] where !id.isEmpty && !names.contains("aumid:" + id) { names.append("aumid:" + id) }
        if !program.isEmpty { names += ["path:" + program, "exe:" + fileName(program)] }
        return names
    }
    private static func fileName(_ path: String) -> String { String(path[(path.lastIndex(of: "\\").map { path.index(after: $0) } ?? path.startIndex)...]) }

    private func name(of id: String) -> String {
        if let name = state.withLock({ $0.names[id] }) { return name }
        let shown = Self.ownName(shellName(id)) ?? Self.fileName(id)
        state.withLock { $0.names[id] = shown }
        return shown
    }
    private static func ownName(_ item: String) -> String? {
        var name = [UInt16](repeating: 0, count: Int(DS5_APP_TEXT))
        return ds5_item_name(wide(item), &name) != 0 ? String(decoding: name.prefix { $0 != 0 }, as: UTF16.self) : nil
    }

    // MARK: Ends

    /// Those that have been in front since the start.
    public func onExit(_ exited: @escaping (RunningApp) -> Void) -> Cancellation { exits.add(exited) }

    private final class Ending {
        weak var apps: WindowsApps?
        let app: RunningApp, process: HANDLE
        var wait: HANDLE?
        init(_ apps: WindowsApps, _ app: RunningApp, _ process: HANDLE) { self.apps = apps; self.app = app; self.process = process }
    }
    private func watchEnd(of app: RunningApp) {
        guard state.withLock({ $0.watched.insert(app.processID).inserted }) else { return }
        guard let process = OpenProcess(DWORD(SYNCHRONIZE), false, DWORD(bitPattern: app.processID)) else {
            state.withLock { _ = $0.watched.remove(app.processID) }
            return
        }
        // On a thread of its own from the system's pool; it is told of the end once.
        let ending = Unmanaged.passRetained(Ending(self, app, process))
        let began = RegisterWaitForSingleObject(&ending.takeUnretainedValue().wait, process, { context, _ in
            let ending = Unmanaged<Ending>.fromOpaque(context!).takeRetainedValue()
            if let apps = ending.apps {
                apps.state.withLock { state in
                    state.watched.remove(ending.app.processID)
                    if state.app?.processID == ending.app.processID { state.app = nil; state.window = 0 }
                }
                apps.exits.tell(ending.app)
            }
            CloseHandle(ending.process)
        }, ending.toOpaque(), INFINITE, ULONG(WT_EXECUTEONLYONCE))
        if !began {
            CloseHandle(process)
            ending.release()
            state.withLock { _ = $0.watched.remove(app.processID) }
        }
    }

    // MARK: Installed and running

    /// About 0.7 s on the development machine (212 entries): not for the engine's thread.
    public func installed() -> [InstalledApp] {
        let list = Self.startMenu { self.name(of: $0) }
        state.withLock { state in
            for (app, shell) in list {
                state.shell[app.id] = shell
                if app.id.hasPrefix("path:") { state.programs[Self.fileName(app.id).lowercased()] = shell }
            }
        }
        return list.map(\.0)
    }
    /// The same for a program without a window or an engine (`dsctl`).
    public static func startMenu(nameOf: ((String) -> String)? = nil) -> [(InstalledApp, shell: String)] {
        final class Found { var entries: [(id: String, name: String, target: String)] = [] }
        let found = Found()
        _ = ds5_apps_installed({ context, id, name, target in
            func text(_ units: UnsafePointer<UInt16>?) -> String { units.map { String(decodingCString: $0, as: UTF16.self) } ?? "" }
            Unmanaged<Found>.fromOpaque(context!).takeUnretainedValue().entries.append((text(id), text(name), text(target)))
        }, Unmanaged.passUnretained(found).toOpaque())
        // Asked only for a program (`path:`).
        return catalog(found.entries, nameOf: nameOf ?? { ownName(String($0.dropFirst(5))) ?? fileName($0) })
    }
    /// The Start menu's entries as applications: `shell` is what starts it.
    static func catalog(_ entries: [(id: String, name: String, target: String)], nameOf: (String) -> String) -> [(InstalledApp, shell: String)] {
        var found: [String: (app: InstalledApp, shell: String, names: Set<String>)] = [:]
        for entry in entries {
            let shell = "shell:AppsFolder\\" + entry.id, program = fileName(entry.target).lowercased()
            let id: String, location: String?
            if entry.id.contains("!"), !entry.id.contains("\\") { id = "aumid:" + entry.id; location = nil }
            else if entry.id.hasPrefix("com.squirrel."), program == "update.exe", let own = entry.id.split(separator: ".").last {
                // Its shortcut starts an updater, and every update moves the program: only the file name stays.
                id = "exe:\(own).exe"; location = entry.target
            }
            // File Explorer names no program; whatever else starts it (an SDK's shortcut) is a folder, not the program.
            else if entry.id == "Microsoft.Windows.Explorer" { id = "exe:explorer.exe"; location = nil }
            else if program == "explorer.exe" { continue }
            // An installed web page: the program is the browser, only the id is its own.
            else if program.hasSuffix("_proxy.exe") { id = "aumid:" + entry.id; location = entry.target }
            // Help files, web links, folders and consoles of the system are in the menu too; they are no programs.
            else if program.hasSuffix(".exe") { id = "path:" + entry.target; location = entry.target }
            else { continue }
            let key = id.lowercased()
            if found[key] == nil { found[key] = (InstalledApp(id: id, name: entry.name, location: location), shell, []) }
            found[key]!.names.insert(entry.name)
        }
        return found.values.map { item in
            // Several entries that differ in what they hand the program ("Developer Command Prompt"): the program by its own name.
            guard item.names.count > 1, item.app.id.hasPrefix("path:") else { return (item.app, item.shell) }
            var app = item.app
            app.name = nameOf(app.id)
            return (app, String(app.id.dropFirst(5)))
        }.sorted { $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
    }

    /// The windows the system's switcher lists, the one in front first, each with its application.
    private func windows() -> [(window: HWND, app: RunningApp)] {
        final class Found { var windows: [HWND] = [] }
        let found = Found()
        EnumWindows({ window, context in
            if let window, ds5_window_listed(UnsafeMutableRawPointer(window)) != 0 {
                Unmanaged<Found>.fromOpaque(UnsafeRawPointer(bitPattern: Int(context))!).takeUnretainedValue().windows.append(window)
            }
            return true
        }, LPARAM(Int(bitPattern: Unmanaged.passUnretained(found).toOpaque())))
        return found.windows.compactMap { window in look(at: window).map { (window, $0.0) } }
    }
    public func running() -> [RunningApp] {
        var seen: Set<Int32> = []
        return windows().map(\.app).filter { seen.insert($0.processID).inserted }
    }

    private func shellName(_ id: String) -> String {
        if let known = state.withLock({ $0.shell[id] }) { return known }
        if id.hasPrefix("aumid:") { return "shell:AppsFolder\\" + id.dropFirst(6) }
        if id.hasPrefix("path:") { return String(id.dropFirst(5)) }
        // The system knows some programs by their file name alone (App Paths).
        guard id.hasPrefix("exe:") else { return id }
        return state.withLock { $0.programs[id.dropFirst(4).lowercased()] } ?? String(id.dropFirst(4))
    }
    /// How the Start menu calls the program of this file name is known, or cannot be.
    private func learn(_ id: String) { if id.hasPrefix("exe:"), state.withLock({ $0.shell[id] == nil && $0.programs[id.dropFirst(4).lowercased()] == nil }) { _ = installed() } }
    public func icon(of id: String, size: Int) -> Data? {
        learn(id)
        let item = wide(shellName(id))
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        var length = Int(ds5_item_icon(item, Int32(size), &bytes, UInt32(bytes.count)))
        if length > bytes.count {
            bytes = [UInt8](repeating: 0, count: length)
            length = Int(ds5_item_icon(item, Int32(size), &bytes, UInt32(bytes.count)))
        }
        return length == 0 || length > bytes.count ? nil : Data(bytes.prefix(length))
    }

    public func launch(_ id: String) -> Bool {
        if let window = windows().first(where: { $0.app.names.contains { $0.caseInsensitiveCompare(id) == .orderedSame } })?.window {
            return ds5_window_front(UnsafeMutableRawPointer(window)) != 0
        }
        if ds5_item_open(wide(shellName(id))) != 0 { return true }
        // Reading the Start menu takes most of a second, so only for a program the system does not know by its file name alone.
        guard id.hasPrefix("exe:") else { return false }
        learn(id)
        return ds5_item_open(wide(shellName(id))) != 0
    }
    /// An application (`aumid:`, `path:`, `exe:`), a file or an address. A script of our own is waited for: 4 s as a rule, over 10 on a busy computer.
    public func open(_ item: String) -> Bool {
        if Self.isOwnScript(item) { return ds5_script_run(wide(item), 30_000) != 0 }
        return ["aumid:", "path:", "exe:"].contains { item.hasPrefix($0) } ? launch(item) : ds5_item_open(wide(item)) != 0
    }
    /// A script in DS Control's own folder was written by AIDA to start something else, so its console, empty while it looks, stays
    /// hidden; what it starts is seen. A script anywhere else is the user's: its window may be what they want.
    package static func isOwnScript(_ item: String, folder: String = AppFolders.data()) -> Bool {
        func plain(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "\\").lowercased() }
        let path = plain(item)
        return [".cmd", ".bat"].contains { path.hasSuffix($0) } && path.hasPrefix(plain(folder) + "\\") && !path.contains("\\..\\")
    }
    public func activate(_ app: RunningApp) -> Bool {
        guard let window = windows().first(where: { $0.app.processID == app.processID })?.window else { return false }
        return ds5_window_front(UnsafeMutableRawPointer(window)) != 0
    }

    // MARK: Switching

    public func switchApplication(forward: Bool) -> Bool {
        let all = windows()
        guard let id = current?.id ?? all.first?.app.id else { return false }
        let others = all.filter { $0.app.id != id }
        // The most recent other one, as a tap of Alt+Tab does; the other way, the one not used for longest.
        guard let next = forward ? others.first : others.last(where: { last in others.first { $0.app.id == last.app.id }?.window == last.window }) else { return false }
        return ds5_window_front(UnsafeMutableRawPointer(next.window)) != 0
    }
    public func switchWindow(forward: Bool) -> Bool {
        guard let id = current?.id else { return false }
        // Minimized ones stay where the user put them.
        let own = windows().filter { $0.app.id == id && !IsIconic($0.window) }.map(\.window)
        guard own.count > 1 else { return false }
        // Always the last one to the front, and every window has its turn; the other way undoes exactly that.
        if forward { return ds5_window_front(UnsafeMutableRawPointer(own[own.count - 1])) != 0 }
        SetWindowPos(own[0], own[own.count - 1], 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS))
        return ds5_window_front(UnsafeMutableRawPointer(own[1])) != 0
    }
}

/// A fixed-size C array of UTF-16 units as text.
private func text<T>(_ units: inout T) -> String {
    withUnsafeBytes(of: &units) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }
}
