import AppKit
import ServiceManagement
import SwiftUI

func showAlert(_ title: String, _ text: String = "") {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.runModal()
}

func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.addButton(withTitle: button)
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}

func askText(_ title: String, _ text: String, value: String = "", button: String) -> String? {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    let field = NSTextField(string: value)
    field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    alert.accessoryView = field
    alert.addButton(withTitle: button)
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let result = field.stringValue.trimmingCharacters(in: .whitespaces)
    return result.isEmpty ? nil : String(result.prefix(40))
}

final class Model: ObservableObject {
    @Published var profiles = [Profile]()
    @Published var usage = [String: Limits]()
    @Published var current: String?
    @Published var busy = false
    @Published var junk = [JunkItem]()
    @Published var chosen = Set<String>()
    @Published var scanning = false
    var pendingName: String?
    var seen: (id: String, since: Date)?
    var closePanel: () -> Void = {}
    var openCleanup: () -> Void = {}

    func reload() {
        guard !busy else { return }
        profiles = loadProfiles()
        current = currentAccount()
        registerCurrent()
        learnOrg()
        usage = limits(for: profiles)
    }

    private func store() {
        do { try saveProfiles(profiles) } catch { showAlert("Could not save the account list", "\(error)") }
    }

    private func registerCurrent() {
        guard let id = current, !profiles.contains(where: { $0.id == id }) else { return }
        profiles.append(Profile(id: id, name: pendingName ?? "Account \(profiles.filter { !$0.codeOnly }.count + 1)"))
        pendingName = nil
        store()
    }

    // Claude's limits file names organizations, not accounts. A sample written while
    // an account is logged in tells which organization belongs to it.
    private func learnOrg() {
        guard let id = current else { seen = nil; return }
        if seen?.id != id { seen = (id, Date()) }
        guard let since = seen?.since, let last = desktopSamples().last, last.limits.at > since,
              let index = profiles.firstIndex(where: { $0.id == id }), profiles[index].org != last.org,
              !profiles.contains(where: { $0.org == last.org }) else { return }
        profiles[index].org = last.org
        store()
    }

    func restartClaude(_ change: @escaping () throws -> Void) {
        closePanel()
        busy = true
        DispatchQueue.global().async {
            var failure: String?
            let quit = quitClaude()
            if quit {
                do { try change() } catch { failure = "\(error)\n\nYour previous login was kept." }
            } else {
                failure = "Claude did not quit. Nothing was changed."
            }
            DispatchQueue.main.async {
                self.busy = false
                if quit { launchClaude() }
                if failure != nil { self.pendingName = nil }
                self.reload()
                if let failure { showAlert("That did not work", failure) }
            }
        }
    }

    func select(_ profile: Profile) {
        closePanel()
        if profile.codeOnly { openCode(profile); return }
        if profile.id == current { launchClaude(); return }
        restartClaude { try switchLogin(to: profile.id) }
    }

    func openCode(_ profile: Profile) {
        closePanel()
        do {
            var p = profile
            if p.codeDir == nil {
                p.codeDir = try newCodeDir(p.name).path
                if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p }
                try saveProfiles(profiles)
            }
            try openClaudeCode(p)
        } catch { showAlert("Could not open Claude Code", "\(error)") }
    }

    func addDesktop() {
        closePanel()
        guard let name = askText("Add a Claude account", "Claude will restart on the login screen. Running Code sessions will stop.", button: "Continue") else { return }
        pendingName = name
        restartClaude { try clearLogin() }
    }

    func addCode() {
        closePanel()
        guard let name = askText("Add a Claude Code profile", "It gets its own folder, login and settings.", button: "Add") else { return }
        do {
            profiles.append(Profile(id: "code-" + UUID().uuidString.lowercased(), name: name, codeDir: try newCodeDir(name).path))
            store()
        } catch { showAlert("Could not create the profile", "\(error)") }
    }

    func rename(_ profile: Profile) {
        closePanel()
        guard let name = askText("Rename", "", value: profile.name, button: "Save"),
              let i = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[i].name = name
        store()
    }

    func remove(_ profile: Profile) {
        closePanel()
        guard profile.id != current, confirm("Remove “\(profile.name)”?",
            "The saved login is deleted from this Mac and cannot be recovered. Claude Code folders are kept.", "Remove") else { return }
        if !profile.codeOnly { try? fm.removeItem(at: loginDir(profile.id)) }
        profiles.removeAll { $0.id == profile.id }
        store()
    }

    func importAll() {
        closePanel()
        let found = importCandidates(profiles)
        if found.isEmpty { showAlert("Nothing to import", "No new profiles from Multi Claude, Claude-* folders or the claude-switch CLI."); return }
        let list = found.map { "• \($0.name)" + ($0.desktop != nil ? "  Desktop" : "") + ($0.code != nil ? "  Code" : "") }.joined(separator: "\n")
        guard confirm("Import \(found.count) profile(s)?", list + "\n\nClose the other app first. The originals are not changed.", "Import") else { return }
        var failed = [String]()
        for item in found { do { try importProfile(item) } catch { failed.append("\(item.name): \(error)") } }
        reload()
        if !failed.isEmpty { showAlert("Some profiles were skipped", failed.joined(separator: "\n")) }
    }

    func scan() {
        scanning = true
        chosen = []
        DispatchQueue.global().async {
            let found = findCaches() + findWorktrees() + findProcesses()
            DispatchQueue.main.async { self.junk = found; self.scanning = false }
        }
    }

    func cleanChosen() {
        let items = junk.filter { chosen.contains($0.id) }
        let needsRestart = items.contains { if case .cache = $0.junk { return true } else { return false } }
        guard confirm("Clean \(items.count) item(s)?", "Folders go to the Trash. Processes are asked to stop."
            + (needsRestart ? " Claude will restart." : ""), "Clean") else { return }
        scanning = true
        DispatchQueue.global().async {
            var failed = [String]()
            let quit = needsRestart ? quitClaude() : false
            for item in items { do { try clean(item) } catch { failed.append("\(item.title): \(error)") } }
            DispatchQueue.main.async {
                if quit { launchClaude() }
                if !failed.isEmpty { showAlert("Some items were skipped", failed.joined(separator: "\n")) }
                self.scan()
            }
        }
    }
}

