import AppKit
import ServiceManagement
import SwiftUI
import TheGuardCore

enum SettingsSection: String, CaseIterable { case general = "General", emergencies = "Emergencies", never = "Never pause", watching = "Watching", agents = "AI agents", tools = "AI tools", sound = "Sound and movement" }

/// The console's Settings tab. Whatever doesn't fit the window scrolls under the heading.
struct SettingsView: View {
    @ObservedObject var model: ConsoleModel
    @ObservedObject var watch: Watch
    private var total: UInt64 { watch.reading.totalBytes }
    @State private var editingRules = false
    @AppStorage("finish") private var finish = "system"
    @AppStorage("widePressure") private var widePressure = false
    @AppStorage("updates") private var updates = true
    @AppStorage("autoPause") private var autoPause = true
    @AppStorage("captureCheck") private var captureCheck = true
    @AppStorage("privacy") private var privacy = "first"
    @AppStorage("agentsShare") private var share = true
    @AppStorage("keepFree") private var keepFree = 0
    @AppStorage("turnOrder") private var order = "bid"
    @AppStorage("sounds") private var sounds = true
    @AppStorage("volume") private var volume = 0.7
    @AppStorage("speak") private var speak = false
    @AppStorage("voice") private var voice = "marshall"
    @AppStorage("lineSound") private var lineSound = false
    @AppStorage("stringSound") private var strings = "harp"
    @AppStorage("movement") private var movement = true
    @State private var may = Prefs.agentsPause
    @State private var protected = Prefs.protected
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var problem: String?
    @State private var answer: String?
    @State private var copied = false
    @State private var lines = LineModel()
    @State private var seen = false
    @State private var last: CGPoint?
    @Environment(\.palette) private var p

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsSection.allCases, id: \.self) { s in
                    Button { model.section = s } label: { Text(s.rawValue).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(QuietButton(on: model.section == s, quiet: model.section != s, height: 36, side: 12)).accessibilityAddTraits(model.section == s ? .isSelected : []).accessibilityIdentifier("console.section.\(s.rawValue)")
                }
            }.frame(width: 196).padding(.leading, 28).padding(.top, 22)
            GeometryReader { g in
                if model.section == .tools {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("AI tools").font(.system(size: 30, weight: .light)).accessibilityAddTraits(.isHeader)
                            .padding(.leading, 28).padding(.top, 22)
                        ConnectionsView(stacked: g.size.width < 800, watch: watch)
                    }
                } else {
                    page(min(674, g.size.width - 110)).padding(.leading, min(72, max(40, g.size.width - 674 - 110)))
                }
            }
        }
        .background(Seen { seen = $0 })
        .sheet(isPresented: $editingRules) {
            AgentsView(watch: watch, page: .rubric).frame(width: 900, height: 544).finished()
        }
        .task(id: answer) { guard answer != nil, answer != "Checking…", (try? await Task.sleep(for: .seconds(60))) != nil else { return }; answer = nil }      // an answer is about the moment it was given
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in if protected != Prefs.protected { protected = Prefs.protected }; if may != Prefs.agentsPause { may = Prefs.agentsPause } }     // the menu can change them too
    }
    func page(_ w: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.section.rawValue).font(.system(size: 30, weight: .light)).tracking(-0.6).accessibilityAddTraits(.isHeader)
            sample(w).padding(.top, 6).padding(.bottom, 4)
            ScrollView { VStack(alignment: .leading, spacing: 0) { options }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 22) }.scrollBounceBehavior(.basedOnSize).id(model.section)      // a section starts at its top
        }.frame(width: w, alignment: .topLeading).padding(.top, 22)
    }

    // MARK: the sections

    @ViewBuilder private var options: some View {
        switch model.section {
        case .tools: EmptyView() // Has its own scrolling list.
        case .general:
            row("Open when I log in", problem) { flip("Open when I log in", $login) }.onChange(of: login) { _, on in
                guard on != (SMAppService.mainApp.status == .enabled) else { return }
                do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = nil }
                catch { problem = "macOS didn't allow that. Try System Settings > General > Login Items."; login = SMAppService.mainApp.status == .enabled }
            }
            row("Finish") { choose("Finish", $finish, [("system", "Match system"), ("black", "Black"), ("navy", "Navy"), ("rust", "Rust"), ("stone", "Stone")]) { v in Chip(finish: Finish(rawValue: v)) } }
            row("Menu size", "Large shows context, limits and sessions beside your apps.") {
                choose("Menu size", $widePressure, [(false, "Small"), (true, "Large")])
            }
            row("Look for new versions", "Checks GitHub every few hours and when you open TheGuard, at most once an hour. You choose when to install.") { flip("Look for new versions", $updates) }
            row("Version \(Watch.version)", answer) { HStack(spacing: 6) {
                UpdateButton(watch: AppDelegate.watch)
                Button("View on GitHub") { NSWorkspace.shared.open(Updates.home) }.buttonStyle(PillButton())
                Button("Check now") { answer = "Checking…"; Task { switch await AppDelegate.watch.checkForUpdates() { case .newer(let v): answer = "Version \(v) is available."; case .current: answer = "You have the latest."; case .unknown: answer = "Couldn't reach GitHub." } } }.buttonStyle(PillButton())
            } }
        case .emergencies:
            row("Pause the biggest app", "When memory is almost gone. Its windows stay as they were, but calls and downloads may drop. If this is off, you're only told.") { flip("Pause the biggest app", $autoPause) }
            row("Tell me if screen recording gets stuck", "When macOS keeps recording for an app that has quit.") { flip("Tell me if screen recording gets stuck", $captureCheck) }
        case .never:
            VStack(spacing: 0) { ForEach(protected, id: \.self) { n in row(n) { Button("Remove") { protected.removeAll { $0 == n }; Prefs.protected = protected }.buttonStyle(PillButton()).accessibilityLabel("Remove \(n)") } } }
            row("Always left alone", "macOS and recognized installations of terminals, calling apps and security tools. Add other copies below.") { EmptyView() }
            row("Add another app") { Menu("Choose…") { ForEach(running, id: \.self) { n in Button(n) { protected.append(n); Prefs.protected = protected } } }.menuStyle(.button).buttonStyle(PillButton()).menuIndicator(.hidden).fixedSize() }
        case .watching:
            row("Tell me about camera, microphone and screen use", "The menu always shows what's in use now.") { choose("Tell me about camera, microphone and screen use", $privacy, [("first", "First time"), ("ai", "AI apps"), ("always", "Every time"), ("never", "Never")]) }
        case .agents:
            row("Let agents share this computer", "They see what's busy, claim room and bid for a turn.") { flip("Let agents share this computer", $share) }
            row("Agent rules", "Review the limits TheGuard uses to flag trouble.") {
                Button("Edit rules…") { editingRules = true }.buttonStyle(PillButton())
            }
            row("Agents can pause your apps", "You're told each time, and one click undoes it. They never quit anything.") { choose("Agents can pause your apps", Binding(get: { may }, set: { may = $0; Prefs.agentsPause = $0 }), [("never", "Never"), ("ask", "Ask me"), ("tell", "Yes, tell me")]) }
            row("Always keep free", "No agent can use this memory. Automatic is \(Self.automatic(total)) here.") { choose("Always keep free", $keepFree, [(0, "Automatic"), (10, "10%"), (15, "15%"), (20, "20%")]) }
            row("Who goes first") { choose("Who goes first", $order, [("bid", "Highest bid"), ("asked", "First to ask")]) }
            row("Tell your agents", "Agents connected to TheGuard know already. Paste this for the rest.") { Button(copied ? "Copied" : "Copy the prompt") { copyText(AgentPrompt.text); Copied.show($copied) }.buttonStyle(PillButton()) }
        case .sound:
            row("Play sounds") { flip("Play sounds", $sounds) }
            row("Volume") { Slider(value: $volume, in: 0.1...1).frame(width: 180).tint(p.ink).accessibilityLabel("Volume") }.disabled(!sounds && !speak && !lineSound)
            row("Listen") { HStack(spacing: 6) { ForEach([("Question", Sound.Clip.question, 1.4), ("Emergency", .emergency, 5), ("All clear", .allClear, 2.6)], id: \.0) { n, c, k in Button(n) { LineField.touch(lines, "a", at: 0.4, pull: k * 2.5); Sound.shared.play(c, force: true) }.buttonStyle(PillButton()) } } }
            row("Say emergencies out loud", "A recorded voice. It never says the name of an app.") { flip("Say emergencies out loud", $speak) }.onChange(of: speak) { _, on in if !on { Sound.shared.quiet() } }
            // Choosing the one already chosen plays it again.
            row("Voice", "Choose one to hear it.") { choose("Voice", Binding(get: { Sound.voices.contains(voice) ? voice : Sound.voices[0] }, set: { voice = $0; LineField.touch(lines, "a", at: 0.4, pull: 5); Sound.shared.hear($0) }), Sound.voices.map { ($0, $0.capitalized) }) }
            row("Lines sound when you touch them", "Run the pointer across the line above to hear it.") { flip("Lines sound when you touch them", $lineSound) }.onChange(of: lineSound) { _, _ in LineSound.prepare() }
            row("Strings", "Choose one to hear it.") { choose("Strings", Binding(get: { PluckedString.Kind.pick(strings) }, set: { strings = $0.rawValue; LineField.touch(lines, "a", at: 0.4, pull: 5); LineSound.choose() }), PluckedString.Kind.allCases.map { ($0, $0.rawValue.capitalized) }) }.disabled(!lineSound).opacity(lineSound ? 1 : 0.5)
            row("Lines move") { choose("Lines move", $movement, [(true, "Always"), (false, "When touched")]) }
        }
    }
    /// 3 GB, but never under a tenth of the memory or over a fifth.
    static func automatic(_ total: UInt64) -> String { let g = Double(total) / 1_073_741_824, k = min(g / 5, max(g / 10, 3)); return k == k.rounded() ? "\(Int(k)) GB" : String(format: "%.1f GB", k) }
    private var running: [String] {
        let kept = Set(protected.map { $0.lowercased() })
        return Set(NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard app.activationPolicy == .regular, let path = app.executableURL?.path,
                  !Processes.alwaysSparedApplication(path) else { return nil }
            let name = Processes.name(path)
            return kept.contains(name.lowercased()) ? nil : name
        }).sorted()
    }

    // MARK: the parts

    private func row<C: View>(_ name: String, _ note: String? = nil, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 1) { Text(name).font(.system(size: 14.5, weight: .medium)); if let note { Text(note).foregroundStyle(p.quiet).fixedSize(horizontal: false, vertical: true) } }.accessibilityElement(children: .combine)
            Spacer(minLength: 0); control()
        }.padding(.vertical, 5).frame(minHeight: 60)
    }
    private func flip(_ name: String, _ on: Binding<Bool>) -> some View { Toggle(name, isOn: on).labelsHidden().toggleStyle(LineSwitch()) }
    private func choose<T: Hashable>(_ name: String, _ v: Binding<T>, _ all: [(T, String)]) -> some View { choose(name, v, all) { _ in EmptyView() } }
    private func choose<T: Hashable, C: View>(_ name: String, _ v: Binding<T>, _ all: [(T, String)], @ViewBuilder _ chip: @escaping (T) -> C) -> some View {
        HStack(spacing: 2) { ForEach(all, id: \.0) { o in let on = v.wrappedValue == o.0
            Button { v.wrappedValue = o.0 } label: { HStack(spacing: 7) { chip(o.0); Text(o.1) } }.buttonStyle(Choice(on: on)).accessibilityAddTraits(on ? .isSelected : [])
        } }.padding(3).background(p.deep, in: RoundedRectangle(cornerRadius: 10)).fixedSize().accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    // MARK: the line that shows what a section does

    private func sample(_ w: Double) -> some View {
        LineField(lines: strands(w), model: lines, visible: seen).frame(width: w, height: 74).overlay(Color.clear.contentShape(Rectangle()).onContinuousHover { h in
            guard case .active(let q) = h else { LineField.drag(lines, from: last, to: nil, []); last = nil; return }; defer { last = q }
            LineField.drag(lines, from: last, to: q, strands(w).filter { !$0.felt }.map { .init($0) }, reach: 10)
        }).accessibilityHidden(true)
    }
    private func strands(_ w: Double) -> [LineSpec] {
        func l(_ id: String, y: Double = 37, _ a: Double = 0, _ b: Double? = nil, width: Double, swing: Double, color: Color? = nil, felt: Bool = false, at: Double = 0.82, size: CGSize = CGSize(width: 40, height: 22), bead: Bool = false) -> LineSpec {
            LineSpec(id: id, from: CGPoint(x: a + width / 2, y: y), to: CGPoint(x: (b ?? w) - width / 2, y: y), width: width, color: color ?? p.strong, swing: swing, felt: felt, feltAt: at, feltColor: p.felt, feltSize: size, bead: bead, beadColor: p.ink)
        }
        switch model.section {
        case .general: return [l("a", width: 1.6, swing: 1)]
        case .emergencies: return [l("a", width: 7, swing: 4, color: autoPause ? p.line : p.veryHeavy, felt: autoPause)]
        case .never: return (0..<3).map { l("\($0)", y: 21 + Double($0) * 16, width: 1 + Double($0) * 0.7, swing: 0.8 + Double($0) * 0.5) }
        case .watching: return [l("a", width: 1.6, swing: 1.4, bead: privacy != "never")]
        case .agents, .tools: return share ? [l("a", y: 16, 0, w * 0.6, width: 5, swing: 2.4), l("b", 0, w * 0.34, width: 2, swing: 3), l("c", y: 60, w * 0.37, width: 8, swing: 0, color: p.line, felt: true, at: 0.03, size: CGSize(width: 14, height: 22))] : [l("a", width: 1.6, swing: 0.4, color: p.line)]
        case .sound: return [l("a", width: 2.4, swing: movement ? 3 : 0)]
        }
    }
}
private struct Chip: View {
    let finish: Finish?
    @Environment(\.palette) private var p
    var body: some View { Circle().fill(finish.map { AnyShapeStyle(Color(hex: $0.colors.ground)) } ?? AnyShapeStyle(LinearGradient(stops: [.init(color: Color(hex: Finish.stone.colors.ground), location: 0.5), .init(color: Color(hex: Finish.black.colors.ground), location: 0.5)], startPoint: .leading, endPoint: .trailing))).frame(width: 12, height: 12).overlay(Circle().strokeBorder(p.line, lineWidth: 1).padding(-1)) }
}
private struct Choice: ButtonStyle {
    let on: Bool
    @Environment(\.palette) private var p
    @Environment(\.isFocused) private var focused
    func makeBody(configuration c: Configuration) -> some View { c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).padding(.horizontal, 11).frame(height: 28).foregroundStyle(on ? p.ink : p.quiet).background(on ? p.card : .clear, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.ink, lineWidth: focused ? 2 : 0)).contentShape(Rectangle()) }
}
/// Filled with the knob to the right when on. The position says it as well as the colour.
struct LineSwitch: ToggleStyle {
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration c: Configuration) -> some View {
        Button { withAnimation(still ? nil : .easeInOut(duration: 0.2)) { c.isOn.toggle() } } label: { Capsule().fill(c.isOn ? p.ink : p.line).frame(width: 44, height: 26).overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(p.ground).frame(width: 20, height: 20).padding(3) }.contentShape(Capsule()) }
            .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

private struct UpdateButton: View {
    @ObservedObject var watch: Watch
    var body: some View {
        if watch.newer != nil {
            Button(watch.installing ? watch.updateTitle : "Install and restart", action: watch.installUpdate)
                .buttonStyle(PillButton()).disabled(watch.installing)
        }
    }
}
