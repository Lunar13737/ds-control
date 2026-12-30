// UI-0.6.1 · 手柄走查，在 App 自己用的 WebKit 里走一遍（`npm run checks -- --walk` 用的是 Chrome）。只在 Mac 上跑：
//
//   (cd ui && npx vite --port 5299 --host 127.0.0.1 &)
//   swift ui/scripts/walk-webkit.swift http://127.0.0.1:5299 [zh-Hans|en] [名字里有这几个字的页…]
//
// 开几个几乎全透明、不接鼠标和键盘的小窗，不碰正在用的 App。任何一处手柄做不到 → 退出码 1。
import AppKit
import WebKit

let arguments = CommandLine.arguments.dropFirst()
let base = arguments.first ?? "http://127.0.0.1:5299", language = arguments.dropFirst().first ?? "zh-Hans", wanted = Array(arguments.dropFirst(2))
struct Job { let name: String, query: String, index: Int?, size: NSSize; var hash = "" }
/// 小窗口和 `npm run checks` 走的是同一份清单：windows.json。
struct Small: Decodable { let name: String, window: String, hash: String?, width: Double, height: Double }
let main = NSSize(width: 1180, height: 780)

@MainActor final class Lane {
    let web: WKWebView, window: NSPanel
    private var loads = 0
    init(_ at: Int) {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.userContentController.addUserScript(.init(source: "try { localStorage.setItem('ds-control.language', '\(language)') } catch {}", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: NSRect(origin: .zero, size: main), configuration: settings)
        window = NSPanel(contentRect: NSRect(origin: NSPoint(x: 40 + 20 * at, y: 40), size: main), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // 锁屏或被别的窗挡住时 WebKit 当它看不见，一帧都不画，走查会一直等：关掉这个判断。
        if web.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) { web.setValue(false, forKey: "windowOcclusionDetectionEnabled") }
        window.alphaValue = 0.01; window.ignoresMouseEvents = true; window.contentView = web
        window.orderFrontRegardless()   // 看不见的页不画，动画帧也不走
    }
    func js(_ body: String) async throws -> Any? { try await web.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page) }
    func load(_ query: String, _ size: NSSize, _ hash: String = "") async throws {
        loads += 1
        window.setContentSize(size)
        web.load(URLRequest(url: URL(string: "\(base)/preview.html?check=1&n=\(loads)&\(query)#pending=none&\(hash)")!))
        for _ in 0..<300 {
            try await Task.sleep(for: .milliseconds(100))
            if (try? await js("return location.search.includes('n=\(loads)&') && !!window.__dsChecks && !!document.querySelector('[data-pad-page]')")) as? Bool == true { break }
        }
        _ = try await js("await __dsChecks.settle(900); return null")
    }
    func walk(_ job: Job) async throws -> [String: Any] {
        try await load(job.query, job.size, job.hash)
        if job.hash == "controller=xbox", try await js("return !!document.querySelector('.b-xbox-scene')") as? Bool != true {
            return ["items": [["at": job.name, "why": "Xbox preview did not render an Xbox controller"]]]
        }
        if let index = job.index { _ = try await js("await __dsChecks.openTab(\(index)); return null") }
        let text = try await js("__dsChecks.still(); return JSON.stringify(await Promise.race([__dsChecks.walk(__dsChecks.receive), new Promise(done => setTimeout(() => done({ items: [{ at: '整页', why: '走了 90 秒还没走完' }] }), 90000))]))") as? String ?? "{}"
        return (try JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }
}

@MainActor func run() async {
    var jobs: [Job] = [], stuck = 0
    let lanes = (0..<4).map(Lane.init)
    for at in ["keys", "wheel", "memo", "reminders", "workshop", "lab", "settings"] {
        do {
            try await lanes[0].load("at=\(at)", main)
            let names = try await lanes[0].js("return __dsChecks.tabs()") as? [String] ?? []
            jobs += names.count > 1 ? names.enumerated().map { Job(name: "\(at) › \($1)", query: "at=\(at)", index: $0, size: main) } : [Job(name: at, query: "at=\(at)", index: nil, size: main)]
        } catch { print("打不开 \(at)：\(error.localizedDescription)"); stuck += 1 }
    }
    for (index, name) in [(0, "手柄"), (1, "组合键"), (3, "方案")] {
        jobs.append(Job(name: "Xbox › \(name)", query: "at=keys", index: index, size: main, hash: "controller=xbox"))
    }
    do {
        let list = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("windows.json")
        jobs += try JSONDecoder().decode([Small].self, from: Data(contentsOf: list)).map { Job(name: $0.name, query: "window=\($0.window)", index: nil, size: .init(width: $0.width, height: $0.height), hash: $0.hash ?? "") }
    } catch { print("读不到 windows.json：\(error.localizedDescription)"); stuck += 1 }
    if !wanted.isEmpty { jobs = jobs.filter { job in wanted.contains { job.name.contains($0) } } }
    var next = 0
    await withTaskGroup(of: Void.self) { group in
        for lane in lanes {
            group.addTask { @MainActor in
                while next < jobs.count {
                    let job = jobs[next]; next += 1
                    do {
                        let report = try await lane.walk(job), items = report["items"] as? [[String: Any]] ?? []
                        print("\(job.name)：站 \(report["stops"] ?? "?")，层 \(report["layers"] ?? "?")，按 \(report["pressed"] ?? "?")，做不到 \(items.count)")
                        for item in items { print("   \(item["at"] ?? "")：\(item["why"] ?? "")") }
                        stuck += items.count
                    } catch { print("\(job.name)：没走成，\(error.localizedDescription)"); stuck += 1 }
                }
            }
        }
    }
    print("共 \(jobs.count) 页，手柄做不到 \(stuck) 处（WebKit，\(language)）。")
    exit(stuck == 0 ? 0 : 1)
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in await run() }
app.run()
