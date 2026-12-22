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
        case .trash: "trash"
        }
    }

    var tint: Color {
        switch self {
        case .caches: .jade
        case .tools: .lake
        case .remains: .amber
        case .logs: .secondary
        case .downloads: .cyan
        case .trash: .secondary
        }
    }
}

struct AnalysisView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("downloads") private var downloads = false
    @AppStorage("trash") private var trash = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                HStack(spacing: 40) {
                    DiskGauge(volume: model.monitor.reading.volume, report: model.report)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Heading(title: "Nettoyage", subtitle: subtitle)
                            Spacer()
                            if let report = model.report { PartialWarning(count: report.missed) }
                        }.gridProbe("titre", area: "nettoyage")
                        VStack(spacing: 0) {
                            ForEach(CleanupCategory.allCases) { group in
                                row(group)
                                if group != .trash { Divider().padding(.leading, 40) }
                            }
                        }.gridProbe("catégories", area: "nettoyage")
                        primaryAction.gridProbe("action", area: "nettoyage")
                    }.gridArea("nettoyage", inset: 0)
                    .frame(minWidth: 404, maxWidth: .infinity)
                }.gridProbe("analyse", area: "accueil")
                Summary(monitor: model.monitor).gridProbe("ressources", area: "accueil")
            }
            .padding(.horizontal, 40).padding(.vertical, 20).gridArea("accueil")
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private var subtitle: String {
        if let report = model.report {
            return "Dernière analyse à " + report.date.formatted(date: .omitted, time: .shortened)
        }
        return "Les téléchargements et la Corbeille sont facultatifs."
    }

    @ViewBuilder private func row(_ category: CleanupCategory) -> some View {
        let optional = category == .downloads || category == .trash
        let enabled = category == .downloads ? $downloads : $trash
        let items = model.report?.groups[category] ?? []
        let scanned = model.report != nil && model.lastOptions.contains(category)
        HStack(spacing: 12) {
            Image(systemName: category.symbol).font(.system(size: 16, weight: .medium))
                .foregroundStyle(category.tint)
                .frame(width: 28, height: 28)
                .background(category.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            Text(category.rawValue).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if scanned {
                Text(Format.size(items.reduce(0) { $0 + $1.node.bytes }))
                    .monospacedDigit().foregroundStyle(items.isEmpty ? .secondary : .primary)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            } else if optional {
                Toggle(category.rawValue, isOn: enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(model.job != nil)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jade)
                    .accessibilityLabel("Inclus")
            }
        }
        .padding(.vertical, 8).contentShape(Rectangle())
        .modifier(CleanupCategoryAction(active: scanned, disabled: model.job != nil) { model.examine(category) })
    }

    private var primaryAction: some View {
        HStack(spacing: 12) {
            let ready = model.report != nil && model.lastOptions.contains(.downloads) == downloads
                && model.lastOptions.contains(.trash) == trash
            Button {
                if ready { model.examine() } else { model.scan() }
            } label: {
                Label(ready ? "Examiner les fichiers" : "Analyser le Mac",
                      systemImage: ready ? "list.bullet" : "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
            }.buttonStyle(.borderedProminent).controlSize(.extraLarge)
                .disabled(model.job != nil || (ready && model.report?.items.isEmpty == true))
            if model.report != nil {
                Button { model.report = nil } label: { Image(systemName: "slider.horizontal.3") }
                    .controlSize(.large).help("Modifier les emplacements")
            }
        }
    }
}

private struct CleanupCategoryAction: ViewModifier {
    let active: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false
    func body(content: Content) -> some View {
        if active {
            Button(action: action) {
                content.background(.primary.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).onHover { hovered = $0 }.disabled(disabled)
        } else { content }
    }
}

private struct DiskGauge: View {
    let volume: Volume?
    let report: Report?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    private var fraction: Double {
        guard let volume, volume.total > 0 else { return 0 }
        return Double(volume.used) / Double(volume.total)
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
                    .animation(reduced ? nil : .smooth(duration: 0.66), value: appeared)
                VStack(spacing: 8) {
                    Image(systemName: report == nil ? "internaldrive" : "sparkles")
                        .font(.system(size: 24, weight: .medium)).foregroundStyle(Color.jade)
                    Text((report?.bytes ?? volume?.available).map { Format.size($0) } ?? "—")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit().tracking(-1).lineLimit(1).minimumScaleFactor(0.7)
                    Text(report == nil ? "disponibles" : "à examiner").font(.title3).foregroundStyle(.secondary)
                }.padding(.horizontal, 44)
            }.frame(maxWidth: 288, maxHeight: 288).aspectRatio(1, contentMode: .fit)
                .accessibilityElement(children: .combine)
                .onChange(of: volume?.total, initial: true) { _, value in if value != nil { appeared = true } }
            if let volume {
                HStack(spacing: 8) {
                    Circle().fill(Color.sea).frame(width: 8, height: 8)
                    Text("\(Format.size(volume.used)) utilisés sur \(Format.size(volume.total))")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

private struct Summary: View {
    @Environment(AppModel.self) private var model
    let monitor: Monitor
    var body: some View {
        let reading = monitor.reading
        VStack(spacing: 12) {
            HStack {
                Text("État du Mac").font(.title3.bold())
                Spacer()
                Button { model.page = .performance } label: {
                    HStack(spacing: 4) {
                        Text("Performances")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.foregroundStyle(Color.jade)
                }.buttonStyle(.plain)
            }
            HStack(spacing: 20) {
                metric("Processeur", value: Format.percent(reading.cpu), icon: "cpu") {
                    Sparkline(history: monitor.history, key: \.cpu, tint: .sea)
                }
                Divider().frame(height: 48)
                metric("Mémoire", value: reading.memory.map { Format.size($0.used, ram: true) } ?? "—", icon: "memorychip") {
                    if let m = reading.memory { Meter(value: m.fraction, color: m.color) }
                }
                Divider().frame(height: 48)
                let power = reading.power
                metric("Batterie", value: power.map { "\($0.percent) %" } ?? "—", icon: "bolt") {
                    if let power {
                        HStack(spacing: 2) {
                            ForEach(0..<16, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 2).fill(i * 100 < power.percent * 16 ? Color.sea : .line)
                            }
                        }.frame(height: 20)
                    }
                }
            }.padding(.horizontal, 24).padding(.vertical, 20).surface()
        }
    }

    private func metric<Graphic: View>(_ title: String, value: String, icon: String,
                                       @ViewBuilder graphic: () -> Graphic) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: icon).foregroundStyle(.secondary)
                Text(value).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
            }.fixedSize()
            graphic().frame(maxWidth: .infinity).frame(height: 40)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
