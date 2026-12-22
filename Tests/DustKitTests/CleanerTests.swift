import Testing
import Foundation
@testable import DustKit

private struct Fixture {
    let home = URL(filePath: "/private/tmp").appending(path: UUID().uuidString)
    var cleaner: Cleaner { Cleaner(home: home, appFolders: [home.appending(path: "Applications")]) }
    @discardableResult
    func file(_ path: String, data: String = "fixture") throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(data.utf8).write(to: url)
        return url
    }
    func scan() throws -> Report {
        try cleaner.scan(installed: { $0 == "dev.example.Editor" })
    }
    func clean() throws { try FileManager.default.removeItem(at: home) }
}

@Test func fullAnalysisIncludesDownloadsAndTrash() throws {
    let f = Fixture()
    defer { try? f.clean() }
    for path in ["Library/Caches/dev.example.Editor/cache", "Library/Caches/dev.example.Gone/cache",
                 "Library/Caches/Homebrew/cache", ".cargo/registry/cache/item", ".npm/_cacache/item",
                 "Library/Caches/com.apple.Test/file", "Documents/private", "Library/Logs/recent.log",
                 "Downloads/recent.zip", ".Trash/item"] { try f.file(path) }
    for path in ["Downloads/old.dmg", "Library/Logs/old.log"] {
        let url = try f.file(path)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: url.path)
    }
    let report = try f.scan()
    #expect(report.items.count == 9)
    #expect(report.groups[.caches]?.count == 1)
    #expect(report.groups[.remains]?.count == 1)
    #expect(report.groups[.tools]?.count == 3)
    #expect(report.groups[.logs]?.count == 1)
    #expect(report.groups[.downloads]?.count == 1)
    #expect(report.groups[.installers]?.count == 1)
    #expect(report.groups[.trash]?.count == 1)
}

@Test func personalFilesAreRecursiveDistinctAndProtectOneDuplicate() throws {
    let f = Fixture()
    defer { try? f.clean() }
    let original = try f.file("Documents/nested/original.bin", data: String(repeating: "a", count: 1_000_000))
    let copy = try f.file("Downloads/nested/copy.bin", data: String(repeating: "a", count: 1_000_000))
    let sameSize = try f.file("Downloads/nested/different.bin", data: String(repeating: "b", count: 1_000_000))
    let old = try f.file("Documents/old.mov", data: String(repeating: "c", count: 10_000_000))
    try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: old.path)
    let big = try f.file("Movies/nested/large.mov")
    let handle = try FileHandle(forWritingTo: big)
    try handle.truncate(atOffset: 500_000_000)
    try handle.close()
    try f.file("Pictures/Archive.photoslibrary/internal.dmg")
    try f.file("Library/Application Support/important.dmg")
    try FileManager.default.createSymbolicLink(at: f.home.appending(path: "Downloads/link"), withDestinationURL: original)
    let report = try f.scan()
    let duplicates = try #require(report.groups[.duplicates])
    #expect(duplicates.count == 2)
    #expect(duplicates.first?.id == original && duplicates.first?.selectable == false)
    #expect(duplicates.last?.id == copy && duplicates.last?.selectable == true)
    #expect(report.groups[.downloads]?.map(\.id) == [sameSize])
    #expect(report.groups[.large]?.map(\.id) == [big])
    #expect(report.groups[.old]?.map(\.id) == [old])
    #expect(report.items.count == Set(report.items.map(\.id)).count)
    #expect(report.defaultSelection == Set([copy, sameSize, old]))
    try f.file("Documents/nested/original.bin", data: "changed")
    #expect(Deletion.erase([try #require(duplicates.last)]).deleted == 0)
    #expect(FileManager.default.fileExists(atPath: copy.path))
}

@Test func findsNestedLogsAndSandboxedAppCaches() throws {
    let f = Fixture()
    defer { try? f.clean() }
    let cache = try f.file("Library/Containers/dev.example.Editor/Data/Library/Caches/cache")
    try f.file("Library/Containers/dev.example.Editor/Data/Documents/private")
    let log = try f.file("Library/Logs/editor/nested/old.log.gz")
    try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: log.path)
    let report = try f.scan()
    #expect(report.groups[.caches]?.map(\.id) == [cache.deletingLastPathComponent()])
    #expect(report.groups[.logs]?.map(\.id) == [log])
    #expect(report.defaultSelection.count == 2)
}

@Test func deleteOnlyConfirmedItemsEvenWithDuplicateSelection() throws {
    let f = Fixture()
    defer { try? f.clean() }
    let kept = try f.file("Library/Caches/dev.example.Keep/data")
    let target = try f.file("Library/Caches/dev.example.Editor/nested/cache")
    let item = try #require(f.scan().groups[.caches]?.first)
    let busy = Deletion.perform([item], running: { _ in true })
    #expect(busy.deleted == 0 && busy.errors.count == 1)
    #expect(FileManager.default.fileExists(atPath: target.path))
    let result = Deletion.erase([item, item])
    #expect(result.deleted == 1 && result.errors.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: target.path))
    #expect(FileManager.default.fileExists(atPath: kept.path))
}

@Test func changedSubtreesAndSymlinkSubstitutionAreRefused() throws {
    let f = Fixture()
    defer { try? f.clean() }
    let path = "Library/Caches/dev.example.Editor/nested/data"
    let original = try f.file(path)
    let item = try #require(f.scan().items.first)
    try f.file(path, data: "updated")
    #expect(Deletion.erase([item]).deleted == 0)
    let newItem = try #require(f.scan().items.first)
    let moved = f.home.appending(path: "private")
    try FileManager.default.moveItem(at: newItem.id, to: moved)
    try FileManager.default.createSymbolicLink(at: newItem.id, withDestinationURL: moved)
    #expect(try f.scan().items.isEmpty)
    #expect(Deletion.erase([newItem]).deleted == 0)
    #expect(try Data(contentsOf: original) == Data("updated".utf8))
}

@Test func symlinksInsidePackagesAreNeverFollowed() throws {
    let f = Fixture()
    defer { try? f.clean() }
    let outside = try f.file("personal/photo")
    let inside = try f.file("Library/Caches/dev.example.Editor/data")
    try FileManager.default.createSymbolicLink(at: inside.deletingLastPathComponent().appending(path: "link"),
                                              withDestinationURL: outside.deletingLastPathComponent())
    let item = try #require(f.scan().items.first)
    #expect(Deletion.erase([item]).deleted == 1)
    #expect(FileManager.default.fileExists(atPath: outside.path))
}

@Test func applicationSupportProtectedAndIDsValidated() throws {
    #expect(!Cleaner.validID("dev../etc/"))
    #expect(!Cleaner.validID(".."))
    let f = Fixture()
    defer { try? f.clean() }
    try f.file("Applications/Editor.app/Contents/Info.plist", data:
        "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>dev.example.Editor</string></dict></plist>")
    try f.file("Library/Preferences/dev.example.Editor.plist")
    try f.file("Library/Preferences/dev.example.Editor.More.plist")
    let protected = try f.file("Library/Application Support/dev.example.Editor/doc")
    let app = try #require(f.cleaner.applications().apps.first)
    #expect(app.files.count == 2)
    let result = Deletion.erase(app.files)
    #expect(result.deleted == 1 && result.errors.count == 1)
    #expect(FileManager.default.fileExists(atPath: protected.path))
    #expect(FileManager.default.fileExists(atPath: app.id.path))
}
