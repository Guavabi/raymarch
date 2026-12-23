import AppKit
import RaymarchCore
import SMC

/// Fan speeds through the SMC. Reading needs nothing; setting needs root, so it goes through
/// raymarch-fan, installed setuid root at `helperPath` with one administrator prompt.
@MainActor
final class FansExtension: LauncherExtension {
    static let id = "fans"
    private static let listName = "fans"
    static let helperPath = "/Library/PrivilegedHelperTools/dev.raymarch.fan"
    private let host: ExtensionHost
    private var enabled = false
    private var refresh = 2.0
    private var resetOnQuit = true
    private var levels = Fans.defaultLevels
    private var showing = false
    private var watching: Task<Void, Never>?
    private lazy var smc: SMC? = try? SMC()
    private var fans: [SMCFans.Fan] = []
    private var helper = Helper.missing
    /// What a change in progress is doing, e.g. "Setting fans to 3,000 rpm…".
    private var working: String?
    private var problem: String?
    /// A speed was set since launch, so quitting gives the fans back to macOS.
    private var setSpeed = false

    private enum Helper { case ready, missing, outdated }

    init(host: ExtensionHost) {
        self.host = host
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quitting() }
        }
    }

    func apply(_ s: ExtensionSettings) throws {
        refresh = max(0.5, try s.double("refresh"))
        resetOnQuit = try s.bool("reset_on_quit")
        levels = try Fans.Level.names.map { name in
            let p = try s.double(name)
            guard (0...100).contains(p) else { throw ConfigError("'extensions.fans.\(name)' must be 0 to 100") }
            return Fans.Level(name: name, percent: p)
        }
        enabled = true
    }

    func disable() {
        enabled = false
        stopWatching()
    }

    func panelDidClose() { stopWatching() }

    var commands: [Command] {
        [
            Command(id: "control", keepsOpen: true) { [unowned self] in open() },
            Command(id: "auto") { [unowned self] in change(.automatic, index: nil, fromRoot: true) },
            Command(id: "max") { [unowned self] in change(.maximum, index: nil, fromRoot: true) },
        ] + levels.map { level in
            Command(id: level.name) { [unowned self] in change(.level(level), index: nil, fromRoot: true) }
        }
    }

    private func open(_ query: String = "") {
        problem = nil
        read()
        host.present(listMode, query)
        if !showing { watch() }
    }

    // MARK: Reading

    private func read() {
        fans = smc.map(SMCFans.read) ?? []
        helper = Self.helperState()
    }

    private func watch() {
        showing = true
        watching?.cancel()
        watching = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(self.refresh * 1_000_000_000))
                guard !Task.isCancelled, self.showing else { return }
                self.fans = self.smc.map(SMCFans.read) ?? []
                self.host.refresh(Self.listName)
            }
        }
    }

    private func stopWatching() {
        showing = false
        watching?.cancel()
        watching = nil
    }

    /// The helper in the app, next to raymarch.
    private static var bundledHelper: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("raymarch-fan")
    }

    private static func helperState() -> Helper {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: helperPath),
              (attrs[.ownerAccountID] as? NSNumber)?.intValue == 0,
              let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue, mode & 0o4000 != 0
        else { return .missing }
        guard let bundled = bundledHelper, let ours = try? Data(contentsOf: bundled) else { return .ready }
        return (try? Data(contentsOf: URL(fileURLWithPath: helperPath))) == ours ? .ready : .outdated
    }

    // MARK: The list

    private var listMode: PanelMode {
        PanelMode(name: Self.listName, placeholder: "type a speed: low, medium, high, max, auto, 3000, 60%") { [unowned self] query in
            PanelResults(rows(for: query))
        } onClose: { [unowned self] in
            stopWatching()
            host.root("")
        }
    }

    private func rows(for query: String) -> [PanelItem] {
        guard enabled else { return [message("Fan control is disabled", symbol: "xmark.circle")] }
        var rows: [PanelItem] = []
        if let working { rows.append(message(working, busy: true)) }
        if let problem { rows.append(message(problem, symbol: "xmark.octagon")) }
        if smc == nil || fans.isEmpty {
            rows.append(message(smc == nil ? "Could not read the SMC" : "This Mac reports no fans", symbol: "fan.slash"))
            return rows
        }
        if helper != .ready {
            let title = helper == .missing ? "Install the fan helper to set speeds" : "Update the fan helper"
            rows.append(PanelItem(title: title, symbol: "lock.shield",
                                  kind: ItemKind(label: "Asks for an administrator password", standalone: true),
                                  keepsOpen: true) { [unowned self] in install(query) })
        }
        let typed = Fans.parse(query, levels: levels)
        if let typed {
            rows.append(targetRow(typed))
        }
        for fan in fans {
            let name = fans.count == 1 ? "Fan" : "Fan \(fan.index + 1)"
            let label = Fans.label(actual: fan.actual, target: fan.target, manual: fan.manual)
                + " · \(Fans.speed(fan.minimum))–\(Fans.speed(fan.maximum))"
            rows.append(PanelItem(title: typed.map { Fans.title($0, fans: 1).replacingOccurrences(of: "the fan", with: name.lowercased()) } ?? name,
                                  symbol: fan.manual ? "fan.fill" : "fan",
                                  kind: ItemKind(label: label, standalone: true), keepsOpen: true) { [unowned self] in
                if let typed { change(typed, index: fan.index) }
            })
        }
        if typed == nil {
            let fixed: [Fans.Target] = [.automatic] + levels.map { .level($0) } + [.maximum]
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            rows += fixed.map(targetRow).filter { q.isEmpty || $0.title.lowercased().contains(q) }
        }
        return rows
    }

    private func targetRow(_ target: Fans.Target) -> PanelItem {
        let symbol: String
        switch target {
        case .automatic: symbol = host.symbol(Self.qualified("auto"), "fan.badge.automatic")
        case .maximum: symbol = host.symbol(Self.qualified("max"), "wind")
        case .level(let l):
            let needle = ["low": "33", "medium": "50", "high": "67"][l.name] ?? "50"
            symbol = host.symbol(Self.qualified(l.name), "gauge.with.dots.needle.\(needle)percent")
        default: symbol = "gauge.with.dots.needle.67percent"
        }
        return PanelItem(title: Fans.title(target, fans: fans.count), symbol: symbol, keepsOpen: true) { [unowned self] in
            change(target, index: nil)
        }
    }

    private func message(_ title: String, symbol: String? = nil, busy: Bool = false) -> PanelItem {
        PanelItem(title: title, symbol: symbol, keepsOpen: true, busy: busy) {}
    }

    // MARK: Changing

    private func change(_ target: Fans.Target, index: Int?, fromRoot: Bool = false) {
        guard enabled, working == nil else { return }
        if smc == nil || fans.isEmpty { read() }
        helper = Self.helperState()
        if helper != .ready {
            // From a hotkey or the root search: show the list, which offers to install the helper.
            if fromRoot { open() }
            return
        }
        var args: [String]
        if let rpm = rpm(for: target, index: index) {
            args = ["set", String(Int(rpm.rounded()))]
            if let index { args.append(String(index)) }
        } else {
            args = ["auto"]
        }
        working = target == .automatic ? "Giving the fans back to macOS…" : "\(Fans.title(target, fans: index == nil ? fans.count : 1))…"
        problem = nil
        host.refresh(Self.listName)
        Task {
            let reply = await Subprocess.run(Self.helperPath, args, errors: true)
            working = nil
            if reply.ok {
                setSpeed = target != .automatic
            } else {
                let text = String(decoding: reply.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                problem = text.isEmpty ? "Could not set the fans" : text.replacingOccurrences(of: "raymarch-fan: ", with: "")
                NSLog("raymarch: fans %@ failed: %@", args.joined(separator: " "), text)
            }
            fans = smc.map(SMCFans.read) ?? []
            host.refresh(Self.listName)
        }
    }

    /// The speed for the helper: a percentage becomes rpm of the (first chosen) fan's range, since the
    /// helper takes one speed for every fan and clamps it to each one's range.
    private func rpm(for target: Fans.Target, index: Int?) -> Double? {
        guard let fan = fans.first(where: { index == nil || $0.index == index }) else {
            if case .rpm(let r) = target { return r }
            return target == .maximum ? 20_000 : nil
        }
        return Fans.rpm(target, minimum: fan.minimum, maximum: fan.maximum)
    }

    private func install(_ query: String) {
        guard working == nil, let source = Self.bundledHelper, FileManager.default.fileExists(atPath: source.path) else {
            problem = "The fan helper is missing from Raymarch.app"
            host.refresh(Self.listName)
            return
        }
        working = "Installing the fan helper…"
        problem = nil
        host.refresh(Self.listName)
        let script = """
        on run argv
            do shell script "/bin/mkdir -p /Library/PrivilegedHelperTools && /usr/bin/install -o root -g wheel -m 4755 " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) with administrator privileges
        end run
        """
        Task {
            let reply = await Subprocess.run("/usr/bin/osascript", ["-e", script, source.path, Self.helperPath], errors: true)
            working = nil
            helper = Self.helperState()
            if !reply.ok || helper != .ready {
                let text = String(decoding: reply.data, as: UTF8.self)
                problem = text.contains("-128") ? "The fan helper was not installed" : "Could not install the fan helper"
            }
            host.refresh(Self.listName)
        }
    }

    /// Quitting after a speed was set: give the fans back, so they never stay pinned without Raymarch.
    private func quitting() {
        guard enabled, setSpeed, resetOnQuit, Self.helperState() != .missing else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.helperPath)
        p.arguments = ["auto"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }
}
