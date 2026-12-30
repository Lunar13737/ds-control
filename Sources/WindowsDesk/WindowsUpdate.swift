// What a newer version (UpdateFlow, DSAudio) needs of Windows: the installer people download does all of it, asked not to show itself.
import DSApp
import DSBase
import Foundation
import PlatformWindows

extension UpdateParts {
    package static let thisComputer = UpdateParts(
        current: WindowsProgram.version, ending: "-windows-x64.exe", folder: URL(fileURLWithPath: AppFolders.data() + "/update", isDirectory: true),
        fetch: { WindowsFetch.file($0, to: $1, progress: $2) }, signed: { WindowsFetch.signed($0, $1, by: $2) }, replace: { WindowsFetch.install($0) })
}
