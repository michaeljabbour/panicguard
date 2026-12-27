import AppKit
import TheGuardCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("sounds") private var sounds = true
    @AppStorage("volume") private var volume = 0.7
    @AppStorage("speak") private var speak = false
    @AppStorage("autoPause") private var autoPause = true
    @AppStorage("captureCheck") private var captureCheck = true
    @AppStorage("updates") private var updates = true
    @State private var answer: String?
    @AppStorage("privacy") private var privacy = "first"
    @AppStorage("agentsAct") private var agentsAct = false
    @State private var protected = Prefs.protected
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $login).onChange(of: login) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = nil }
                    catch { problem = "macOS didn't allow that. Try System Settings > General > Login Items."; login = SMAppService.mainApp.status == .enabled }
                }
                if let p = problem { Text(p).font(.callout).foregroundStyle(.red) }
                Toggle(isOn: $autoPause) { Text("Pause the biggest app in an emergency"); Text("When memory is almost gone. Its windows stay as they were, but calls and downloads may drop. If this is off, you're only told.") }
                Toggle(isOn: $captureCheck) { Text("Tell me if screen recording gets stuck"); Text("When macOS keeps recording for an app that has quit.") }
            }
            Section("Privacy") {
                Picker(selection: $privacy) {
                    Text("The first time each app does it").tag("first"); Text("Every time an AI app does it").tag("ai"); Text("Never").tag("never")
                } label: { Text("Tell me about camera, microphone and screen use"); Text("The menu always shows what's in use now.") }
            }
            Section("AI agents") {
                Toggle(isOn: $agentsAct) { Text("Let agents pause and resume without asking"); Text("When this is off, you approve each one. Agents can always see how your Mac is doing, and can never quit an app.") }
            }
            Section("Sound") {
                Toggle("Play sounds", isOn: $sounds)
                HStack { Text("Volume"); Slider(value: $volume, in: 0.1...1).accessibilityLabel("Volume") }.disabled(!sounds && !speak)
                HStack {
                    Text("Listen"); Spacer()
                    Button("Warning") { Sound.shared.play(.notice, force: true) }
                    Button("Emergency") { Sound.shared.play(.critical, force: true) }
                    Button("All Clear") { Sound.shared.play(.resolved, force: true) }
                }
                Toggle(isOn: $speak) { Text("Say emergencies out loud"); Text("Anyone nearby will hear the name of the app.") }
                    .onChange(of: speak) { _, on in if on { Sound.shared.say("Blender is paused. Your Mac was almost out of memory.", force: true) } }
            }
            Section {
                ForEach(protected, id: \.self) { n in
                    HStack { Text(n); Spacer(); Button("Remove") { protected.removeAll { $0 == n }; Prefs.protected = protected }.accessibilityLabel("Remove \(n)") }
                }
                Menu("Add an App") {
                    ForEach(running, id: \.self) { n in Button(n) { protected.append(n); Prefs.protected = protected } }
                }
            } header: { Text("Never pause") } footer: {
                Text("macOS, terminals, video calls and security tools are always left alone.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Version \(Watch.version)") {
                Toggle(isOn: $updates) { Text("Look for new versions"); Text("Asks GitHub once a day. It sends nothing about you, and never installs anything. This is the only time TheGuard uses the network.") }
                HStack {
                    Button("Check Now") { answer = "Checking…"; Task { switch await (NSApp.delegate as? AppDelegate).map({ _ in AppDelegate.watch })?.checkForUpdates() ?? .unknown { case .newer(let v): answer = "Version \(v) is available."; case .current: answer = "You have the latest."; case .unknown: answer = "Couldn't reach GitHub." } } }
                    if let answer { Text(answer).foregroundStyle(.secondary) }; Spacer(); Link("View on GitHub", destination: Updates.home)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in if protected != Prefs.protected { protected = Prefs.protected } }     // the menu can change it too
        .formStyle(.grouped).frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }
    private var running: [String] {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL.map { Processes.name($0.path + "/") } })
            .filter { !protected.contains($0) && !Processes.alwaysProtected.contains($0.lowercased()) }.sorted()
    }
}
