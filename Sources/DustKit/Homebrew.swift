import Foundation

package struct BrewPackage: Identifiable, Sendable {
    package enum Kind: String, Sendable, CaseIterable {
        case formula, cask
    }
    package let name, installed, available: String
    package let pinned: Bool
    package let kind: Kind
    package var id: String { kind.rawValue + ":" + name }
}

package enum BrewAction: Sendable {
    case check
    case update
    case upgrade([BrewPackage])
}

package struct BrewStatus: Sendable {
    package let packages: [BrewPackage]
    package let tool: URL
    package let date: Date
    package let message: String?
}

package enum Homebrew {
    private struct Outdated: Decodable {
        struct Item: Decodable {
            let name: String
            let installed_versions: [String]
            let current_version: String
            let pinned: Bool?
        }
        let formulae, casks: [Item]
    }

    enum Failure: LocalizedError {
        case absent, invalid, command(String, Int32), timeout
        var errorDescription: String? {
            switch self {
            case .absent: "Homebrew est introuvable dans /opt/homebrew ou /usr/local."
            case .invalid: "Réponse Homebrew inattendue ou sélection invalide. Relancez la recherche."
            case .command(let command, let code):
                "Échec de brew \(command) (code \(code)). Vérifiez le réseau, les permissions et les applications ouvertes. Certaines modifications ont pu être appliquées."
            case .timeout: "La recherche Homebrew a dépassé deux minutes."
            }
        }
    }

    private static func valid(_ name: String) -> Bool {
        let sections = name.split(separator: "/", omittingEmptySubsequences: false)
        return (sections.count == 1 || sections.count == 3) && sections.allSatisfy { section in
            guard let first = section.first, first.isLetter || first.isNumber else { return false }
            return section.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+@".contains($0)) }
        }
    }

    static func parse(_ data: Data) throws -> [BrewPackage] {
        guard let report = try? JSONDecoder().decode(Outdated.self, from: data) else { throw Failure.invalid }
        var result: [BrewPackage] = []
        var ids = Set<String>()
        for kind in BrewPackage.Kind.allCases {
            for item in (kind == .formula ? report.formulae : report.casks) {
                guard valid(item.name) else { throw Failure.invalid }
                let package = BrewPackage(name: item.name, installed: item.installed_versions.joined(separator: ", "),
                                          available: item.current_version, pinned: item.pinned ?? false, kind: kind)
                guard ids.insert(package.id).inserted else { throw Failure.invalid }
                result.append(package)
            }
        }
        return result
    }

    static func commands(_ action: BrewAction) throws -> [[String]] {
        switch action {
        case .check: return []
        case .update: return [["update"]]
        case .upgrade(let packages):
            guard !packages.isEmpty, packages.allSatisfy({ !$0.pinned && valid($0.name) }) else { throw Failure.invalid }
            return BrewPackage.Kind.allCases.compactMap { kind in
                let names = packages.filter { $0.kind == kind }.map(\.name)
                // A bare "upgrade" would upgrade everything, so never issue an empty command.
                return names.isEmpty ? nil : ["upgrade", "--" + kind.rawValue] + names
            }
        }
    }

    package static func run(_ action: BrewAction, expectedTool: URL?) throws -> BrewStatus {
        let locations = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        guard let path = locations.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw Failure.absent
        }
        let tool = URL(filePath: path)
        guard expectedTool == nil || expectedTool == tool else { throw Failure.invalid }
        let commands = try commands(action)
        for args in commands { _ = try execute(tool, args) }
        let packages: [BrewPackage]
        do {
            packages = try parse(execute(tool, ["outdated", "--json=v2"]))
        } catch {
            if !commands.isEmpty { throw Failure.command("outdated après mise à jour", 1) }
            throw error
        }
        let message: String?
        switch action {
        case .check: message = nil
        case .update: message = "Homebrew et ses catalogues ont été actualisés."
        case .upgrade(let requested):
            let remaining = Set(requested.map(\.id)).intersection(packages.map(\.id))
            message = remaining.isEmpty ? "Mise à jour terminée." : "\(remaining.count) paquet(s) restent à mettre à jour."
        }
        return BrewStatus(packages: packages, tool: tool, date: Date(), message: message)
    }

    private static func execute(_ tool: URL, _ args: [String]) throws -> Data {
        let process = Process()
        process.executableURL = tool
        process.arguments = args
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let checking = args.first == "outdated"
        let pipe = Pipe()
        process.standardOutput = checking ? pipe : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let bin = tool.deletingLastPathComponent().path
        var environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "TMPDIR"].contains($0.key) }
        environment["PATH"] = "\(bin):/usr/bin:/bin:/usr/sbin:/sbin"
        environment["LANG"] = "en_US.UTF-8"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        for key in ["NO_ANALYTICS", "NO_AUTO_UPDATE", "NO_INSTALL_CLEANUP", "NO_UPGRADE_QUIT_CASKS",
                    "NO_ASK", "NO_SUDO", "NO_COLOR"] {
            environment["HOMEBREW_" + key] = "1"
        }
        process.environment = environment
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        if checking { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120, execute: deadline) }
        defer { deadline.cancel() }
        let data = checking ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        if checking && process.terminationReason == .uncaughtSignal { throw Failure.timeout }
        guard process.terminationStatus == 0 else { throw Failure.command(args[0], process.terminationStatus) }
        return data
    }
}
