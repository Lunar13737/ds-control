// Aida+Mac.swift — how AIDA's Agents are started on the Mac. What AIDA does is `AidaFlow`
// (DSAudio), its window DSApp's `AidaPage`.

import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation

enum MacAida {
    /// The local App never installs a Skill into any account or shared home.
    /// The constructor is inert. Only opening AIDA or its options prepares a copy.
    static let localSkill: LocalAidaSkill? = AppPolicy.localBuild
        ? isolatedSkill(data: URL(fileURLWithPath: AppFolders.data(), isDirectory: true),
                        contents: Bundle.main.bundleURL.appendingPathComponent("Contents", isDirectory: true),
                        version: AppBundle.version() ?? "") : nil

    static func isolatedSkill(data: URL, contents: URL, version: String, files: ConfigurationFileSystem = .init()) -> LocalAidaSkill {
        LocalAidaSkill(data: data, contents: contents, version: version, exclusiveFiles: files.exclusiveCreation)
    }

    /// How an Agent is started for a message.
    static func launch(_ agents: MemoTidyAgents, _ id: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch? {
        agents.aida(id, text: text, front: front, thread: thread, model: options.model, effort: options.effort, shell: MemoTidyAgents.shell())
            .map { .init(executable: $0.executable, arguments: $0.arguments, environment: $0.environment) }
    }

    /// Before 0.6.1 its place was kept in the preferences, as the bottom left corner of a window counted from the bottom of
    /// the primary screen, which is so many points high.
    static func bringPlace(from old: UserDefaults, to local: LocalStore, height: Double) {
        guard local.string(forKey: "aidaPlace") == nil, let at = old.array(forKey: "Aida.panelPlace") as? [Double], at.count == 2 else { return }
        local.set([at[0], height - at[1] - AidaShape.size.height].map { String(Int($0.rounded())) }.joined(separator: ","), forKey: "aidaPlace")
        old.removeObject(forKey: "Aida.panelPlace")
    }
}
