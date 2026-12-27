import AppKit
import SwiftUI
import TheGuardCore

/// What an open menu costs, with everything changing. Nothing is shown: the window is there, but clear.
@MainActor enum MenuCost {
    static func measure(_ seconds: Double, every: Double) async {
        let w = Studio.panelWatch(.calm), state = MenuState(w); w.access = [Access(app: "Music", uses: .microphone, ai: false, since: 0)]
        let win = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 316, height: 700), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: MenuPanel(watch: w, state: state)); win.alphaValue = 0.02; win.ignoresMouseEvents = true; win.level = .floating; win.orderFrontRegardless()
        func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        try? await Task.sleep(for: .seconds(2)); let a = cpu(), began = Date(), end = began.addingTimeInterval(seconds), drawn = state.lines.frames
        while Date() < end {
            var r = w.reading; r.time = Date(); r.cpu = .random(in: 10...70); r.gpu = .random(in: 5...60); r.freePercent = .random(in: 68...72); w.reading = r
            w.apps = w.apps.map { var x = $0; x.memory_mb += .random(in: -20...20); x.cpu_percent = .random(in: 0...20); return x }
            try? await Task.sleep(for: .seconds(every))
        }
        let t = Date().timeIntervalSince(began); print(String(format: "open menu: %.1f%% of one core, drawing %.0f times a second%@", (cpu() - a) / t * 100, Double(state.lines.frames - drawn) / t, w.popoverOpen ? "" : ", but hidden")); exit(0)
    }
}
