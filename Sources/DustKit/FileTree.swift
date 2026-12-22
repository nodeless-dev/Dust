import Darwin
import CryptoKit
import Foundation

/// Snapshot of the directory entry and its contents. Only valid within this process.
package struct FileNode: Identifiable, Sendable {
    package let url: URL
    package var id: URL { url }
    package var name: String { url.lastPathComponent }
    package let directory: Bool
    package let modified: Date
    package let bytes: Int64
    package let logicalBytes: Int64
    package let incomplete: Bool
    let stamp: Int
    let links: Int
}

package struct Listing: Sendable {
    package var nodes: [FileNode] = []
    package var missed = 0
    package init() {}
    package var bytes: Int64 { nodes.reduce(0) { $0 + $1.bytes } }
}

struct PersonalFile: Sendable {
    let node: FileNode
    let logicalSize: Int64
    let download: Bool
}

/// Walk with directory descriptors. Don't follow links, open file contents or cross mount points.
package enum FileTree {
    private static let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY

    private struct Measure {
        var bytes: Int64 = 0
        var stamp = 0
        var incomplete = false

        var manifest: Set<Int>?

        mutating func record(_ item: stat, name: UnsafePointer<CChar>) {
            var hash = Hasher()
            hash.combine(item.st_dev)
            hash.combine(item.st_ino)
            hash.combine(item.st_mode)
            hash.combine(item.st_size)
            hash.combine(item.st_ctimespec.tv_sec)
            hash.combine(item.st_ctimespec.tv_nsec)
            hash.combine(bytes: UnsafeRawBufferPointer(start: name, count: strlen(name)))
            // Enumeration order is not guaranteed between preview and confirmation.
            let fingerprint = hash.finalize()
            stamp &+= fingerprint
            manifest?.insert(fingerprint)
            if item.st_mode & S_IFMT == S_IFREG {
                bytes += max(0, item.st_blocks) * 512
            }
        }
    }

    private static func entries(_ fd: Int32, _ body: (UnsafePointer<CChar>) throws -> Void) throws {
        guard let directory = fdopendir(fd) else {
            close(fd)
            throw CocoaError(.fileReadNoPermission)
        }
        defer { closedir(directory) }
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let item = readdir(directory) else {
                if errno != 0 { throw CocoaError(.fileReadUnknown) }
                break
            }
            try withUnsafePointer(to: &item.pointee.d_name) {
                try $0.withMemoryRebound(to: CChar.self, capacity: Int(item.pointee.d_namlen) + 1) { name in
                    if name[0] == 46 && (name[1] == 0 || (name[1] == 46 && name[2] == 0)) { return }
                    try body(name)
                }
            }
        }
    }

    private static func walk(_ fd: Int32, device: dev_t, depth: Int, result: inout Measure) throws {
        guard fd >= 0 else { result.incomplete = true; return }
        do {
            try entries(fd) { name in
                var item = stat()
                guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0, item.st_dev == device else {
                    result.incomplete = true
                    return
                }
                result.record(item, name: name)
                if item.st_mode & S_IFMT == S_IFDIR {
                    guard depth < 128 else { result.incomplete = true; return }
                    try walk(openat(fd, name, flags), device: device, depth: depth + 1, result: &result)
                }
            }
        } catch is CancellationError { throw CancellationError() }
        catch { result.incomplete = true }
    }

    private static func measure(_ url: URL, fd: Int32, name: UnsafePointer<CChar>, item: stat) throws -> FileNode {
        let directory = item.st_mode & S_IFMT == S_IFDIR
        var result = Measure()
        result.record(item, name: name)
        if directory {
            try walk(openat(fd, name, flags), device: item.st_dev, depth: 0, result: &result)
        }
        return FileNode(url: URL(filePath: url.path, directoryHint: directory ? .isDirectory : .notDirectory), directory: directory,
                        modified: Date(timeIntervalSince1970: Double(item.st_mtimespec.tv_sec)),
                        bytes: result.bytes, logicalBytes: directory ? result.bytes : item.st_size,
                        incomplete: result.incomplete, stamp: result.stamp, links: Int(item.st_nlink))
    }

    static func read(_ url: URL) throws -> FileNode? {
        try Task.checkCancellation()
        let fd = open(url.deletingLastPathComponent().path, flags)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { close(fd) }
        return try url.lastPathComponent.withCString { name in
            var item = stat()
            guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadUnknown)
            }
            guard [S_IFREG, S_IFDIR].contains(item.st_mode & S_IFMT) else { return nil }
            return try measure(url, fd: fd, name: name, item: item)
        }
    }

    /// Rebuild the preview under an open parent descriptor. The manifest is kept only for
    /// this one selection, and prevents deleting new entries created during the operation.
    static func erase(_ preview: FileNode) throws {
        let parent = open(preview.url.deletingLastPathComponent().path, flags)
        guard parent >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(parent) }
        try preview.name.withCString { name in
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw CocoaError(.fileNoSuchFile) }
            var snapshot = Measure(manifest: [])
            snapshot.record(info, name: name)
            if preview.directory {
                try walk(openat(parent, name, flags), device: info.st_dev, depth: 0, result: &snapshot)
            }
            guard !snapshot.incomplete, preview.stamp == snapshot.stamp, preview.bytes == snapshot.bytes,
                  let manifest = snapshot.manifest else { throw Changed() }
            try unlinkReviewed(parent: parent, name: name, manifest: manifest)
        }
    }

    struct Changed: LocalizedError {
        var errorDescription: String? { "Contenu modifié ou inaccessible. Relancez l’analyse." }
    }

    private static func unlinkReviewed(parent: Int32, name: UnsafePointer<CChar>, manifest: Set<Int>) throws {
        var before = stat()
        guard fstatat(parent, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw Changed() }
        var current = Measure()
        current.record(before, name: name)
        guard manifest.contains(current.stamp) else { throw Changed() }
        let directory = before.st_mode & S_IFMT == S_IFDIR
        if directory {
            let child = openat(parent, name, flags)
            guard child >= 0 else { throw CocoaError(.fileWriteNoPermission) }
            try entries(child) {
                try unlinkReviewed(parent: child, name: $0, manifest: manifest)
            }
            var after = stat()
            guard fstatat(parent, name, &after, AT_SYMLINK_NOFOLLOW) == 0,
                  after.st_ino == before.st_ino, after.st_dev == before.st_dev else { throw Changed() }
        }
        guard unlinkat(parent, name, directory ? AT_REMOVEDIR : 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    package static func list(_ root: URL, optional: Bool = false,
                             include: (String, Bool, Int64, Date) -> Bool = { _, _, _, _ in true }) throws -> Listing {
        var result = Listing()
        let fd = open(root.path, flags)
        guard fd >= 0 else {
            if optional && errno == ENOENT { return result }
            throw CocoaError(.fileReadNoPermission)
        }
        var parent = stat()
        guard fstat(fd, &parent) == 0 else { close(fd); throw CocoaError(.fileReadUnknown) }
        try entries(fd) { name in
            guard let text = String(validatingCString: name) else { result.missed += 1; return }
            var item = stat()
            guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0, parent.st_dev == item.st_dev else {
                result.missed += 1
                return
            }
            let directory = item.st_mode & S_IFMT == S_IFDIR
            guard directory || item.st_mode & S_IFMT == S_IFREG,
                  include(text, directory, item.st_size, Date(timeIntervalSince1970: Double(item.st_mtimespec.tv_sec))) else { return }
            let url = root.appending(path: text, directoryHint: directory ? .isDirectory : .notDirectory)
            let node = try measure(url, fd: fd, name: name, item: item)
            result.nodes.append(node)
            if node.incomplete { result.missed += 1 }
        }
        result.nodes.sort { $0.bytes > $1.bytes }
        return result
    }

    static func directoryNames(_ root: URL) throws -> [String] {
        let fd = open(root.path, flags)
        guard fd >= 0 else {
            if errno == ENOENT { return [] }
            throw CocoaError(.fileReadNoPermission)
        }
        var parent = stat()
        guard fstat(fd, &parent) == 0 else { close(fd); throw CocoaError(.fileReadUnknown) }
        var names: [String] = []
        try entries(fd) { name in
            guard let text = String(validatingCString: name), !text.hasPrefix(".") else { return }
            var item = stat()
            guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0,
                  item.st_dev == parent.st_dev, item.st_mode & S_IFMT == S_IFDIR else { return }
            names.append(text)
        }
        return names
    }

    /// Explore visible personal folders without entering app bundles, libraries, links or other volumes.
    static func personalFiles(_ home: URL) throws -> (files: [PersonalFile], missed: Int) {
        var files: [PersonalFile] = []
        var missed = 0
        let packageExtensions: Set<String> = ["app", "bundle", "framework", "photoslibrary", "musiclibrary", "imovielibrary", "fcpbundle", "sparsebundle", "vmwarevm", "pvm", "xcodeproj", "xcworkspace", "rtfd", "pages", "numbers", "key", "logicx", "band"]
        let fd = open(home.path, flags)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        var root = stat()
        guard fstat(fd, &root) == 0 else { close(fd); throw CocoaError(.fileReadUnknown) }

        func visit(_ fd: Int32, _ folder: URL, depth: Int, download: Bool) throws {
            guard fd >= 0 else { missed += 1; return }
            do {
                try entries(fd) { name in
                    guard let text = String(validatingCString: name) else { missed += 1; return }
                    guard !text.hasPrefix("."), text != "node_modules",
                          !(depth == 0 && ["Library", "Applications"].contains(text)) else { return }
                    var item = stat()
                    guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else { missed += 1; return }
                    guard item.st_dev == root.st_dev, item.st_flags & UInt32(SF_DATALESS) == 0 else { return }
                    let url = folder.appending(path: text)
                    let isDownload = download || (depth == 0 && text == "Downloads")
                    if item.st_mode & S_IFMT == S_IFDIR {
                        guard depth < 128 else { missed += 1; return }
                        if packageExtensions.contains(url.pathExtension.lowercased()) ||
                            (!url.pathExtension.isEmpty && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true) { return }
                        try visit(openat(fd, name, flags), url, depth: depth + 1, download: isDownload)
                    } else if item.st_mode & S_IFMT == S_IFREG, item.st_blocks > 0 {
                        let ext = url.pathExtension.lowercased()
                        guard !["partial", "crdownload", "download", "part"].contains(ext),
                              isDownload || item.st_size >= 1_000_000 || ["dmg", "pkg", "xip", "iso"].contains(ext) else { return }
                        let node = try measure(url, fd: fd, name: name, item: item)
                        files.append(PersonalFile(node: node, logicalSize: item.st_size, download: isDownload))
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch { missed += 1 }
        }
        try visit(fd, home, depth: 0, download: false)
        return (files, missed)
    }

    /// Hash only regular, local files whose identity still matches the inventory.
    static func digest(_ node: FileNode) throws -> SHA256.Digest {
        let fd = open(node.url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw Changed() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        func unchanged() -> Bool {
            var item = stat()
            guard fstat(fd, &item) == 0, item.st_mode & S_IFMT == S_IFREG,
                  item.st_flags & UInt32(SF_DATALESS) == 0 else { return false }
            var snapshot = Measure()
            node.name.withCString { snapshot.record(item, name: $0) }
            return snapshot.stamp == node.stamp && snapshot.bytes == node.bytes
        }
        guard unchanged() else { throw Changed() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard unchanged() else { throw Changed() }
        return hash.finalize()
    }
}
