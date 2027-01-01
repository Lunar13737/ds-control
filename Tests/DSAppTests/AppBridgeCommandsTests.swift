import DSAudio
import DSBase
import DSConfig
import DSRuntime
import PAL
import XCTest
@testable import DSApp
@testable import DSTesting

/// CFG-CORE: the page commands, now listed per domain, are exactly the ones the App accepted before (024e81a),
/// with the same required and optional fields.
final class AppBridgeCommandsTests: XCTestCase {
    private var rig: PageRig!, app: PageHost!
    override func setUpWithError() throws { rig = try PageRig(); app = rig.host() }
    override func tearDown() { app = nil; rig.close(); rig = nil }

    private let before: [String: Set<String>] = [
        "getSnapshot": [], "getConfig": [], "getInstalledApplications": [], "validateConfig": ["config"],
        "applyConfig": ["expectedRevision", "config"], "refreshConnection": [],   // AC-SAFE: resetConfig became resetBlocks
        "openPermissionPane": ["pane"], "openLogs": [], "copyDiagnostics": [], "playHaptic": ["name"], "previewReminder": ["kind"],
        "setAppearance": ["shell", "follow"], "setHandoff": ["passphrase", "edge", "host"], "exportProfile": ["name", "file"], "importProfile": [],
        "startRecording": [], "cancelRecording": [], "enableDesktop": [], "testMacro": ["macro"], "getKeyLog": [], "setKeyLog": ["enabled"],
        "setMicLock": ["enabled", "fallback"], "restartAudio": [], "setHaptics": ["feel", "strength"],
        "finishMemo": ["id", "title", "text", "tags"], "addMemoRepository": ["link"], "deleteMemoRepository": ["id"],
        "setMemoFeedback": ["enabled"], "issueAccess": ["target"], "raiseIssue": ["name", "repository"], "openIssue": ["url"], "retryMemo": ["id"], "setMemoFolder": [],
        "listMemos": [], "readMemo": ["name"], "memoShape": ["name"], "saveMemo": ["name", "title", "tags", "text", "modified"], "retranscribeMemo": ["name"],
        "trashMemo": ["name"], "revealMemo": ["name"], "playMemo": ["name", "action"], "addMemoFiles": ["source"],
        "padCue": ["cue", "pan"], "padFocus": ["kind"], "padText": ["action"], "padReady": ["ready"],
    ]
    private let optionalBefore: [String: Set<String>] = ["startRecording": ["kind"], "finishMemo": ["repository"], "playMemo": ["position", "rate"]]
    /// Added since, by later cards; the ones above stay exactly as they were.
    private let added: [String: Set<String>] = [
        // 方案列表的应用图标
        "getAppIcon": ["id"],
        // 键位页用方块键切层：页面认领按键
        "padClaim": ["buttons"],
        // M2：保存界面的去向，R2 拉开列表
        "padTrigger": ["r2"],
        // TASTE-902 首次打开
        "setFirstRunSeen": [], "relaunchApp": [], "openGuide": [],
        // CFG-REMIND
        "testReminder": ["id"], "reminderTimer": ["id", "action"], "getReminders": [],
        "workshopImport": ["source"], "workshopRecord": ["action"], "workshopPlay": ["segments"], "workshopStop": [],
        "workshopSave": ["name", "segments"], "workshopOpen": ["path"], "workshopList": [], "workshopEvent": ["name"],
        // LAB-AIRDRAW
        "labCapture": ["on"], "labRead": [], "labEvent": ["name"],
        // CFG-HAPTIC
        "hapticCatalog": [], "hapticRender": [], "hapticPreview": [], "hapticStop": [], "hapticImport": [],
        "hapticExport": ["fileName"], "hapticEvent": ["name"],
        // CFG-TRIGGER
        "triggerAudition": [], "triggerCalibration": ["action"], "triggerFile": ["action"], "triggerEvent": ["name"],
        // CFG-SETUP
        "setupExport": ["kind", "format"], "setupOpen": [], "setupBackups": [], "setupRestore": ["id"], "setupImport": ["token"],
        "setupCancel": ["token"],
        // CFG-LIGHT
        "lightPreview": ["look"],
        // PICK-GUARD
        "physicalConfirmState": [], "physicalConfirmCancel": [], "physicalConfirmTrial": [],
        // AC-SAFE
        "resetBlocks": ["expectedRevision", "blocks"], "factoryReset": [], "factoryResetState": [], "configStatus": [],
        // CFG-WHEEL
        "wheelImportImage": [], "wheelImage": ["path"], "wheelEvent": ["name"],
        // X1: an App's own icon as a droplet picture
        "wheelAppIcon": ["target"],
        // UNIFY: the guided install of the browser extension
        "webExtension": ["action"],
        // XP-310: the driver behind the voice keyboard
        "voiceDriver": ["action"],
        // AC-CLI: the Agent Skill switch
        "agentSkill": ["action"],
        // PICK-AGENT: Agent permission confirmation gate
        "agentPermissions": ["action"],
        // HANDOFF-RECONNECT
        "reconnectHandoff": [],
        // SETTINGS-REACH: 多机切换 › 复制口令
        "handoffPassphrase": [],
        // HOP-WHEEL: 多机切换 › the wheel of computers
        "setComputers": ["computers"],
        // VOICE-OUT: 语音剪辑 > 播放到
        "workshopOutputs": [],
        // MEMO-PATH: 随手记设置 > 打开
        "revealMemoFolder": [],
        // LOGIN-START: 设置 › 通用 › 开机自启
        "setStartAtLogin": ["enabled"], "setUpdateCheck": ["enabled"],
        // AC-COVER B2: the one describer of an app's keys
        "describeKeys": ["config"],
        // AC-COVER B10: 录完自动整理
        "setMemoTidy": ["enabled"], "setMemoTidyOptions": [], "aidaOptions": [], "setAgentProgram": ["agent"], "setMemoTidyInstructions": ["text"], "retryMemoTidy": [], "resolveMemoTidy": ["id", "raise"],
        "memoOriginal": ["name"], "restoreMemoOriginal": ["name", "modified"],
        // TASTE-103: the page tells native code which theme it wears
        "themeShown": ["theme", "derived"],
        // TASTE-105: the page wears and stores themes
        "useTheme": ["id"], "saveTheme": ["id", "theme"],
        // XP-117: the handshake
        "hello": [],
        // FILTER: 工坊 › 滤镜 writes the chain being drawn
        "setFilter": ["chain"],
        // MP-02: 随手记 › 复制 Markdown
        "memoMarkdown": ["name"],
    ]
    private static let hapticCue: Set<String> = ["name", "cue", "materials", "voicing", "cues", "gain", "feel"]
    private let optionalAdded: [String: Set<String>] = [
        "openGuide": ["practice"],
        "testReminder": ["voice"], "workshopPlay": ["from", "to", "output"], "workshopRecord": ["from"], "labCapture": ["effect", "touch"], "labEvent": ["pan", "gain", "material", "pitch"],
        "hapticRender": hapticCue, "hapticPreview": hapticCue, "hapticExport": ["name", "cue", "materials", "voicing", "cues"],
        "triggerAudition": ["l2", "r2"], "triggerCalibration": ["value"], "triggerFile": ["name", "text"],
        "setupExport": ["app", "name"],
        "wheelEvent": ["pan"], "setMemoTidy": ["agent"], "setMemoTidyOptions": ["model", "effort", "forAgent"], "aidaOptions": ["agent", "model", "effort", "forAgent"], "setAgentProgram": ["path"],
        "hello": ["contract"],
        "memoMarkdown": ["title", "tags", "text"],
    ]

    func testCommandTableIsUnchanged() {
        XCTAssertEqual(Set(app.commands.keys), Set(before.keys).union(added.keys))
        for (name, required) in before {
            XCTAssertEqual(app.commands[name]?.required, required, name)
            XCTAssertEqual(app.commands[name]?.optional, optionalBefore[name] ?? [], name)
        }
        for (name, required) in added {
            XCTAssertEqual(app.commands[name]?.required, required, name)
            XCTAssertEqual(app.commands[name]?.optional, optionalAdded[name] ?? [], name)
        }
    }
    func testNoCommandIsInTwoParts() {
        XCTAssertEqual(app.commandParts.map(\.count).reduce(0, +), app.commands.count)
    }

    /// XP-117: the App's commands are exactly contracts/bridge.json's (the generated BridgeContract.requests), with the
    /// same required and optional fields.
    func testTheCommandTableIsTheContract() {
        XCTAssertEqual(Set(app.commands.keys), Set(BridgeContract.requests.keys))
        for (name, request) in BridgeContract.requests {
            XCTAssertEqual(app.commands[name]?.required, request.required, name)
            XCTAssertEqual(app.commands[name]?.optional, request.optional, name)
        }
    }
}
