// The folder as macOS has always done it (moved from ds-pad/ConfigurationStore.swift, the calls and their order
// unchanged): every step down from the root is opened without following links and must be closed to other writers.
#if !os(Windows)
import Foundation

/// Injectable POSIX boundary. Fault tests exercise the production transaction.
package struct ConfigurationFileSystem {
    /// The OS trust anchor; tests use their already-trusted sandbox fixture directory.
    package var directoryRoot = "/"
    package var openAt: (Int32, String, Int32, mode_t) -> Int32 = { openat($0, $1, $2, $3) }
    package var write: (Int32, UnsafeRawPointer, Int) -> Int = { Foundation.write($0, $1, $2) }
    package var sync: (Int32) -> Int32 = { fsync($0) }
    package var close: (Int32) -> Int32 = { Foundation.close($0) }
    package var rename: (Int32, String, Int32, String) -> Int32 = { renameat($0, $1, $2, $3) }
    package var unlink: (Int32, String) -> Int32 = { unlinkat($0, $1, 0) }
    #if os(macOS)
    /// Publish a newly prepared file without ever replacing a concurrent writer.
    /// Keep the ordinary configuration transaction's replacement semantics intact.
    package var exclusiveCreation: Self {
        var copy = self
        copy.rename = { renameatx_np($0, $1, $2, $3, UInt32(RENAME_EXCL)) }
        return copy
    }
    #endif
    package init() {}
    /// For tests: folders are checked from `root` down.
    package init(trusting root: String) { directoryRoot = root }
    package func folder(_ path: String, create: Bool) throws -> any PrivateFolder { try DescriptorFolder(path, create: create, files: self) }
}

package final class DescriptorFolder: PrivateFolder {
    private let files: ConfigurationFileSystem
    private let directory: Int32
    package let identity: FileIdentity

    package init(_ path: String, create: Bool, files: ConfigurationFileSystem) throws {
        self.files = files
        let fd = try Self.open(path, create: create, root: files.directoryRoot)
        var info = stat()
        guard fstat(fd, &info) == 0 else { _ = Foundation.close(fd); throw Files.Failure(.io, errno) }
        directory = fd; identity = Self.stamp(info).identity
    }
    deinit { _ = Foundation.close(directory) }

    private static func stamp(_ info: stat) -> FileStamp {
        FileStamp(identity: FileIdentity(volume: UInt64(truncatingIfNeeded: info.st_dev), high: 0, low: UInt64(truncatingIfNeeded: info.st_ino)),
                  size: Int64(info.st_size), written: [Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec)],
                  changed: [Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)])
    }
    private static func stamp(open fd: Int32) throws -> FileStamp {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Files.Failure(.io, errno) }
        return stamp(info)
    }
    private static func open(_ path: String, create: Bool, root: String) throws -> Int32 {
        guard root.hasPrefix("/"), path == root || path.hasPrefix(root == "/" ? "/" : root + "/") else { throw Files.Failure(.io) }
        var fd = Foundation.open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Files.Failure(.io, errno) }
        do {
            for part in path.dropFirst(root.count).split(separator: "/").map(String.init) {
                guard part != ".", part != ".." else { throw Files.Failure(.io) }
                var next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if next < 0, errno == ENOENT, create {
                    guard mkdirat(fd, part, 0o700) == 0 || errno == EEXIST else { throw Files.Failure(.io, errno) }
                    next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                guard next >= 0 else { throw Files.Failure(.io, errno) }
                _ = Foundation.close(fd); fd = next
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_mode & 0o022 == 0,
                      info.st_uid == 0 || info.st_uid == getuid() else { throw Files.Failure(.io) }
            }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == getuid() else { throw Files.Failure(.io) }
            return fd
        } catch { _ = Foundation.close(fd); throw error }
    }

    package func stamp(_ name: String, most: Int) throws -> FileStamp? {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }; throw Files.Failure(.io, errno)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= Int64(most) else { throw Files.Failure(.notFile) }
        return Self.stamp(info)
    }
    package func read(_ name: String, most: Int) throws -> (FileStamp, Data)? {
        guard let before = try stamp(name, most: most) else { return nil }
        let fd = files.openAt(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0)
        guard fd >= 0 else { throw Files.Failure(.unopened, errno) }
        var open = true
        defer { if open { _ = Foundation.close(fd) } }
        guard try Self.stamp(open: fd) == before else { throw Files.Failure(.changed) }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 8192)
        while bytes.count <= most {
            let count = Foundation.read(fd, &buffer, min(buffer.count, most + 1 - bytes.count))
            guard count >= 0 else { if errno == EINTR { continue }; throw Files.Failure(.io, errno) }
            if count == 0 { break }; bytes.append(contentsOf: buffer.prefix(count))
        }
        guard Int64(bytes.count) == before.size, try Self.stamp(open: fd) == before, try stamp(name, most: most) == before else { throw Files.Failure(.changed) }
        open = false; guard files.close(fd) == 0 else { throw Files.Failure(.io, errno) }
        return (before, bytes)
    }
    package func stage(_ data: Data) throws -> String {
        let name = ".dscontrol-" + UUID().uuidString + ".tmp"
        let fd = files.openAt(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Files.Failure(.io, errno) }
        var open = true, success = false
        defer {
            if open { _ = Foundation.close(fd) }
            if !success { _ = files.unlink(directory, name) }
        }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = files.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0, count <= raw.count - offset else { throw Files.Failure(.io, errno) }
                offset += count
            }
        }
        guard files.sync(fd) == 0 else { throw Files.Failure(.io, errno) }
        open = false; guard files.close(fd) == 0 else { throw Files.Failure(.io, errno) }
        success = true; return name
    }
    package func rename(_ name: String, to other: String) -> Bool { files.rename(directory, name, directory, other) == 0 }
    package func remove(_ name: String) -> Bool { files.unlink(directory, name) == 0 }
}
#endif