func clock(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_GB")
    f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "EEE HH:mm"
    return f.string(from: date)
}

func age(_ date: Date) -> String {
    let m = max(0, Int(Date().timeIntervalSince(date) / 60))
    return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : m < 2880 ? "\(m / 60) h ago" : "\(m / 1440) days ago"
}

struct LimitBar: View {
    let label: String
    let value: Double?
    let reset: Date?
    var color: Color { (value ?? 0) >= 90 ? .red : (value ?? 0) >= 75 ? .orange : .accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label)
                Spacer()
                if let reset, reset > Date() { Text("resets \(clock(reset))") }
                Text(value.map { "\(Int($0.rounded()))%" } ?? "?").fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(Color.primary).frame(width: 38, alignment: .trailing)
            }
            .font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.65))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color).frame(width: g.size.width * min(max((value ?? 0) / 100, 0), 1))
                }
            }
            .frame(height: 5)
        }
    }
}

struct AccountCard: View {
    let profile: Profile
    @ObservedObject var model: Model
    @State private var hover = false
    var active: Bool { profile.id == model.current }

    var body: some View {
        let limit = model.usage[profile.id]
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle().fill(active ? Color.green : Color.secondary.opacity(0.35)).frame(width: 8, height: 8)
                Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                if active {
                    Text("ACTIVE").font(.system(size: 9, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color(red: 0.1, green: 0.5, blue: 0.25))).foregroundStyle(.white)
                } else {
                    Text(profile.codeOnly ? "Open" : "Switch").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor).opacity(hover ? 1 : 0)
                }
                Button { model.openCode(profile) } label: { Image(systemName: "terminal") }
                    .buttonStyle(.borderless).help("Open Claude Code as \(profile.name)")
            }
            LimitBar(label: "5-hour session", value: shownSession(limit), reset: limit?.sessionReset)
            LimitBar(label: "Week", value: shownWeek(limit), reset: limit?.weekReset)
            Text(limit.map { "Saved by Claude \(age($0.at))" } ?? "Claude has not saved limits yet")
                .font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.6))
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color.accentColor.opacity(0.1) : Color.primary.opacity(hover ? 0.08 : 0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { if !model.busy { model.select(profile) } }
        .accessibilityAddTraits(.isButton)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Open Claude Code") { model.openCode(profile) }
            Button("Rename…") { model.rename(profile) }
            Button("Remove…", role: .destructive) { model.remove(profile) }.disabled(active)
        }
        .disabled(model.busy)
    }
}

struct PanelView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ClaudeRotate").font(.system(size: 13, weight: .bold))
                Spacer()
                Label("100% local", systemImage: "lock.fill").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.65))
            }
            if model.busy { HStack { ProgressView().controlSize(.small); Text("Switching…").font(.system(size: 12)) } }
            if model.profiles.isEmpty { Text("Log in to Claude. Your account will show up here.").font(.system(size: 12)) }
            if model.profiles.count > 4 {
                ScrollView { cards }.frame(height: 480)
            } else { cards }
            Divider()
            HStack {
                Menu("Add") {
                    Button("Claude account…") { model.addDesktop() }
                    Button("Claude Code profile…") { model.addCode() }
                    Button("Import profiles…") { model.importAll() }
                }
                .menuStyle(.borderlessButton).fixedSize().disabled(model.busy)
                Button("Clean up…") { model.closePanel(); model.openCleanup() }.buttonStyle(.borderless).disabled(model.busy)
                Spacer()
                Menu {
                    Button(SMAppService.mainApp.status == .enabled ? "✓ Open at login" : "Open at login") {
                        do {
                            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
                        } catch { showAlert("Could not change this", "\(error.localizedDescription)") }
                    }
                    Button("Quit ClaudeRotate") { NSApp.terminate(nil) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            .font(.system(size: 12, weight: .medium))
        }
        .padding(14)
        .frame(width: 320)
    }

    var cards: some View { VStack(spacing: 10) { ForEach(model.profiles, id: \.id) { AccountCard(profile: $0, model: model) } } }
}

struct CleanupView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing is selected for you. Folders go to the Trash, so you can put them back.").font(.system(size: 12))
            if model.scanning { ProgressView("Looking…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if model.junk.isEmpty { Text("All clean.").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                List(model.junk) { item in
                    Toggle(isOn: Binding(get: { model.chosen.contains(item.id) },
                                         set: { if $0 { model.chosen.insert(item.id) } else { model.chosen.remove(item.id) } })) {
                        HStack {
                            VStack(alignment: .leading) { Text(item.title); Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer()
                            if item.bytes > 0 { Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)).monospacedDigit() }
                        }
                    }
                }
            }
            HStack {
                Button("Scan again") { model.scan() }
                Spacer()
                Button("Clean \(model.chosen.count) selected") { model.cleanChosen() }.disabled(model.chosen.isEmpty || model.scanning)
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
    }
}
