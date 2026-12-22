import SwiftUI
import DustKit

struct PerformanceView: View {
    @Environment(AppModel.self) private var model
    @State private var byCPU = false
    @State private var expanded = Set<String>()
    private var reading: Reading { model.monitor.reading }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Heading(title: "Performances", subtitle: [reading.chip, reading.cores].filter { !$0.isEmpty }.joined(separator: " · "))
                    Spacer()
                    Label(thermal, systemImage: "thermometer.medium").foregroundStyle(.secondary)
                }.gridProbe("entête", area: "performances")
                HStack(spacing: 16) {
                    chart("Processeur", icon: "cpu", value: Format.percent(reading.cpu), key: \.cpu, color: .sea)
                    chart("Processeur graphique", icon: "display", value: Format.percent(reading.gpu), key: \.gpu, color: .lake)
                    battery
                }.gridProbe("charge", area: "performances")
                if let memory = reading.memory { MemoryBar(memory: memory).gridProbe("mémoire", area: "performances") }
                HStack {
                    Text("Applications et processus").font(.title3.bold())
                    Spacer()
                    Picker("Trier par", selection: $byCPU) {
                        Text("Mémoire").tag(false)
                        Text("CPU").tag(true)
                    }.pickerStyle(.segmented).fixedSize().labelsHidden()
                }.gridProbe("tri", area: "performances")
                let groups = byCPU ? reading.processes.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) } : reading.processes
                let maxMemory = max(1, groups.first?.memory ?? 0)
                let maxCPU = max(0.01, groups.first?.cpu ?? 0)
                LazyVStack(spacing: 0) {
                    ForEach(groups.prefix(40)) { group in
                        ProcessRow(group: group, byCPU: byCPU, expanded: $expanded,
                                   fraction: byCPU ? (group.cpu ?? 0) / maxCPU : Double(group.memory) / Double(maxMemory))
                        Divider()
                    }
                }
                .dustAnimation(byCPU)
                .dustAnimation(expanded)
                Text("Les 40 premiers groupes accessibles sont affichés. Pour un processus, 100 % correspond à un cœur.")
                    .foregroundStyle(.secondary)
            }.pagePadding().gridArea("performances")
        }
    }

    private var thermal: String {
        switch reading.thermal {
        case .nominal: "État thermique normal"
        case .fair: "Chauffe modérée"
        case .serious: "Chauffe élevée"
        case .critical: "Chauffe critique"
        @unknown default: "État thermique inconnu"
        }
    }

    private func chart(_ name: String, icon: String, value: String, key: KeyPath<Point, Double?>, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(name, systemImage: icon).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText()).dustAnimation(value)
            if value != "—" {
                Sparkline(history: model.monitor.history, key: key, tint: color).frame(height: 44)
            } else {
                Text("Mesure indisponible").foregroundStyle(.secondary).frame(height: 44)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).surface()
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(reading.power?.state ?? "Alimentation", systemImage: "bolt").foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(reading.power.map { "\($0.percent) %" } ?? "—")
                    .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText()).dustAnimation(reading.power?.percent)
                if let time = reading.power?.minutes {
                    Text("≈ \(time / 60) h \(time % 60) min").font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                if let power = reading.power {
                    Meter(value: Double(power.percent) / 100, color: power.percent <= 15 ? .amber : .sea)
                    HStack {
                        Text(power.health.map { "Capacité ≈ \($0) %" } ?? "Capacité inconnue")
                        Spacer()
                        if let cycles = power.cycles { Text("\(cycles) cycles") }
                    }.font(.callout).foregroundStyle(.secondary).help("Rapport estimé entre la capacité nominale et la capacité d’origine.")
                } else { Text("Aucune batterie détectée").foregroundStyle(.secondary) }
            }.frame(height: 44)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).surface()
    }
}

private struct MemoryBar: View {
    let memory: Memory
    var body: some View {
        let segments: [(String, Int64, Color)] = [
            ("Apps", memory.apps, .sea), ("Câblée", memory.wired, .lake),
            ("Compressée", memory.compressed, .amber), ("Cache et autre", memory.cache, .secondary.opacity(0.65)),
            ("Libre", memory.free, .secondary.opacity(0.22))
        ]
        VStack(spacing: 12) {
            HStack {
                Text("Mémoire").font(.headline)
                Text("\(Format.size(memory.used, ram: true)) sur \(Format.size(memory.total, ram: true))")
                Spacer()
                if let swap = memory.swap { Text("Swap \(Format.size(swap, ram: true))").foregroundStyle(.secondary) }
                Label(memory.pressureLabel, systemImage: "waveform.path.ecg").foregroundStyle(memory.color)
            }
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(segments.indices, id: \.self) { i in
                        segments[i].2.frame(width: proxy.size.width * Double(segments[i].1) / Double(memory.total))
                    }
                }.clipShape(Capsule())
            }.frame(height: 12)
                .dustAnimation(memory.used, duration: 0.4)
            HStack(spacing: 4) {
                ForEach(segments.indices, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 4) }
                    Circle().fill(segments[i].2).frame(width: 8, height: 8)
                    Text(segments[i].0).foregroundStyle(.secondary)
                    Text(Format.size(segments[i].1, ram: true))
                }
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.85)
        }.monospacedDigit().padding(16).surface()
    }
}

private struct ProcessRow: View {
    let group: ProcessGroup
    let byCPU: Bool
    @Binding var expanded: Set<String>
    let fraction: Double
    var body: some View {
        let open = expanded.contains(group.id)
        Button {
            if open { expanded.remove(group.id) } else { expanded.insert(group.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width: 12)
                AppIcon(path: group.bundle)
                Text(group.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Meter(value: fraction, color: .sea).frame(maxWidth: .infinity)
                Text(Format.percent(group.cpu)).frame(width: 80, alignment: .trailing)
                    .foregroundStyle(byCPU ? .primary : .secondary)
                Text(Format.size(group.memory, ram: true)).frame(width: 88, alignment: .trailing)
                    .foregroundStyle(byCPU ? .secondary : .primary)
            }.monospacedDigit().padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(DustRowButtonStyle())
        if open {
            ForEach(group.entries) { entry in
                HStack(spacing: 12) {
                    Text(entry.name).lineLimit(1)
                    Text("PID \(entry.id)").foregroundStyle(.secondary)
                    Spacer()
                    Text(Format.percent(entry.cpu)).frame(width: 80, alignment: .trailing)
                    Text(Format.size(entry.memory, ram: true)).frame(width: 88, alignment: .trailing)
                }.font(.callout).monospacedDigit().padding(.leading, 64).padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
    }
}
