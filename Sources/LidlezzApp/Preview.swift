#if DEBUG
import AppKit
import SwiftUI
import LidlezzCore

/// `LIDLEZZ_PREVIEW=bag LIDLEZZ_HOME=/tmp/x swift run LidlezzApp` opens the panel in a plain window
/// without touching sleep, login items or the real settings. Debug builds only.
enum Preview {
    private static let scene = ProcessInfo.processInfo.environment["LIDLEZZ_PREVIEW"]
    static var isOn: Bool { scene != nil }
    static var isStaged: Bool { scene == "bag" }
    private static var window: NSWindow?

    /// Draws its controls as if it had focus, without taking focus from whoever is working.
    private final class ActiveLookingWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc var hasKeyAppearance: Bool { true }
    }

    @MainActor static func show(_ model: Model) {
        if let tab = ProcessInfo.processInfo.environment["LIDLEZZ_TAB"].flatMap(PanelTab.init(rawValue:)) { model.tab = tab }
        NSApp.setActivationPolicy(.accessory)
        let host = NSHostingController(rootView: StatusPanel().environmentObject(model)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.controlActiveState, .key))
        host.sizingOptions = .preferredContentSize
        let w = ActiveLookingWindow(contentViewController: host)
        w.styleMask = [.borderless]
        w.title = "Lidlezz preview"
        w.setFrameOrigin(NSPoint(x: 200, y: 300))
        if scene == "light" { w.appearance = NSAppearance(named: .aqua) } else { w.appearance = NSAppearance(named: .darkAqua) }
        w.orderFrontRegardless()
        window = w
        model.panelDidOpen()
        print("window \(w.windowNumber)"); fflush(stdout)
    }

    /// The states a desk Mac on its charger never shows.
    static func stage(_ s: inout Snapshot) {
        guard isStaged else { return }
        s.soc = 61
        s.startedAt = Date().addingTimeInterval(-(2 * 3600 + 14 * 60))
        s.battery = Battery(percent: History.samples(since: .distantPast).last?.p ?? 84, charging: false, onAC: false, watts: 6.2, fullWattHours: 50)
        s.averageWatts = 6.2
        s.lidMode = true
        s.paused = ["Photos analysis", "Time Machine", Guardian.lowPowerLabel]
    }
}
#endif
