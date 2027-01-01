// System prompts use the operating system language before the App can present its own UI.
// Build both the fallback Info.plist and the localized values from the packaged dictionaries.
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/package-localizations.swift <App Contents>\n".utf8))
    exit(64)
}
let contents = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let resources = contents.appendingPathComponent("Resources")
let info = contents.appendingPathComponent("Info.plist")
let usage = [
    "NSMicrophoneUsageDescription": "app.privacy.microphone",
    "NSSpeechRecognitionUsageDescription": "app.privacy.speechRecognition",
    "NSLocalNetworkUsageDescription": "app.privacy.localNetwork",
]
func write(_ dictionary: [String: Any], to url: URL) throws {
    try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        .write(to: url, options: .atomic)
}
do {
    guard var fallback = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil)
        as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
    for language in ["en", "zh-Hans"] {
        let source = resources.appendingPathComponent("locales/\(language).json")
        let text = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: source))
        var prompts = [String: String]()
        for (name, key) in usage {
            guard let value = text[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                FileHandle.standardError.write(Data("Missing \(key) in \(source.path)\n".utf8))
                exit(1)
            }
            prompts[name] = value
            if language == "en" { fallback[name] = value }
        }
        let folder = resources.appendingPathComponent("\(language).lproj")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(prompts, to: folder.appendingPathComponent("InfoPlist.strings"))
    }
    try write(fallback, to: info)
} catch {
    FileHandle.standardError.write(Data("Could not package localizations: \(error)\n".utf8))
    exit(1)
}
