// How AIDA's Agents are started on Windows. What AIDA does is `AidaFlow` (DSAudio), its window
// DSApp's `AidaPage`.
import DSAudio
import DSRuntime

package enum WindowsAida {
    package static func launch(_ id: String, _ text: String, _ front: String?, _ thread: String?, _ options: AidaSettings.Options) -> MemoTidyRunner.Launch? {
        launch(WindowsTidy.agents(), id, text: text, front: front, thread: thread, options: options)
    }
    /// The program itself, as the tidy job is started; Codex outside its sandbox (`AidaTurn.arguments`).
    static func launch(_ agents: MemoTidyAgents, _ id: String, text: String, front: String?, thread: String?, options: AidaSettings.Options = .init()) -> MemoTidyRunner.Launch? {
        let gated = MemoTidyAgents.known.contains { $0.id == id && $0.gated }
        guard let dsctl = agents.dsctl, let path = gated ? dsctl : agents.path(id),
              let words = AidaTurn.arguments(id, text, front: front, thread: thread, dsctl: dsctl, sandboxed: false,
                                                 model: options.model, effort: options.effort) else { return nil }
        return .init(executable: path, arguments: words, environment: WindowsTidy.environment(dsctl, as: AidaTurn.name(id), gated: gated ? id : nil).merging(agents.place(id)) { $1 })
    }
}
