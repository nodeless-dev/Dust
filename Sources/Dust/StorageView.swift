import SwiftUI
import DustKit

struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: URL?
    private let colors: [Color] = [.jade, .lake, .amber, .sea, .teal, .blue, .orange, .mint]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Heading(title: "Stockage", subtitle: model.folderStack.last?.path ?? "Explorez l’espace occupé par vos dossiers.")
                Spacer()
                if let listing = model.listing {
                    PartialWarning(count: listing.missed)
                    Button("Choisir un dossier…") { model.chooseFolder() }.disabled(model.job != nil)
                }
            }.gridProbe("titre du disque", area: "disque")
            if let listing = model.listing {
                HStack(spacing: 12) {
                    Button { model.explore(Array(model.folderStack.dropLast())) } label: {
                        Label("Retour", systemImage: "chevron.left")
                    }.disabled(model.folderStack.count < 2 || model.job != nil)
                    Text(model.folderStack.last?.lastPathComponent ?? "").font(.headline).lineLimit(1)
                    Spacer()
                    Text("\(listing.nodes.count) éléments · \(Format.size(listing.bytes))").foregroundStyle(.secondary)
                }.gridProbe("navigation", area: "disque")
                if listing.nodes.isEmpty {
                    ContentUnavailableView("Dossier vide", systemImage: "folder")
                } else {
                    HStack(spacing: 20) {
                        let top = Array(listing.nodes.prefix(12).filter { $0.bytes > 0 })
                        if let largest = top.first {
                            let other = listing.bytes - top.reduce(0) { $0 + $1.bytes }
                            Treemap(weights: top.map { Double($0.bytes) } + (other > 0 ? [Double(other)] : [])) {
                                ForEach(top.indices, id: \.self) { i in
                                    let node = top[i]
                                    Button { navigate(node) } label: {
                                        block(node.name, size: node.bytes, color: colors[i % colors.count], selected: hovered == node.id)
                                    }.buttonStyle(DustRowButtonStyle())
                                        .help("\(node.name) · \(Format.size(node.bytes))")
                                        .onHover { hovered = $0 ? node.id : nil }
                                        .accessibilityLabel(node.name + ", " + Format.size(node.bytes))
                                }
                                if other > 0 {
                                    block("Autres", size: other, color: .secondary, selected: false)
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                                .accessibilityLabel("Carte des tailles, premier élément \(largest.name)")
                        }
                        List(Array(listing.nodes.enumerated()), id: \.element.id) { index, node in
                            Button { navigate(node) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: node.directory ? "folder.fill" : "doc.fill")
                                        .foregroundStyle(index < 12 ? colors[index % colors.count] : .secondary)
                                    Text(node.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if node.incomplete { Image(systemName: "exclamationmark.triangle").help("Taille partielle") }
                                    Text(Format.size(node.bytes)).foregroundStyle(.secondary).monospacedDigit()
                                    Image(systemName: node.directory ? "chevron.right" : "magnifyingglass").font(.caption)
                                }.padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(DustRowButtonStyle()).help(node.url.path)
                                .listRowBackground(hovered == node.id ? Color.sea.opacity(0.13) : Color.clear)
                                .onHover { hovered = $0 ? node.id : nil }
                                .contextMenu { Button("Afficher dans le Finder") { reveal(node.id) } }
                        }.listStyle(.inset).scrollContentBackground(.hidden).surface().frame(minWidth: 288, maxWidth: 344)
                    }.disabled(model.job != nil).gridProbe("carte", area: "disque")
                        .id(model.folderStack.last)
                        .transition(.opacity)
                }
            } else {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "internaldrive").font(.system(size: 48, weight: .light)).foregroundStyle(Color.jade)
                    if let disk = model.monitor.reading.volume {
                        Text("\(Format.size(disk.available)) disponibles").font(.title.bold())
                        Meter(value: Double(disk.used) / Double(disk.total))
                        Text("\(Format.size(disk.used)) utilisés sur \(Format.size(disk.total))").foregroundStyle(.secondary)
                    }
                    Button("Choisir un dossier…") { model.chooseFolder() }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.job != nil)
                }.frame(width: 384).frame(maxWidth: .infinity)
                Spacer()
            }
        }.pagePadding().gridArea("disque")
            .dustAnimation(model.folderStack)
            .dustAnimation(hovered, duration: 0.18)
    }

    private func block(_ title: String, size: Int64, color: Color, selected: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(color.opacity(selected ? 0.42 : 0.21))
                if proxy.size.width > 64 && proxy.size.height > 32 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                        if proxy.size.height >= 64 { Text(Format.size(size)).font(.callout).lineLimit(1) }
                    }.padding(12)
                }
            }.clipped()
        }.padding(2)
    }

    private func navigate(_ node: FileNode) {
        hovered = nil
        if node.directory { model.explore(model.folderStack + [node.url]) }
        else { reveal(node.url) }
    }
}

/// Bisect along the longest side, balancing allocated bytes, not the number of items.
private struct Treemap: Layout {
    let weights: [Double]
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func place(_ range: Range<Int>, in rect: CGRect) {
            guard range.count > 1 else {
                subviews[range.lowerBound].place(at: rect.origin, proposal: ProposedViewSize(rect.size))
                return
            }
            let sum = weights[range].reduce(0, +)
            var part = weights[range.lowerBound]
            var split = range.lowerBound + 1
            while split < range.upperBound - 1 && abs(sum / 2 - part - weights[split]) < abs(sum / 2 - part) {
                part += weights[split]
                split += 1
            }
            let horizontal = rect.width >= rect.height
            let length = (horizontal ? rect.width : rect.height) * part / sum
            let (left, right) = rect.divided(atDistance: length, from: horizontal ? .minXEdge : .minYEdge)
            place(range.lowerBound..<split, in: left)
            place(split..<range.upperBound, in: right)
        }
        if !weights.isEmpty && subviews.count == weights.count { place(weights.indices, in: bounds) }
    }
}
