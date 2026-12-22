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
    func scan(_ extended: Bool = false) throws -> Report {
        try cleaner.scan(downloads: extended, trash: extended, installed: { $0 == "dev.example.Editor" })
    }
    func clean() throws { try FileManager.default.removeItem(at: home) }
}

@Test func categoriesAreDistinctAndPersonalFoldersOptIn() throws {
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
    #expect(report.items.count == 6)
    #expect(report.groups[.caches]?.count == 1)
    #expect(report.groups[.remains]?.count == 1)
    #expect(report.groups[.tools]?.count == 3)
    #expect(report.groups[.logs]?.count == 1)
    #expect(try f.scan(true).items.count == 8)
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
