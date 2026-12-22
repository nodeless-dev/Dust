import AppKit
import CryptoKit
import Foundation

package enum CleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case caches = "Caches d’applications"
    case remains = "Résidus possibles"
    case tools = "Caches de développement"
    case logs = "Journaux et rapports"
    case downloads = "Téléchargements"
    case installers = "Installateurs et images disque"
    case large = "Fichiers volumineux"
    case old = "Fichiers anciens"
    case duplicates = "Doublons exacts"
    case backups = "Sauvegardes et archives"
    case trash = "Corbeille"
    package var id: Self { self }
}

package struct Candidate: Identifiable, Sendable {
    package let node: FileNode
    package var id: URL { node.url }
    package let label: String
    package var owner: String?
    package var protected = false
    var duplicateOf: FileNode?
    package var selectable: Bool {
        !protected && !node.incomplete && (node.directory || node.links == 1)
    }
}

package struct Report: Sendable {
    package var groups: [CleanupCategory: [Candidate]] = [:]
    package var missed = 0
    package var date = Date()
    package var items: [Candidate] { CleanupCategory.allCases.flatMap { groups[$0] ?? [] } }
    package var bytes: Int64 { items.filter(\.selectable).reduce(0) { $0 + $1.node.bytes } }
    package var defaultSelection: Set<URL> {
        Set(items.filter { $0.selectable && max($0.node.logicalBytes, $0.node.bytes) < Cleaner.largeFileBytes }.map(\.id))
    }

    mutating func add(_ candidate: Candidate, to category: CleanupCategory) {
        if candidate.node.bytes > 0 { groups[category, default: []].append(candidate) }
    }
}

