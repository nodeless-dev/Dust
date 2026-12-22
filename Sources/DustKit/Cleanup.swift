import AppKit
import Foundation

package enum CleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case caches = "Caches d’applications"
    case remains = "Résidus possibles"
    case tools = "Caches de développement"
    case logs = "Journaux et rapports"
    case downloads = "Téléchargements"
    case trash = "Corbeille"
    package var id: Self { self }
}

package struct Candidate: Identifiable, Sendable {
    package let node: FileNode
    package var id: URL { node.url }
    package let label: String
    package var owner: String?
    package var protected = false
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

    mutating func add(_ candidate: Candidate, to category: CleanupCategory) {
        if candidate.node.bytes > 0 { groups[category, default: []].append(candidate) }
    }
}

package struct Cleaner: Sendable {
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

    package func scan(downloads: Bool, trash: Bool, now: Date = Date(),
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

        progress(.caches)
        let tools = ["Homebrew", "pip", "org.swift.swiftpm", "CocoaPods", "Yarn", "go-build", "com.apple.dt.Xcode"]
        let caches = try list("Library/Caches") { name, folder, _, _ in
            folder && (tools.contains(name) || (Self.validID(name) && !Self.excluded(name)))
        }
        for node in caches {
            try Task.checkCancellation()
            if tools.contains(node.name) {
                let owner = node.name == "com.apple.dt.Xcode" ? node.name : nil
                report.add(Candidate(node: node, label: "Cache de développement", owner: owner), to: .tools)
            } else {
                let known = installed(node.name)
                let group: CleanupCategory = known || node.name.split(separator: ".").count < 3 ? .caches : .remains
                let label = group == .remains ? "Cache sans app identifiée" : "Cache d’application"
                report.add(Candidate(node: node, label: label, owner: node.name), to: group)
            }
        }

        progress(.tools)
        for (path, label) in [(".npm/_cacache", "npm"), (".cargo/registry/cache", "Cargo")] {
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

        progress(.logs)
        for path in ["Library/Logs", "Library/Logs/DiagnosticReports"] {
            for node in try list(path, { name, dir, _, date in
                !dir && !name.hasPrefix(".") && now.timeIntervalSince(date) >= 7 * 86400 &&
                ["log", "ips", "crash", "hang", "spin"].contains((name as NSString).pathExtension.lowercased())
            }) {
                report.add(Candidate(node: node, label: "Rapport de plus de 7 jours"), to: .logs)
            }
        }
        if downloads {
            progress(.downloads)
            let monthAgo = now.addingTimeInterval(-30 * 86400)
            for node in try list("Downloads", { name, dir, size, date in
                !dir && !name.hasPrefix(".") && (date <= monthAgo || size >= 500_000_000) &&
                !["partial", "crdownload", "download", "part"].contains((name as NSString).pathExtension.lowercased())
            }) {
                let installer = ["dmg", "pkg", "xip"].contains(node.url.pathExtension.lowercased())
                report.add(Candidate(node: node, label: installer ? "Installateur" :
                    (node.modified <= monthAgo ? "Plus de 30 jours" : "Fichier volumineux")), to: .downloads)
            }
        }
        if trash {
            progress(.trash)
            for node in try list(".Trash", { name, _, _, _ in name != ".DS_Store" }) {
                report.add(Candidate(node: node, label: "Dans la Corbeille"), to: .trash)
            }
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
