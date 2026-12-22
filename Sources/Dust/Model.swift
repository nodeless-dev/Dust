import SwiftUI
import DustKit

enum Page: String, CaseIterable, Identifiable {
    case analysis = "Analyse", performance = "Performances", storage = "Stockage", apps = "Désinstallation", brew = "Mises à jour"
    var id: Self { self }
}

struct Review: Identifiable {
    let id = UUID()
    let title: String
    let items: [Candidate]
    let hint: String
    var cleanup = false
}

struct Point: Identifiable {
    let id: Date
    let cpu, gpu, memory: Double?
}

@Observable final class Monitor {
    private let sampler = Sampler()
    var reading = Reading()
    var history: [Point] = []
    var revision = 0

    func run(detail: Bool, seconds: Int) async {
        var first = true
        while !Task.isCancelled {
            let item = await sampler.sample(detail: detail, refresh: first)
            guard !Task.isCancelled else { return }
            if item.date.timeIntervalSince(reading.date) > 32 { history.removeAll() }
            reading = item
            history.append(Point(id: item.date, cpu: item.cpu, gpu: item.gpu, memory: item.memory?.fraction))
            if history.count > 40 { history.removeFirst() }
            let delay = first && item.cpu == nil ? 1 : max(seconds, ProcessInfo.processInfo.isLowPowerModeEnabled ? 8 : 2)
            first = false
            try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(300))
        }
    }
}

@Observable final class AppModel {
    var page: Page = .analysis
    var report: Report?
    var cleanupSelection = Set<URL>()
    var analysisStage: CleanupCategory = .caches
    var inventory: Inventory?
    var appSelection = Set<URL>()
    var appSearch = ""
    var folderStack: [URL] = []
    var listing: Listing?
    var job: Page?
    var review: Review?
    var deleting = false
    var notice: String?
    var brewStatus: BrewStatus?
    var brewSelection = Set<String>()
    var brewProgress = ""
    var monitor = Monitor()
    var visible = true
    @ObservationIgnored private var scanID = UUID()
    @ObservationIgnored private var worker: Task<Void, Never>?

    func refresh() {
        guard job == nil, !deleting, review == nil else { return }
        monitor.revision += 1
        switch page {
        case .analysis: scan()
        case .performance: break
        case .storage:
            if folderStack.isEmpty { chooseFolder() }
            else { explore(folderStack) }
        case .apps: loadApps()
        case .brew: brew(.check)
        }
    }

    func brew(_ action: BrewAction) {
        guard job == nil, !deleting, review == nil else { return }
        let tool = brewStatus?.tool
        brewProgress = switch action {
        case .check: "Recherche des mises à jour…"
        case .update: "Actualisation de Homebrew…"
        case .upgrade: "Mise à jour des paquets…"
        }
        job = .brew
        worker = Task(priority: .utility) {
            defer { job = nil; worker = nil }
            switch action {
            case .check: break
            case .upgrade, .update:
                report = nil
                cleanupSelection.removeAll()
                inventory = nil
                listing = nil
                folderStack = []
                appSelection.removeAll()
            }
            do {
                brewStatus = try await Self.background { try Homebrew.run(action, expectedTool: tool) }
            } catch {
                brewStatus = nil
                notice = error.localizedDescription
            }
            brewSelection.removeAll()
        }
    }

    func cancel() { worker?.cancel() }

    private func start<T: Sendable>(_ owner: Page, work: @escaping @Sendable () throws -> T,
                                    finish: @escaping (T) -> Void) {
        guard job == nil, !deleting else { return }
        job = owner
        worker = Task(priority: .utility) {
            defer { job = nil; worker = nil }
            do {
                let value = try await Self.background(work)
                try Task.checkCancellation()
                finish(value)
            } catch is CancellationError { }
            catch { notice = "Analyse impossible.\n\(error.localizedDescription)" }
        }
    }

