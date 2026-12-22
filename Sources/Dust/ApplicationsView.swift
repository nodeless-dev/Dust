import SwiftUI
import DustKit

struct ApplicationsView: View {
    @Environment(AppModel.self) private var model
    @State private var byName = false

    private var filtered: [InstalledApp] {
        let apps = model.inventory?.apps ?? []
        let matches = model.appSearch.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(model.appSearch) }
        return byName ? matches.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : matches
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Heading(title: "Désinstallation", subtitle: "Applications tierces dans les dossiers Applications")
                Spacer()
                PartialWarning(count: model.inventory?.missed ?? 0)
                TextField("Rechercher une app", text: $model.appSearch).textFieldStyle(.roundedBorder)
                    .frame(width: 176)
                Picker("Tri", selection: $byName) {
                    Text("Taille totale").tag(false)
                    Text("Nom").tag(true)
                }.frame(width: 112).labelsHidden()
            }.gridProbe("entête des apps", area: "apps")
            if model.inventory != nil {
                let matches = filtered
                List(matches) { app in
                    HStack(spacing: 12) {
                        Toggle(app.name, isOn: Binding(get: { model.appSelection.contains(app.id) }, set: {
                            if $0 { model.appSelection.insert(app.id) } else { model.appSelection.remove(app.id) }
                        })).labelsHidden().toggleStyle(.checkbox)
                        AppIcon(path: app.id.path)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.headline)
                            Text(app.id.path).font(.callout).foregroundStyle(.secondary)
                        }.lineLimit(1).truncationMode(.middle).help(app.id.path)
                        Spacer()
                        Text(Format.size(app.associated) + " associés").foregroundStyle(.secondary)
                        Text(Format.size(app.total)).fontWeight(.medium).frame(width: 100, alignment: .trailing)
                        Button { reveal(app.id) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).help("Afficher dans le Finder")
                    }.monospacedDigit().padding(.vertical, 8)
                        .contextMenu { Button("Afficher dans le Finder") { reveal(app.id) } }
                }.listStyle(.inset).scrollContentBackground(.hidden).surface()
                    .overlay { if matches.isEmpty { ContentUnavailableView("Aucune application trouvée", systemImage: "square.grid.2x2") } }
                    .gridProbe("liste des apps", area: "apps")
                HStack {
                    let count = model.appSelection.count
                    Text(count == 0 ? "\(matches.count) applications" : "\(count) sélectionnée\(count > 1 ? "s" : "")")
                        .foregroundStyle(.secondary)
                    if count > 0 { Button("Désélectionner") { model.appSelection.removeAll() }.buttonStyle(.link) }
                    Spacer()
                    Button("Réinitialiser…") { model.examineApps(reset: true) }
                    Button("Examiner pour désinstaller…") { model.examineApps(reset: false) }
                        .buttonStyle(.borderedProminent)
                }.disabled(model.appSelection.isEmpty || model.job != nil).gridProbe("actions", area: "apps")
            } else {
                ContentUnavailableView {
                    Label("Inventaire des applications", systemImage: "square.grid.2x2")
                } description: {
                    Text("Dust mesure les apps et recherche les fichiers associés à leur identifiant.")
                } actions: {
                    if model.job == nil { Button("Rechercher les applications") { model.loadApps() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.pagePadding().gridArea("apps")
        .dustAnimation(model.inventory != nil)
        .dustAnimation(model.appSelection)
        .dustAnimation(model.appSearch)
        .dustAnimation(byName)
        .onAppear { if model.inventory == nil { model.loadApps() } }
    }
}
