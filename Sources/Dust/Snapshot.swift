#if DEBUG
import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Save the main window and settings in both appearances for development.
enum Snapshot {
    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["APP_SNAPSHOT"], !dir.isEmpty else { return }
        // Only write inside a dedicated temporary folder.
        guard dir.hasPrefix("/tmp/Dust-") else {
            print("SNAPSHOT refused: use a temporary Dust folder")
            NSApp.terminate(nil)
            return
        }
        let only = env["APP_SNAPSHOT_PAGES"].map { Set($0.split(separator: ",").map(String.init)) }
        Task {
            // A sleeping display gives screencapture nothing. Declaring user
            // activity wakes it; the assertion keeps it on until the run quits.
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Snapshots" as CFString, kIOPMUserActiveLocal, &activity)
            var awake: IOPMAssertionID = 0
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Snapshots" as CFString, &awake)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? await Task.sleep(for: .seconds(1.5))
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                for page in Page.allCases where only?.contains(page.rawValue) ?? true {
                    NSApp.activate()
                    model.page = page
                    model.visible = true
                    if page == .analysis {
                        model.report = nil
                        model.cleanupSelection.removeAll()
                    }
                    if page == .brew && model.brewStatus == nil { model.brew(.check) }
                    if page == .storage { model.explore([Bundle.main.bundleURL.appending(path: "Contents")]) }
                    try? await Task.sleep(for: .seconds(page == .performance ? 4.5 : 1.3))
                    for _ in 0..<90 where model.job != nil {
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                    print("SNAPSHOT", page.rawValue, model.visible, model.monitor.reading.processes.count, model.inventory?.apps.count ?? 0, NSApp.isActive)
                    capture(to: "\(dir)/\(page.rawValue)-\(mode).png")
                    if page == .analysis, env["DUST_FIXTURE"]?.hasPrefix("/private/tmp/DustCheck.") == true {
                        model.scan()
                        for _ in 0..<90 where model.job != nil {
                            try? await Task.sleep(for: .milliseconds(300))
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                        capture(to: "\(dir)/Analyse-results-\(mode).png")
                    }
                }
            }
            if only == nil || only?.contains("settings") == true {
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(0.6))
                    let settings = NSApp.windows.first { $0.canBecomeKey && $0.isVisible && $0 !== main && !$0.isSheet }
                    if let settings { capture(to: "\(dir)/settings-\(mode).png", window: settings) }
                }
            }
            print("SNAPSHOT done \(dir)")
            // An open sheet refuses terminate, and the run would wait forever.
            for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
            NSApp.terminate(nil)
        }
    }

    /// Captures the real window with screencapture, so glass, sidebars, and
    /// materials look exactly as on screen. That needs Screen Recording
    /// permission for the process that launched the capture.
    /// Without it, falls back to drawing the view hierarchy, which leaves
    /// sidebars and glass blank.
    private static func capture(to path: String, window: NSWindow? = nil) {
        // Another app can hide this one while snapshots run (computer use hides
        // apps it does not control). Hidden windows cannot be captured.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        // Active, like a window someone is using: real accent colors and focus rings.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let size = window.contentView?.bounds.size ?? .zero
        GridProbes.shared.write(to: path.replacingOccurrences(of: ".png", with: "-layout.json"), window: size)
        try? FileManager.default.removeItem(atPath: path)
        // The first capture of a run sometimes misses the window. Try three times.
        for _ in 1...3 {
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try? shot.run()
            shot.waitUntilExit()
            if FileManager.default.fileExists(atPath: path) {
                print("SNAPSHOT \(path)")
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (fallback: no Screen Recording permission, sidebars and glass are blank)")
        }
    }
}

#endif
