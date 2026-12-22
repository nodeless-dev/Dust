import SwiftUI
import DustKit
import Charts

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }

    static let canvas = adaptive(0xF9FAFA, 0x191B1C)
    static let panel = adaptive(0xFFFFFF, 0x232627)
    static let jade = adaptive(0x00795E, 0x65DBB6)
    static let sea = adaptive(0x139974, 0x50CFAB)
    static let lake = adaptive(0x3175BC, 0x71B3F5)
    static let amber = adaptive(0xB97317, 0xF1B764)
    static let line = Color.primary.opacity(0.09)
}

extension View {
    func surface() -> some View {
        background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line) }
    }

    func pagePadding() -> some View {
        padding(.horizontal, 32).padding(.top, 20).padding(.bottom, 28)
    }
}

enum Format {
    static func number(_ number: Double, places: Int = 1) -> String {
        number.formatted(.number.locale(Locale(identifier: "fr_FR")).precision(.fractionLength(0...places)))
    }

    static func size(_ bytes: Int64, ram: Bool = false) -> String {
        let factor = ram ? 1024.0 : 1000.0
        var value = Double(bytes)
        var unit = 0
        while value >= factor && unit < 4 { unit += 1; value /= factor }
        return number(value, places: value >= 100 ? 0 : 1) + " " + ["o", "Ko", "Mo", "Go", "To"][unit]
    }

    static func percent(_ value: Double?) -> String {
        value.map { number($0 * 100, places: 0) + " %" } ?? "—"
    }
}

extension Memory {
    var fraction: Double { Double(used) / Double(total) }
    var pressureLabel: String {
        switch pressure {
        case 1: "Pression normale"
        case 2: "Pression élevée"
        case 4: "Pression critique"
        default: "Pression inconnue"
        }
    }
    var color: Color {
        switch pressure {
        case 1: .sea
        case 2: .amber
        case 4: .red
        default: .secondary
        }
    }
}

extension Power {
    var state: String { charging ? "En charge" : (plugged ? "Sur secteur" : "Sur batterie") }
}

struct Heading: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .bold)).tracking(-0.5)
            Text(subtitle).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(subtitle)
        }
    }
}

struct Sparkline: View {
    let history: [Point]
    let key: KeyPath<Point, Double?>
    let tint: Color
    var body: some View {
        let values = history.filter { $0[keyPath: key] != nil }
        Chart(values) { point in
            let x = PlottableValue.value("Heure", point.id)
            let y = PlottableValue.value("Utilisation", point[keyPath: key] ?? 0)
            AreaMark(x: x, y: y)
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: x, y: y).lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .foregroundStyle(tint).interpolationMethod(.monotone)
            if point.id == values.last?.id {
                PointMark(x: x, y: y).foregroundStyle(tint).symbolSize(20)
            }
        }
        .chartYScale(domain: 0...1).chartXAxis(.hidden).chartYAxis(.hidden)
        .padding(4).accessibilityHidden(true)
        .dustAnimation(values.last?.id, duration: 0.4)
    }
}

struct Meter: View {
    let value: Double
    var color: Color = .sea
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Color.line).overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }.frame(height: 8)
            .dustAnimation(value, duration: 0.4)
            .dustAnimation(color)
    }
}

struct AppIcon: View {
    let path: String?
    @State private var icon: NSImage?
    var body: some View {
        Group {
            if let icon { Image(nsImage: icon).resizable() }
            else { Image(systemName: "app.dashed").foregroundStyle(.secondary) }
        }.frame(width: 28, height: 28)
            .task(id: path) {
                guard let path else { return }
                let fetched = await Self.fetch(path)
                if !Task.isCancelled { icon = fetched }
            }
            .dustAnimation(icon != nil)
    }

    @concurrent nonisolated static func fetch(_ path: String) async -> sending NSImage {
        NSWorkspace.shared.icon(forFile: path)
    }
}

struct PartialWarning: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Label("Analyse partielle (\(count))", systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
                .help("Certains éléments sont inaccessibles ou ont changé pendant l’analyse. Les tailles peuvent être incomplètes.")
        }
    }
}

// Consistent, interruptible motion with the system's Reduce Motion preference.
extension View {
    func dustAnimation<Value: Equatable>(_ value: Value, duration: Double = 0.28) -> some View {
        modifier(DustMotion(value: value, duration: duration))
    }
}

private struct DustMotion<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let value: Value
    let duration: Double

    func body(content: Content) -> some View {
        content.animation(reduced ? nil : .smooth(duration: duration), value: value)
    }
}

struct DustRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.985 : 1)
            .dustAnimation(configuration.isPressed, duration: 0.16)
    }
}
