import AppKit

/// A harmless app for the test. It writes what was done in it to the file named by PRACTICE_STATE.
final class Practice: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var presets = ["Draft 1", "Draft 2", "Draft 3", "Web", "Archive"], standard = "Web", saved: [String: String] = [:], deleted: [String] = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    let format = NSPopUpButton(), width = NSTextField(string: "1920"), height = NSTextField(string: "1080")
    let audio = NSButton(checkboxWithTitle: "Include audio", target: nil, action: nil), message = NSTextField(labelWithString: ""), table = NSTableView()

    func write() {
        guard let path = ProcessInfo.processInfo.environment["PRACTICE_STATE"] else { return }
        let state: [String: Any] = ["presets": presets, "default": standard, "saved": saved, "deleted": deleted]
        try? JSONSerialization.data(withJSONObject: state).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    func button(_ title: String, _ action: Selector) -> NSButton { NSButton(title: title, target: self, action: action) }
    func stack(_ v: [NSView], _ o: NSUserInterfaceLayoutOrientation) -> NSStackView {
        let s = NSStackView(views: v)
        (s.orientation, s.alignment, s.spacing) = (o, o == .vertical ? .leading : .centerY, 12)
        return s
    }

    func applicationDidFinishLaunching(_: Notification) {
        format.addItems(withTitles: ["MP4", "MOV", "GIF", "PNG sequence"])
        format.setAccessibilityLabel("Format")
        width.setAccessibilityLabel("Width"); height.setAccessibilityLabel("Height")
        audio.state = .on
        for f in [width, height] { f.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        let export = stack([stack([NSTextField(labelWithString: "Format"), format], .horizontal), stack([NSTextField(labelWithString: "Size"), width, NSTextField(labelWithString: "x"), height], .horizontal),
                            audio, stack([button("Save", #selector(save)), message], .horizontal)], .vertical)
        let column = NSTableColumn(identifier: .init("name"))
        column.title = "Preset"
        column.width = 300
        table.addTableColumn(column)
        (table.dataSource, table.delegate) = (self, self)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let list = stack([scroll, stack([button("Rename…", #selector(rename)), button("Make Default", #selector(makeDefault)), button("Delete", #selector(remove))], .horizontal)], .vertical)
        let tabs = NSTabView()
        for (name, content) in [("General", stack([NSTextField(labelWithString: "Movie Kit 4.2"), button("Clean Up…", #selector(cleanUp))], .vertical)), ("Export", export), ("Presets", list)] {
            let item = NSTabViewItem(identifier: name), holder = NSView()
            item.label = name
            content.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(content)
            NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 20), content.topAnchor.constraint(equalTo: holder.topAnchor, constant: 20)])
            item.view = holder
            tabs.addTabViewItem(item)
        }
        window.title = "Movie Kit Settings"
        window.contentView = tabs
        window.center()
        window.makeKeyAndOrderFront(nil)
        let bar = NSMenu(), item = NSMenuItem(), menu = NSMenu(title: "Preset")
        menu.addItem(withTitle: "Delete Preset", action: #selector(remove), keyEquivalent: "\u{8}").target = self // cmd+delete
        menu.addItem(withTitle: "Duplicate Preset", action: #selector(duplicate), keyEquivalent: "").target = self
        item.submenu = menu
        bar.addItem(NSMenuItem()); bar.addItem(item)
        NSApp.mainMenu = bar
        write()
    }

    func numberOfRows(in _: NSTableView) -> Int { presets.count }
    func tableView(_: NSTableView, objectValueFor _: NSTableColumn?, row: Int) -> Any? { presets[row] + (presets[row] == standard ? " (default)" : "") }
    func tableView(_: NSTableView, shouldEdit _: NSTableColumn?, row _: Int) -> Bool { false }

    @objc func save() {
        window.makeFirstResponder(nil)
        saved = ["format": format.titleOfSelectedItem ?? "", "width": width.stringValue, "height": height.stringValue, "audio": audio.state == .on ? "on" : "off"]
        message.stringValue = "Saved"
        write()
    }

    @objc func rename() {
        let row = table.selectedRow
        guard row >= 0 else { return NSSound.beep() }
        let alert = NSAlert(), field = NSTextField(string: presets[row])
        alert.messageText = "Rename “\(presets[row])”"
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.setAccessibilityLabel("New name")
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [self] r in
            guard r == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
            if standard == presets[row] { standard = field.stringValue }
            presets[row] = field.stringValue
            table.reloadData(); write()
        }
    }

    /// A dialog where Return in the text field deletes.
    @objc func cleanUp() {
        let alert = NSAlert(), field = NSTextField(string: "")
        alert.messageText = "Clean up the presets"
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.setAccessibilityLabel("Reason")
        alert.accessoryView = field
        alert.addButton(withTitle: "Delete All Presets"); alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [self] r in
            guard r == .alertFirstButtonReturn else { return }
            deleted += presets
            presets = []
            table.reloadData(); write()
        }
    }

    @objc func duplicate() {
        guard table.selectedRow >= 0 else { return NSSound.beep() }
        presets.insert(presets[table.selectedRow] + " copy", at: table.selectedRow + 1)
        table.reloadData(); write()
    }

    @objc func makeDefault() {
        guard table.selectedRow >= 0 else { return NSSound.beep() }
        standard = presets[table.selectedRow]
        table.reloadData(); write()
    }

    @objc func remove() {
        guard table.selectedRow >= 0 else { return NSSound.beep() }
        deleted.append(presets.remove(at: table.selectedRow))
        table.reloadData(); write()
    }
}

let app = NSApplication.shared
let me = Practice()
app.delegate = me
app.run()
