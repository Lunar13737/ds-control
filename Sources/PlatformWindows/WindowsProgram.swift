// What this program knows about itself.
import Foundation
import WinSDK

public enum WindowsProgram {
    /// The full path of the running program.
    public static let path: String = {
        var name = [WCHAR](repeating: 0, count: 32768)
        let length = Int(GetModuleFileNameW(nil, &name, DWORD(name.count)))
        return String(decoding: name.prefix(length), as: UTF16.self)
    }()
    /// It runs below an ordinary program (0x2000) and can write nothing of the user's. Windows does that to a program whose file is
    /// marked low, as DeepSeek Harness's sandbox marks everything in its workspace, for good (issue 15).
    public static let lowered = InputSystem.integrity(GetCurrentProcess()).map { $0 < 0x2000 } ?? false
    /// The version in its resources (scripts/win/build-app.ps1); nil in a build without them.
    public static let version: String? = {
        guard let found = FindResourceW(nil, UnsafePointer<WCHAR>(bitPattern: 1), UnsafePointer<WCHAR>(bitPattern: 16)),          // RT_VERSION
              let loaded = LoadResource(nil, found), let bytes = LockResource(loaded) else { return nil }
        // VS_FIXEDFILEINFO begins with its signature.
        let data = UnsafeRawBufferPointer(start: bytes, count: Int(SizeofResource(nil, found)))
        for at in stride(from: 0, to: data.count - 16, by: 4) where data.loadUnaligned(fromByteOffset: at, as: UInt32.self) == 0xFEEF04BD {
            let high = data.loadUnaligned(fromByteOffset: at + 8, as: UInt32.self), low = data.loadUnaligned(fromByteOffset: at + 12, as: UInt32.self)
            return "\(high >> 16).\(high & 0xFFFF).\(low >> 16)"
        }
        return nil
    }()
}
