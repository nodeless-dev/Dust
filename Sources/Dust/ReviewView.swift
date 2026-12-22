import SwiftUI
import DustKit

struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let review: Review
    @State private var marked = Set<URL>()
    @State private var query = ""
    @State private var confirmation = false

    private var selection: Set<URL> { review.cleanup ? model.cleanupSelection : marked }
    private var selected: [Candidate] { review.items.filter { selection.contains($0.id) && $0.selectable } }
    private var filtered: [Candidate] {
        query.isEmpty ? review.items : review.items.filter {
            $0.id.path.localizedCaseInsensitiveContains(query) || $0.label.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading(title: review.title, subtitle: review.hint)
            TextField("Rechercher un fichier", text: $query).textFieldStyle(.roundedBorder)
            List(filtered) { item in
                HStack(spacing: 12) {
                    if item.selectable {
                        Toggle(item.node.name, isOn: Binding(get: { selection.contains(item.id) }, set: {
                            if review.cleanup {
                                if $0 { model.cleanupSelection.insert(item.id) } else { model.cleanupSelection.remove(item.id) }
                            } else {
                                if $0 { marked.insert(item.id) } else { marked.remove(item.id) }
                            }
                        })).labelsHidden().toggleStyle(.checkbox)
                    } else {
                        Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            .help("Élément protégé, partagé ou incomplet")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.node.name).fontWeight(.medium)
                        Text(item.label + " · " + (item.id.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                            .font(.callout).foregroundStyle(.secondary)
                    }.lineLimit(1).truncationMode(.middle).help(item.id.path)
                    Spacer()
                    Text(Format.size(item.node.bytes)).monospacedDigit()
                    Button { reveal(item.id) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless).help("Afficher dans le Finder")
                }
                .padding(.vertical, 4)
                .contextMenu { Button("Afficher dans le Finder") { reveal(item.id) } }
            }
            .listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                if filtered.isEmpty { ContentUnavailableView("Aucun élément", systemImage: "doc") }
            }
            HStack {
                if model.deleting {
                    ProgressView().controlSize(.small)
                    Text("Suppression en cours…")
                } else {
                    Text("\(selected.count) sélectionné\(selected.count > 1 ? "s" : "") · \(Format.size(selected.reduce(0) { $0 + $1.node.bytes }))")
                        .foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                }
                Spacer()
                Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Supprimer…", role: .destructive) { confirmation = true }
                    .disabled(selected.isEmpty)
            }
        }.padding(24).frame(width: 720, height: 508).noInitialFocus()
        .disabled(model.deleting).interactiveDismissDisabled(model.deleting)
        .dustAnimation(selected.count)
        .dustAnimation(query)
        .dustAnimation(model.deleting)
        .sheet(isPresented: $confirmation) {
            Confirmation(items: selected) { items in
                confirmation = false
                model.erase(items)
            }
        }
    }
}

func reveal(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}

struct Confirmation: View {
    @Environment(\.dismiss) private var dismiss
    let items: [Candidate]
    let confirm: ([Candidate]) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Supprimer définitivement ?", systemImage: "exclamationmark.triangle.fill")
                .font(.title2.bold()).symbolRenderingMode(.multicolor)
            let count = items.count
            let size = Format.size(items.reduce(0) { $0 + $1.node.bytes })
            Text("\(count) élément\(count > 1 ? "s" : "") · \(size)").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        Text(item.id.path).font(.system(.callout, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.fitsContent(max: 160)
            Text("Les fichiers et le contenu des dossiers seront effacés sans passer par la Corbeille. Cette action est irréversible.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Supprimer définitivement", role: .destructive) { confirm(items) }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
        }.padding(24).frame(width: 480).noInitialFocus()
    }
}
