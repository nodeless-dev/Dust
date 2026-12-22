import SwiftUI
import DustKit

extension CleanupCategory {
    var symbol: String {
        switch self {
        case .caches: "square.3.layers.3d"
        case .remains: "doc.badge.ellipsis"
        case .tools: "chevron.left.forwardslash.chevron.right"
        case .logs: "doc.text"
        case .downloads: "arrow.down.circle"
        case .installers: "shippingbox"
        case .large: "externaldrive"
        case .old: "clock"
        case .duplicates: "doc.on.doc"
        case .backups: "archivebox"
        case .trash: "trash"
        }
    }

    var tint: Color {
        switch self {
        case .caches, .duplicates: .jade
        case .tools, .large: .lake
        case .remains, .old, .backups: .amber
        case .downloads, .installers: .cyan
        case .logs, .trash: .secondary
        }
    }

    var scanningLabel: String {
        switch self {
        case .caches: "Analyse des caches…"
        case .tools: "Analyse des fichiers de développement…"
        case .logs: "Analyse des journaux…"
        case .backups: "Recherche des sauvegardes et archives…"
        case .large: "Exploration des fichiers personnels…"
        case .duplicates: "Vérification des doublons…"
        case .downloads: "Classement des fichiers…"
        case .trash: "Analyse de la Corbeille…"
        default: "Analyse en cours…"
        }
    }
}

