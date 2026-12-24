import AppKit

func makeWindow<W: NSWindow>(_ type: W.Type, _ disks: [Disk], _ work: Work) -> (W, Browser) {
    let w = W(
        contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    let browser = Browser(disks, work)
    w.title = "Silidisk"
    w.toolbar = NSToolbar(identifier: "main")
    w.toolbarStyle = .unifiedCompact
    w.titlebarAppearsTransparent = true
    w.isReleasedWhenClosed = false
    w.contentViewController = browser
    w.setContentSize(NSSize(width: 880, height: 640))
    w.contentMinSize = NSSize(width: 820, height: 620)
    w.makeFirstResponder(browser.sidebar.table)
    return (w, browser)
}

/// Without the Edit menu the name of a disk cannot be copied or pasted from the keyboard.
func makeMenu() -> NSMenu {
    let main = NSMenu()
    func add(_ title: String, _ items: [(String, Selector, String)]) {
        let menu = NSMenu(title: title)
        let item = NSMenuItem()
        item.submenu = menu
        main.addItem(item)
        for (t, action, key) in items { menu.addItem(withTitle: t, action: action, keyEquivalent: key) }
    }
    add(
        "Silidisk",
        [
            (L("About Silidisk"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            (L("Quit Silidisk"), #selector(NSApplication.terminate), "q"),
        ])
    add(
        L("Edit"),
        [
            (L("Cut"), #selector(NSText.cut), "x"), (L("Copy"), #selector(NSText.copy(_:)), "c"),
            (L("Paste"), #selector(NSText.paste), "v"), (L("Select All"), #selector(NSText.selectAll), "a"),
        ])
    return main
}
