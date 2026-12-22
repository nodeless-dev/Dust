import SwiftUI
import DustKit

struct BrewView: View {
    @Environment(AppModel.self) private var model
    @State private var update = false
    @State private var upgrade = false
    @State private var query = ""

    var body: some View {
        let status = model.brewStatus
        let packages = status?.packages ?? []
        let selection = packages.filter { model.brewSelection.contains($0.id) && !$0.pinned }
        let visible = query.isEmpty ? packages : packages.filter { $0.name.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Heading(title: "Mises à jour", subtitle: status.map {
                    $0.message ?? "Dernière recherche à " + $0.date.formatted(date: .omitted, time: .shortened) + " · " + $0.tool.path
                } ?? "Formules et applications installées avec Homebrew")
                Spacer()
                Button("Actualiser Homebrew…") { update = true }
                if status != nil { Button("Rechercher") { model.brew(.check) } }
            }.gridProbe("entête brew", area: "brew")
            if packages.isEmpty {
                ContentUnavailableView {
                    Label(status == nil ? "Mises à jour" : "Aucune mise à jour disponible", systemImage: "shippingbox")
                } description: {
                    Text("La recherche utilise le catalogue local. Actualisez Homebrew pour obtenir les dernières versions.")
                        .frame(maxWidth: 384)
                } actions: {
                    if status == nil {
                        Button("Rechercher les mises à jour") { model.brew(.check) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(packages.count) mises à jour disponibles").font(.headline)
                    Spacer()
                    TextField("Rechercher un paquet", text: $query).textFieldStyle(.roundedBorder).frame(width: 212)
                }.gridProbe("filtre brew", area: "brew")
                List(visible) { package in
                    HStack(spacing: 12) {
                        Toggle(package.name, isOn: Binding(get: { model.brewSelection.contains(package.id) }, set: {
                            if $0 { model.brewSelection.insert(package.id) } else { model.brewSelection.remove(package.id) }
                        })).labelsHidden().toggleStyle(.checkbox).disabled(package.pinned)
                        Image(systemName: package.kind == .cask ? "macwindow" : "shippingbox")
                            .foregroundStyle(package.kind == .cask ? Color.lake : Color.jade).frame(width: 20)
                        Text(package.name).fontWeight(.medium).lineLimit(1).help(package.name)
                        Text(package.pinned ? "Épinglé" : (package.kind == .cask ? "Application" : "Formule"))
                            .foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        Text(package.installed).foregroundStyle(.secondary).help(package.installed)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                        Text(package.available).fontWeight(.medium).help(package.available)
                            .frame(width: 156, alignment: .leading)
                    }.padding(.vertical, 8).monospacedDigit().lineLimit(1)
                }.listStyle(.inset).scrollContentBackground(.hidden).surface().gridProbe("paquets", area: "brew")
                HStack {
                    Button("Tout sélectionner") { model.brewSelection.formUnion(visible.filter { !$0.pinned }.map(\.id)) }
                    if !selection.isEmpty { Button("Désélectionner") { model.brewSelection.removeAll() } }
                    Spacer()
                    Button("Mettre à jour la sélection (\(selection.count))…") { upgrade = true }
                        .buttonStyle(.borderedProminent).disabled(selection.isEmpty)
                }.gridProbe("installer", area: "brew")
            }
        }
        .pagePadding().gridArea("brew").disabled(model.job != nil)
        .dustAnimation(model.brewStatus?.date)
        .dustAnimation(model.brewSelection)
        .dustAnimation(query)
        .alert("Actualiser Homebrew ?", isPresented: $update) {
            Button("Annuler", role: .cancel) {}
            Button("Actualiser") { model.brew(.update) }
        } message: {
            Text("La commande brew update actualise Homebrew et ses catalogues via Internet. Les paquets seront ensuite vérifiés.")
        }
        .alert("Mettre à jour la sélection ?", isPresented: $upgrade) {
            Button("Annuler", role: .cancel) {}
            Button("Mettre à jour") { model.brew(.upgrade(selection)) }
        } message: {
            Text(selection.map(\.name).joined(separator: ", ") + "\n\nHomebrew peut également installer ou actualiser des dépendances et des paquets liés. Fermez les applications concernées.")
        }
    }
}