struct AnalysisView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var confirmation = false

    private var scanning: Bool { model.job == .analysis }
    private var showingResults: Bool { model.report != nil && !scanning }
    private var selection: [Candidate] {
        (model.report?.items ?? []).filter { model.cleanupSelection.contains($0.id) && $0.selectable }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                ZStack {
                    if showingResults, let report = model.report {
                        results(report)
                            .transition(.opacity.combined(with: .scale(scale: reduced ? 1 : 0.98)))
                    } else {
                        landing
                            .transition(.opacity.combined(with: .scale(scale: reduced ? 1 : 0.98)))
                    }
                }
                .frame(maxWidth: 1120)
                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 40))
                .padding(.horizontal, 40).padding(.vertical, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .dustAnimation(showingResults)
        .dustAnimation(scanning)
        .sheet(isPresented: $confirmation) {
            Confirmation(items: selection) { items in
                confirmation = false
                model.eraseCleanupSelection(items)
            }
        }
    }

    private var landing: some View {
        VStack(spacing: 32) {
            DiskGauge(volume: model.monitor.reading.volume, report: nil, scanning: scanning)
            VStack(spacing: 12) {
                if scanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(model.analysisStage.scanningLabel)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }.frame(height: 32)
                    .dustAnimation(model.analysisStage)
                    Button("Annuler l’analyse") { model.cancel() }
                        .buttonStyle(.borderless)
                } else {
                    Button { model.scan() } label: {
                        Label("Analyser le Mac", systemImage: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge)
                    .disabled(model.job != nil)
                }
            }
            .frame(width: 384)
        }
        .frame(maxWidth: .infinity)
    }

    private func results(_ report: Report) -> some View {
        return HStack(spacing: 40) {
            DiskGauge(volume: model.monitor.reading.volume, report: report, scanning: false)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Heading(title: "Nettoyage", subtitle: "Dernière analyse à " + report.date.formatted(date: .omitted, time: .shortened))
                    Spacer(minLength: 4)
                    PartialWarning(count: report.missed)
                }.gridProbe("titre", area: "nettoyage")

                VStack(spacing: 0) {
                    ForEach(CleanupCategory.allCases) { group in
                        row(group, items: report.groups[group] ?? [])
                        if group != .trash { Divider().padding(.leading, 32) }
                    }
                }.gridProbe("catégories", area: "nettoyage")

                VStack(spacing: 8) {
                    if !selection.isEmpty {
                        HStack {
                            Text("\(selection.count) éléments sélectionnés")
                            Spacer()
                            Text(Format.size(selection.reduce(0) { $0 + $1.node.bytes }))
                                .monospacedDigit().contentTransition(.numericText())
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button(role: .destructive) { confirmation = true } label: {
                            HStack(spacing: 8) {
                                if model.deleting { ProgressView().controlSize(.small) }
                                else { Image(systemName: "trash") }
                                Text(model.deleting ? "Suppression…" : "Supprimer")
                                    .contentTransition(.opacity)
                            }.font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                        }.buttonStyle(.borderedProminent).controlSize(.extraLarge)
                            .disabled(model.job != nil || model.deleting || selection.isEmpty)
                        Button("Nouvelle analyse") { model.scan() }
                            .controlSize(.large).disabled(model.job != nil || model.deleting)
                    }
                }.gridProbe("action", area: "nettoyage")
                    .dustAnimation(selection.count)
                    .dustAnimation(model.deleting)
            }.gridArea("nettoyage", inset: 0)
                .frame(minWidth: 404, maxWidth: .infinity)
        }.gridProbe("analyse", area: "accueil").gridArea("accueil", inset: 0)
    }

    private func row(_ category: CleanupCategory, items: [Candidate]) -> some View {
        let selectable = items.filter(\.selectable)
        let ids = Set(selectable.map(\.id))
        let count = model.cleanupSelection.intersection(ids).count
        let allSelected = !ids.isEmpty && count == ids.count
        let size = selectable.reduce(0) { $0 + $1.node.bytes }
        return HStack(spacing: 8) {
            Button { model.examine(category) } label: {
                HStack(spacing: 8) {
                    Image(systemName: category.symbol).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(category.tint)
                        .frame(width: 24, height: 24)
                        .background(category.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    Text(category.rawValue).font(.system(size: 13, weight: .medium))
                        .lineLimit(1).help(category.rawValue)
                    Spacer(minLength: 4)
                    Text(Format.size(size)).monospacedDigit()
                        .foregroundStyle(items.isEmpty ? .secondary : .primary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(DustRowButtonStyle())
                .disabled(items.isEmpty || model.job != nil || model.deleting)
            Button {
                if allSelected { model.cleanupSelection.subtract(ids) }
                else { model.cleanupSelection.formUnion(ids) }
            } label: {
                Image(systemName: allSelected ? "checkmark.square.fill" : count > 0 ? "minus.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundStyle(count > 0 ? Color.jade : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }.buttonStyle(.plain)
                .disabled(ids.isEmpty || model.job != nil || model.deleting)
                .accessibilityLabel("Sélectionner " + category.rawValue)
                .accessibilityValue("\(count) sur \(ids.count)")
                .help(allSelected ? "Désélectionner la catégorie" : "Sélectionner la catégorie")
        }.padding(.vertical, 4)
            .dustAnimation(count)
    }
}

private struct DiskGauge: View {
    let volume: Volume?
    let report: Report?
    let scanning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    private var fraction: Double {
        guard let volume, volume.total > 0 else { return 0 }
        return min(1, max(0, Double(volume.used) / Double(volume.total)))
    }

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle().fill(RadialGradient(colors: [.sea.opacity(0.11), .sea.opacity(0)],
                                              center: .center, startRadius: 12, endRadius: 156))
                Circle().strokeBorder(.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 8, dash: [1, 5]))
                Circle().stroke(Color.sea.opacity(0.12), lineWidth: 16).padding(20)
                Circle().trim(from: 0, to: appeared ? fraction : 0)
                    .stroke(AngularGradient(colors: [.sea, .sea, .jade, .sea],
                                            center: .center), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(20)
                    .dustAnimation(appeared, duration: 0.66)
                    .dustAnimation(fraction, duration: 0.66)
                if scanning && !reduced {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        Circle().trim(from: 0, to: 0.22)
                            .stroke(AngularGradient(colors: [.clear, .jade, .clear],
                                                    center: .center, startAngle: .zero, endAngle: .degrees(90)),
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate
                                .truncatingRemainder(dividingBy: 2) * 180))
                            .padding(8)
                    }.accessibilityHidden(true)
                }
                VStack(spacing: 8) {
                    Image(systemName: report == nil ? "internaldrive" : "sparkles")
                        .font(.system(size: 24, weight: .medium)).foregroundStyle(Color.jade)
                        .contentTransition(.symbolEffect(.replace))
                    Text((report?.bytes ?? volume?.available).map { Format.size($0) } ?? "—")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit().tracking(-1).lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                    Text(report == nil ? "disponibles" : "à examiner").font(.title3).foregroundStyle(.secondary)
                }.padding(.horizontal, 44)
                    .dustAnimation(report?.bytes ?? volume?.available)
            }.frame(maxWidth: 304, maxHeight: 304).aspectRatio(1, contentMode: .fit)
                .accessibilityElement(children: .combine)
                .onChange(of: volume?.total, initial: true) { _, value in if value != nil { appeared = true } }
            if let volume {
                HStack(spacing: 8) {
                    Circle().fill(Color.sea).frame(width: 8, height: 8)
                    Text("\(Format.size(volume.used)) utilisés sur \(Format.size(volume.total))")
                        .foregroundStyle(.secondary).monospacedDigit()
                        .contentTransition(.numericText())
                }.dustAnimation(volume.used)
            }
        }
    }
}
