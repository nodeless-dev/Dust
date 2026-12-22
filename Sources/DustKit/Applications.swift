import Foundation

package struct InstalledApp: Identifiable, Sendable {
    package let bundle: Candidate
    package let files: [Candidate]
    package var id: URL { bundle.id }
    package var name: String { id.deletingPathExtension().lastPathComponent }
    package var associated: Int64 { files.reduce(0) { $0 + $1.node.bytes } }
    package var total: Int64 { bundle.node.bytes + associated }
}

package struct Inventory: Sendable {
    package var apps: [InstalledApp] = []
    package var missed = 0
}

extension Cleaner {
    package func applications() throws -> Inventory {
        var result = Inventory()
        for folder in appFolders {
            let listing: Listing
            var identifiers: [String: String] = [:]
            do {
                listing = try FileTree.list(folder, optional: true) { name, isDir, _, _ in
                    guard isDir, name.hasSuffix(".app"), !name.hasPrefix("."),
                          let id = Bundle(url: folder.appending(path: name, directoryHint: .isDirectory))?.bundleIdentifier,
                          Self.validID(id), !Self.excluded(id) else { return false }
                    identifiers[name] = id
                    return true
                }
            } catch is CancellationError { throw CancellationError() }
            catch { result.missed += 1; continue }
            result.missed += listing.missed
            for node in listing.nodes {
                try Task.checkCancellation()
                guard let id = identifiers[node.name] else { continue }
                let bundle = Candidate(node: node, label: "Application", owner: id)
                var files: [Candidate] = []
                // Match only the exact identifier. Personal data and services are inspection-only.
                for (relative, title, locked) in [
                    ("Caches/\(id)", "Cache", false),
                    ("Preferences/\(id).plist", "Préférences", false),
                    ("Saved Application State/\(id).savedState", "État enregistré", false),
                    ("Application Support/\(id)", "Données de l’app", true),
                    ("LaunchAgents/\(id).plist", "Agent de lancement", true),
                    ("Containers/\(id)", "Conteneur", true)
                ] {
                    do {
                        if let file = try FileTree.read(home.appending(path: "Library/" + relative)) {
                            if file.incomplete { result.missed += 1 }
                            files.append(Candidate(node: file, label: title, owner: id, protected: locked))
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch { result.missed += 1 }
                }
                result.apps.append(InstalledApp(bundle: bundle, files: files))
            }
        }
        result.apps.sort { $0.total > $1.total }
        return result
    }
}
