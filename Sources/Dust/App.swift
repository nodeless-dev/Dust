import SwiftUI
import DustKit

@main
struct DustApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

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
            CommandGroup(replacing: .newItem) {
                Button("Actualiser") { model.refresh() }.keyboardShortcut("r")
            }
            CommandGroup(after: .toolbar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { if model.review == nil { model.page = page } }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
        Settings { Preferences().tint(.jade) }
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
    @AppStorage("interval") private var interval = 3

    private var monitoring: Bool {
        model.visible && model.review == nil && (model.page == .analysis || model.page == .performance)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let job = model.job {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(progress(job)).foregroundStyle(.secondary)
                    Spacer()
                    if job != .brew { Button("Annuler") { model.cancel() }.controlSize(.small) }
                }.padding(.horizontal, 24).padding(.vertical, 8)
            }
            Group {
                switch model.page {
                case .analysis: AnalysisView()
                case .performance: PerformanceView()
                case .apps: ApplicationsView()
                case .storage: StorageView()
                case .brew: BrewView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.canvas)
        .interactiveDismissDisabled(model.deleting || model.job == .brew)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 4) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                    Text("Dust").font(.system(size: 19, weight: .bold, design: .rounded))
                }
            }.sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .principal) {
                Picker("Vue", selection: $model.page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.refresh() } label: { Label("Actualiser", systemImage: "arrow.clockwise") }
                    .help("Actualiser (⌘R)").disabled(model.job != nil)
                SettingsLink { Label("Réglages", systemImage: "gearshape") }.help("Réglages (⌘,)")
            }
        }
        .sheet(item: $model.review) { review in ReviewView(review: review).environment(model) }
        .alert("Dust", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .task(id: "\(monitoring)-\(model.page)-\(interval)-\(model.monitor.revision)") {
            if monitoring { await model.monitor.run(detail: model.page == .performance, seconds: interval) }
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
        case .analysis: "Analyse des fichiers…"
        case .storage: "Calcul de la taille des dossiers…"
        case .brew: model.brewProgress
        case .apps: "Inventaire des applications…"
        default: "Actualisation…"
        }
    }
}

struct Preferences: View {
    @AppStorage("interval") private var interval = 3
    @AppStorage("downloads") private var downloads = false
    @AppStorage("trash") private var trash = false

    var body: some View {
        Form {
            Section("Analyse") {
                Toggle("Inclure les téléchargements", isOn: $downloads)
                Toggle("Inclure la Corbeille", isOn: $trash)
                Text("Ces choix s’appliquent à la prochaine analyse. macOS peut demander une autorisation d’accès.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Suivi du Mac") {
                Picker("Actualiser les mesures", selection: $interval) {
                    ForEach([2, 3, 5, 10], id: \.self) { Text("Toutes les \($0) secondes").tag($0) }
                }
                Text("Les relevés s’arrêtent quand la fenêtre est masquée. En mode économie d’énergie, Dust espace les mesures.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).frame(width: 448).fitsContent().noInitialFocus()
    }
}
