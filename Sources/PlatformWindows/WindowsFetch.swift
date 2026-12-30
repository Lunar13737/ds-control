// What a newer version needs of Windows (UpdateFlow, DSAudio): loading a file, and the signature's arithmetic (CWinFetch.h).
import CWinShim
import Foundation

private final class Box {
    let progress: (Int64, Int64) -> Bool
    init(_ progress: @escaping (Int64, Int64) -> Bool) { self.progress = progress }
}

public enum WindowsFetch {
    /// `progress`: so far, of how much (0: not known); false stops it.
    public static func file(_ address: URL, to file: URL, progress: @escaping (Int64, Int64) -> Bool) -> Bool {
        let box = Box(progress)
        return withExtendedLifetime(box) {
            ds5_fetch(wide(address.absoluteString), wide(native(file)), { context, done, all in
                Unmanaged<Box>.fromOpaque(context!).takeUnretainedValue().progress(done, all) ? 1 : 0
            }, Unmanaged.passUnretained(box).toOpaque()) == 0
        }
    }
    /// ECDSA on P-256 over the SHA-256 of `data`; `signature` is r and s, `key` x and y.
    public static func signed(_ data: Data, _ signature: Data, by key: Data) -> Bool {
        guard signature.count == 64, key.count == 64 else { return false }
        return ds5_signed(Array(data), UInt32(data.count), Array(signature), Array(key)) == 1
    }
    /// The installer by itself, without a window: it asks this program to quit, puts the new one in its place and opens DS Control again,
    /// the new one or, when that failed, the one that is still there (scripts/win/setup, `--reopen`).
    public static func install(_ installer: URL) -> Bool { WindowsPanels.start(native(installer), "--quiet --reopen") }

    private static func native(_ file: URL) -> String { file.path.replacingOccurrences(of: "/", with: "\\") }
}