    @concurrent nonisolated static func background<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
        try work()
    }

    func scan() {
        guard job == nil, !deleting, review == nil else { return }
        let id = UUID()
        scanID = id
        analysisStage = .caches
        let cleaner: Cleaner
        #if DEBUG
        if let fixture = ProcessInfo.processInfo.environment["DUST_FIXTURE"], fixture.hasPrefix("/private/tmp/DustCheck.") {
            cleaner = Cleaner(home: URL(filePath: fixture))
        } else { cleaner = Cleaner() }
        #else
        cleaner = Cleaner()
        #endif
        start(.analysis) { [self] in
            try cleaner.scan(progress: { category in
                Task { @MainActor [weak self] in
                    guard let self, self.scanID == id, self.job == .analysis else { return }
                    self.analysisStage = category
                }
            })
        } finish: { result in
            self.report = result
            self.cleanupSelection = result.defaultSelection
        }
    }

    func loadApps() {
        start(.apps) { try Cleaner().applications() } finish: {
            self.inventory = $0
            self.appSelection.removeAll()
        }
    }

    func chooseFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.prompt = "Analyser"
        picker.message = "Choisissez le dossier à cartographier."
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { response in
            if response == .OK, let url = picker.url { self.explore([url]) }
        }
    }

    func explore(_ path: [URL]) {
        guard let folder = path.last else { return }
        start(.storage) { try FileTree.list(folder) } finish: {
            self.listing = $0
            self.folderStack = path
        }
    }

    func examine(_ category: CleanupCategory) {
        guard let report else { return }
        let items = report.groups[category] ?? []
        let hint = switch category {
        case .remains: "L’app associée n’a pas été identifiée. Vérifiez chaque cache."
        case .tools: "Ces caches peuvent nécessiter de nouveaux téléchargements ou une recompilation."
        case .downloads: "Fichiers des téléchargements. Vérifiez les documents que vous souhaitez conserver."
        case .installers: "Images disque et installateurs détectés dans vos fichiers."
        case .large: "Fichiers d’au moins 500 Mo. Vérifiez leur contenu avant de les supprimer."
        case .old: "Fichiers d’au moins 10 Mo modifiés il y a plus de 90 jours."
        case .duplicates: "Copies identiques d’au moins 1 Mo. Un exemplaire est protégé pour chaque groupe."
        case .backups: "Sauvegardes iOS et archives Xcode. Conservez les sauvegardes nécessaires."
        case .trash: "Seuls les éléments cochés seront effacés de la Corbeille."
        case .logs: "Journaux et rapports de diagnostic de plus de sept jours."
        default: "Cochez les éléments à supprimer. Fermez d’abord les apps concernées."
        }
        review = Review(title: category.rawValue, items: items, hint: hint, cleanup: true)
    }

    func examineApps(reset: Bool) {
        var seen = Set<URL>()
        let items = (inventory?.apps ?? []).filter { appSelection.contains($0.id) }
            .flatMap { (reset ? [] : [$0.bundle]) + $0.files }.filter { seen.insert($0.id).inserted }
        review = Review(title: reset ? "Réinitialiser les applications" : "Désinstaller des applications",
                        items: items, hint: reset ? "Seuls les caches, préférences et états cochés seront supprimés."
                        : "Cochez l’app à désinstaller et les données à supprimer. Les éléments verrouillés sont protégés.")
    }

    func erase(_ items: [Candidate]) {
        guard review != nil else { return }
        performErase(items)
    }

    func eraseCleanupSelection(_ items: [Candidate]) {
        guard let report, review == nil else { return }
        let current = Set(report.items.filter { $0.selectable && cleanupSelection.contains($0.id) }.map(\.id))
        guard current == Set(items.map(\.id)) else { return }
        performErase(items)
    }

    private func performErase(_ items: [Candidate]) {
        guard !deleting, !items.isEmpty, job == nil else { return }
        deleting = true
        Task {
            let result = await Self.background { Deletion.erase(items) }
            deleting = false
            review = nil
            inventory = nil
            report = nil
            cleanupSelection.removeAll()
            listing = nil
            folderStack = []
            appSelection.removeAll()
            monitor.revision += 1
            let count = result.deleted
            let summary = count == 1 ? "1 élément supprimé." : "\(count) éléments supprimés."
            notice = ([summary] + result.errors.prefix(5) + (result.errors.count > 5 ? ["\(result.errors.count) échecs au total."] : [])).joined(separator: "\n")
            if page == .apps { loadApps() }
        }
    }
}
