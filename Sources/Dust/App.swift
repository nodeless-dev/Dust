import SwiftUI
import DustKit
import Sparkle

@main
struct DustApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    private let updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        Window("Dust", id: "main") {
            ContentView(model: model)
                .environment(model)
                .onAppear { delegate.model = model }
                .tint(.jade)
                .frame(minWidth: 864, minHeight: 564)
                .noInitialFocus()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
        }
        .defaultSize(width: 940, height: 664)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton(updater: updaterController.updater)
                    .disabled(model.deleting || model.job != nil || model.review != nil)
            }
            CommandGroup(replacing: .newItem) {
                Button("Actualiser") { model.refresh() }.keyboardShortcut("r")
            }
            CommandGroup(after: .toolbar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { if model.review == nil && !model.deleting { model.page = page } }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
        Settings { Preferences(updater: updaterController.updater, model: model).tint(.jade) }
            .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.deleting || model.job == .brew else { return .terminateNow }
        return .terminateCancel
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

    private var monitoring: Bool {
        model.visible && model.review == nil && (model.page == .analysis || model.page == .performance)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let job = model.job, job != .analysis || model.page != .analysis {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(progress(job)).foregroundStyle(.secondary)
                    Spacer()
                    if job != .brew { Button("Annuler") { model.cancel() }.controlSize(.small) }
                }.padding(.horizontal, 24).padding(.vertical, 8).transition(.opacity)
            }
            ZStack {
                switch model.page {
                case .analysis: AnalysisView().transition(.opacity)
                case .performance: PerformanceView().transition(.opacity)
                case .apps: ApplicationsView().transition(.opacity)
                case .storage: StorageView().transition(.opacity)
                case .brew: BrewView().transition(.opacity)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dustAnimation(model.job)
        .dustAnimation(model.page)
        .background(Color.canvas)
        .interactiveDismissDisabled(model.deleting || model.job == .brew)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Vue", selection: $model.page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(model.deleting)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                SettingsLink { Label("Réglages", systemImage: "gearshape") }.help("Réglages (⌘,)")
            }
        }
        .sheet(item: $model.review) { review in ReviewView(review: review).environment(model) }
        .alert("Dust", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .task(id: "\(monitoring)-\(model.page)-\(model.monitor.revision)") {
            if monitoring { await model.monitor.run(detail: model.page == .performance, seconds: 3) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { event in
            if let window = event.object as? NSWindow, window.identifier?.rawValue == "main" {
                model.visible = window.occlusionState.contains(.visible)
            }
        }
        .onAppear {
            #if DEBUG
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
            #endif
        }
    }

    private func progress(_ page: Page) -> String {
        switch page {
        case .analysis: model.analysisStage.scanningLabel
        case .storage: "Calcul de la taille des dossiers…"
        case .brew: model.brewProgress
        case .apps: "Inventaire des applications…"
        default: "Actualisation…"
        }
    }
}

struct Preferences: View {
    let updater: SPUUpdater
    let model: AppModel
    var body: some View {
        Form {
            Section("Mises à jour") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                Toggle("Rechercher automatiquement", isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.automaticallyChecksForUpdates = $0 }
                ))
                CheckForUpdatesButton(updater: updater)
                    .disabled(model.deleting || model.job != nil || model.review != nil)
            }
        }.formStyle(.grouped).frame(width: 448).fitsContent().noInitialFocus()
    }
}

private final class UpdateAvailability: ObservableObject {
    @Published var canCheck = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }
}

private struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @StateObject private var availability: UpdateAvailability

    init(updater: SPUUpdater) {
        self.updater = updater
        _availability = StateObject(wrappedValue: UpdateAvailability(updater: updater))
    }

    var body: some View {
        Button("Rechercher les mises à jour…", action: updater.checkForUpdates)
            .disabled(!availability.canCheck)
    }
}
