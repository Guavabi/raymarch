import AppKit
import RaymarchCore

extension AppDelegate {
    // MARK: Modes

    /// `--clipboard` makes `--show` and `--snapshot` open clipboard history instead of apps, and
    /// `--pick-icon` the icon styles.
    var startMode: PanelMode {
        if CommandLine.arguments.contains("--pick-icon") { return raymarch.iconMode }
        // For looking at the views that ask a question in the launcher, and at raymarch:usage.
        if CommandLine.arguments.contains("--usage") { return raymarch.usageMode }
        if let i = CommandLine.arguments.firstIndex(of: "--uninstall") {
            let next = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : ""
            if next.hasSuffix(".app") { return uninstaller.reviewMode(forAppAt: next) }
        }
        if CommandLine.arguments.contains("--prompt") {
            return PanelPrompt(host: extensionHost).stepMode("Unlock the vault", "Raymarch keeps the vault's key in your keychain. This is asked once.",
                                                             [.secret("Master password")], "Unlock")
        }
        if CommandLine.arguments.contains("--prompt-file") {
            return PanelPrompt(host: extensionHost).fileMode("Choose the Passwords export", "In Passwords: File › Export All Passwords to File.",
                                                             types: ["csv"], button: "Import")
        }
        // Preview word lookups with --query.
        if CommandLine.arguments.contains("--synonyms") { return dictionary.synonymMode }
        if CommandLine.arguments.contains("--dictionary") { return dictionary.searchMode }
        if CommandLine.arguments.contains("--reverse") { return dictionary.reverseMode }
        if CommandLine.arguments.contains("--symbols"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.emoji) }
        if CommandLine.arguments.contains("--unicode"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.unicode) }
        return CommandLine.arguments.contains("--clipboard") ? clipboard.mode : appsMode
    }

    // MARK: Commands

    var commands: [Command] {
        let list = [
            Command(id: "pick_color", customTitle: "Pick Color") { [unowned self] in colorPicker.pick() },
            Command(id: "color_history", customTitle: "Color History") { [unowned self] in
                toggle(colorMode, named: "colors")
            },
            Command(id: "macos:sleep") { Power.sleep() },
            Command(id: "macos:restart") { Power.restart() },
            Command(id: "macos:shut_down") { Power.shutDown() },
            Command(id: "macos:empty_trash") { Trash.empty() },
            Command(id: "macos:caffeinate", keepsOpen: true,
                    stateSymbol: { Caffeinate.isOn ? "cup.and.heat.waves.fill" : nil },
                    stateTitle: { Caffeinate.isOn ? "macos:decaffeinate" : nil }) { [unowned self] in
                Caffeinate.toggle()
                if panel.isVisible { panel.updateResults() }
            },
            Command(id: "raymarch:dredge", keepsOpen: true, defaultSymbol: "tray.and.arrow.up") { [unowned self] in
                extensionHost.present(dredgeMode, "")
            },
            Command(id: "macos:procs", keepsOpen: true) { [unowned self] in
                processMonitor.open(.procs)
            },
            Command(id: "macos:ports", keepsOpen: true) { [unowned self] in
                processMonitor.open(.ports)
            },
        ]
        let scripts = (Array(config.scripts) + Array(luaScripts)).sorted { $0.key < $1.key }.map { scriptCommands.command($0.key, $0.value) }
        let groups = config.linkGroups.sorted { $0.key < $1.key }.map { id, group in
            Command(id: LinkGroup.commandID(id), keepsOpen: true, defaultSymbol: "link") { [unowned self] in
                showLinkGroup(id, group)
            }
        }
        return (list + activeExtensions.flatMap { $0.qualifiedCommands } + scripts + groups).filter { !config.disabledCommands.contains($0.id) }
    }

    /// Lists a link group's links; typing filters them by title or address, Enter opens one.
    func showLinkGroup(_ id: String, _ group: LinkGroup) {
        let links = group.links
        extensionHost.show(PanelMode(name: "link-group-" + id, placeholder: "\(LinkGroup.commandID(id)) links", search: { q in
            var shown = links
            if !q.trimmingCharacters(in: .whitespaces).isEmpty {
                shown = Fuzzy.rank(q, links, limit: .max, name: { "\($0.title) \(SavedLinks.name($0.url.absoluteString))" })
            }
            if shown.isEmpty {
                return PanelResults([PanelItem(title: links.isEmpty ? "No links in this group" : "No link matches",
                                               symbol: "link", keepsOpen: true) {}])
            }
            return PanelResults(count: shown.count) { i in
                let link = shown[i]
                return PanelItem(title: link.title, symbol: "link",
                                 kind: ItemKind(label: SavedLinks.name(link.url.absoluteString), standalone: true),
                                 restoresFocus: false) {
                    NSWorkspace.shared.open(link.url)
                }
            }
        }, onClose: extensionHost.backToRoot), "")
    }

    /// Adds a command to commands.disabled in the config file, then reloads. Returns a message for the footer.
    func disableCommand(_ id: String) -> String {
        if let error = editConfig({ text in
            let ids = config.disabledCommands.union([id]).sorted()
            text = ConfigWriter.set(text, table: "commands", key: "disabled",
                                       literal: "[" + ids.map(ConfigWriter.quote).joined(separator: ", ") + "]")
        }) { return error }
        return "Disabled \(id)"
    }
}