package struct Cleaner: Sendable {
    static let largeFileBytes: Int64 = 500_000_000
    let home: URL
    let appFolders: [URL]
    package init(home: URL = FileManager.default.homeDirectoryForCurrentUser, appFolders: [URL]? = nil) {
        self.home = home
        self.appFolders = appFolders ?? [URL(filePath: "/Applications"), home.appending(path: "Applications")]
    }

    static func validID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy {
            !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    static func excluded(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.hasPrefix("com.apple.") || lower == "dev.nodeless.dust"
    }

    package func scan(now: Date = Date(),
                      installed: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
                      progress: (CleanupCategory) -> Void = { _ in }) throws -> Report {
        var report = Report()
        func list(_ path: String, _ include: (String, Bool, Int64, Date) -> Bool) throws -> [FileNode] {
            do {
                let listing = try FileTree.list(home.appending(path: path), optional: true, include: include)
                report.missed += listing.missed
                return listing.nodes
            } catch is CancellationError { throw CancellationError() }
            catch { report.missed += 1; return [] }
        }
        func directories(_ path: String) throws -> [String] {
            do { return try FileTree.directoryNames(home.appending(path: path)) }
            catch is CancellationError { throw CancellationError() }
            catch { report.missed += 1; return [] }
        }

        progress(.caches)
        let tools = ["Homebrew", "pip", "uv", "org.swift.swiftpm", "CocoaPods", "Yarn", "pnpm", "go-build", "com.apple.dt.Xcode"]
        let browserCaches = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
        let caches = try list("Library/Caches") { name, folder, _, _ in
            folder && !name.hasPrefix(".") && (tools.contains(name) || browserCaches.contains(name) || !Self.excluded(name))
        }
        for node in caches {
            try Task.checkCancellation()
            if tools.contains(node.name) {
                let owner = node.name == "com.apple.dt.Xcode" ? node.name : nil
                report.add(Candidate(node: node, label: "Cache de développement", owner: owner), to: .tools)
            } else {
                let identifier = Self.validID(node.name) ? node.name : nil
                let known = browserCaches.contains(node.name) || (identifier.map(installed) ?? false)
                let group: CleanupCategory = known || (identifier != nil && node.name.split(separator: ".").count < 3) ? .caches : .remains
                let label = group == .remains ? "Cache sans app identifiée" : "Cache d’application"
                report.add(Candidate(node: node, label: label, owner: identifier), to: group)
            }
        }
        for id in try directories("Library/Containers") where Self.validID(id) && (!Self.excluded(id) || browserCaches.contains(id)) {
            try Task.checkCancellation()
            let path = "Library/Containers/\(id)/Data/Library/Caches"
            do {
                if let node = try FileTree.read(home.appending(path: path)) {
                    if node.incomplete { report.missed += 1 }
                    report.add(Candidate(node: node, label: "Cache d’application sandboxée", owner: id), to: .caches)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { report.missed += 1 }
        }

        progress(.tools)
        for (path, label) in [(".npm/_cacache", "npm"), (".cargo/registry/cache", "Cargo"),
                              (".gradle/caches", "Gradle"), (".bun/install/cache", "Bun"),
                              (".cache/uv", "uv"), (".cache/pip", "pip"), (".cache/go-build", "Go")] {
            do {
                if let node = try FileTree.read(home.appending(path: path)) {
                    if node.incomplete { report.missed += 1 }
                    report.add(Candidate(node: node, label: label), to: .tools)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { report.missed += 1 }
        }
        for node in try list("Library/Developer/Xcode/DerivedData", { name, dir, _, _ in dir && !name.hasPrefix(".") }) {
            report.add(Candidate(node: node, label: "Xcode · DerivedData", owner: "com.apple.dt.Xcode"), to: .tools)
        }
        for node in try list("Library/Developer/Xcode/iOS DeviceSupport", { name, dir, _, _ in dir && !name.hasPrefix(".") }) {
            report.add(Candidate(node: node, label: "Xcode · Support des appareils", owner: "com.apple.dt.Xcode"), to: .tools)
        }

        progress(.logs)
        func logs(_ path: String, depth: Int) throws {
            for node in try list(path, { name, dir, _, date in
                !dir && !name.hasPrefix(".") && now.timeIntervalSince(date) >= 7 * 86400 &&
                (["log", "ips", "crash", "hang", "spin"].contains((name as NSString).pathExtension.lowercased()) || name.lowercased().contains(".log."))
            }) {
                report.add(Candidate(node: node, label: "Rapport de plus de 7 jours"), to: .logs)
            }
            guard depth < 32 else { report.missed += 1; return }
            for name in try directories(path) { try logs(path + "/" + name, depth: depth + 1) }
        }
        try logs("Library/Logs", depth: 0)
        progress(.backups)
        for node in try list("Library/Application Support/MobileSync/Backup", { name, dir, _, _ in dir && !name.hasPrefix(".") }) {
            report.add(Candidate(node: node, label: "Sauvegarde iPhone ou iPad"), to: .backups)
        }
        for day in try directories("Library/Developer/Xcode/Archives") {
            let path = "Library/Developer/Xcode/Archives/" + day
            for archive in try list(path, { name, dir, _, _ in dir && name.hasSuffix(".xcarchive") }) {
                report.add(Candidate(node: archive, label: "Archive Xcode", owner: "com.apple.dt.Xcode"), to: .backups)
            }
        }

        progress(.large)
        let personal = try FileTree.personalFiles(home)
        report.missed += personal.missed
        progress(.duplicates)
        var classified = Set<URL>()
        let possibleDuplicates = Dictionary(grouping: personal.files.filter { $0.logicalSize >= 1_000_000 && $0.node.links == 1 }, by: \.logicalSize)
        for files in possibleDuplicates.values where files.count > 1 {
            try Task.checkCancellation()
            var matches: [SHA256.Digest: [PersonalFile]] = [:]
            for file in files {
                do { matches[try FileTree.digest(file.node), default: []].append(file) }
                catch is CancellationError { throw CancellationError() }
                catch { report.missed += 1 }
            }
            for duplicates in matches.values where duplicates.count > 1 {
                // Prefer an original outside Downloads; the other copies can be reviewed.
                let sorted = duplicates.sorted {
                    if $0.download != $1.download { return !$0.download }
                    return $0.node.url.path < $1.node.url.path
                }
                guard let original = sorted.first else { continue }
                report.add(Candidate(node: original.node, label: "Exemplaire conservé", protected: true), to: .duplicates)
                classified.insert(original.node.url)
                for copy in sorted.dropFirst() {
                    report.add(Candidate(node: copy.node, label: "Copie exacte de \(original.node.name)", duplicateOf: original.node), to: .duplicates)
                    classified.insert(copy.node.url)
                }
            }
        }
        progress(.downloads)
        let oldDate = now.addingTimeInterval(-90 * 86400)
        for file in personal.files where !classified.contains(file.node.url) {
            try Task.checkCancellation()
            let node = file.node
            let category: CleanupCategory
            let label: String
            if ["dmg", "pkg", "xip", "iso"].contains(node.url.pathExtension.lowercased()) {
                category = .installers; label = "Installateur ou image disque"
            } else if file.logicalSize >= Self.largeFileBytes {
                category = .large; label = "Au moins 500 Mo"
            } else if file.logicalSize >= 10_000_000 && node.modified <= oldDate {
                category = .old; label = "Modifié il y a plus de 90 jours"
            } else if file.download {
                category = .downloads; label = "Fichier téléchargé"
            } else { continue }
            report.add(Candidate(node: node, label: label), to: category)
        }
        progress(.trash)
        for node in try list(".Trash", { name, _, _, _ in name != ".DS_Store" }) {
            report.add(Candidate(node: node, label: "Dans la Corbeille"), to: .trash)
        }
        for category in CleanupCategory.allCases where category != .duplicates {
            report.groups[category]?.sort { $0.node.bytes > $1.node.bytes }
        }
        report.date = Date()
        return report
    }
}

package struct DeletionResult: Sendable {
    package var deleted = 0
    package var errors: [String] = []
}

package enum Deletion {
    /// Only candidates created during an inventory can reach this boundary.
    package static func erase(_ selection: [Candidate]) -> DeletionResult {
        perform(selection, running: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty })
    }

    static func perform(_ selection: [Candidate], running: (String) -> Bool) -> DeletionResult {
        var result = DeletionResult()
        var seen = Set<URL>()
        for item in selection where seen.insert(item.id).inserted {
            do {
                guard item.selectable else { throw FileTree.Changed() }
                if let original = item.duplicateOf {
                    guard let current = try FileTree.read(original.url), !current.directory,
                          current.stamp == original.stamp, current.bytes == original.bytes else { throw FileTree.Changed() }
                }
                if let owner = item.owner, running(owner) {
                    result.errors.append("\(item.node.name) — quittez d’abord l’application.")
                    continue
                }
                try FileTree.erase(item.node)
                result.deleted += 1
            } catch {
                result.errors.append("\(item.node.name) — \(error.localizedDescription)")
            }
        }
        return result
    }
}
