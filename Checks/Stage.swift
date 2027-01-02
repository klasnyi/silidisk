import AppKit

/// Never in front of the person, but draws itself as the window in front: coloured buttons, blue selection.
final class SnapshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc func hasKeyAppearance() -> Bool { true }
    @objc func _hasActiveAppearance() -> Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    private(set) var isCalled = false  // to the front
    override func makeKeyAndOrderFront(_: Any?) { isCalled = true }
}

/// One run of the window outside the screen: presses its real buttons, reads its texts and takes pictures.
struct Stage {
    let folder: String, window: SnapshotWindow, browser: Browser
    var frame: NSView { window.contentView!.superview! }

    init(_ folder: String = "", _ disks: [Disk] = sampleDisks, _ work: Work = sampleWork(), dark: Bool = false) {
        self.folder = folder
        (window, browser) = makeWindow(SnapshotWindow.self, disks, work)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.layoutIfNeeded()
    }

    func wait(_ seconds: Double) {
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date() + seconds)
    }
    /// Chooses a partition or a free place of the disk by a click on its piece.
    func choose(_ name: String) {
        guard let b = all(PieceButton.self).first(where: { $0.accessibilityLabel()!.hasPrefix(name + ", ") }) else { fatalError("no piece: \(name)") }
        b.fire()
        wait(0.1)
    }
    /// The same by its number among the partitions; the only one is chosen already.
    func choose(_ n: Int) {
        let d = browser.shown!, i = d.pieces.firstIndex { $0.partition?.start == d.partitions[n].start }!
        if d.pieces.count > 1 {
            all(PieceButton.self)[i].fire()
            wait(0.1)
        }
    }
    func press(_ title: String, of n: Int) {
        choose(n)
        press(title)
    }
    func wait(for title: String, _ seconds: Double = 60) -> Bool {
        let end = Date() + seconds
        while Date() < end {
            wait(0.1)
            if texts.contains(title) { return true }
        }
        return false
    }
    func pick(_ name: String) {
        browser.showDisk(browser.disks.first { $0.name == name }!)
        wait(0.1)
    }

    func all<T: NSView>(_ type: T.Type, in v: NSView? = nil) -> [T] {
        let v = v ?? browser.view
        return v.isHidden ? [] : (v as? T).map { [$0] } ?? v.subviews.flatMap { all(type, in: $0) }
    }
    /// The page on the right, without the list of disks.
    var texts: [String] { all(NSTextField.self, in: browser.splitViewItems[1].viewController.view).map(\.stringValue) }
    /// What is in the menus of the page: for the person that is offered as well as any button.
    var menus: [ActionItem] { all(MoreButton.self).flatMap(\.items) }
    func count(_ title: String) -> Int { all(ActionButton.self).filter { $0.title == title }.count + menus.filter { $0.title == title }.count }
    func find(_ title: String) -> ActionButton? { all(ActionButton.self).first { $0.title == title || $0.accessibilityLabel() == title } }
    /// `n`: which of the buttons with this title, from the top.
    func press(_ title: String, _ n: Int = 0) {
        let all = all(ActionButton.self).filter { $0.title == title || $0.accessibilityLabel() == title }
        if all.isEmpty, n == 0, let item = menus.first(where: { $0.title == title }) {
            item.fire()
            return wait(0.1)
        }
        guard all.indices.contains(n), all[n].isEnabled else { fatalError("no button to press: \(title)") }
        let b = all[n]
        b.performClick(nil)
        wait(0.1)
    }
    /// The password of a locked disk, hidden or shown.
    func write(_ secret: String) {
        let f: NSTextField = all(SecretField.self).first ?? all(NameField.self)[0]
        f.stringValue = secret
        f.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: f))
        wait(0.1)
    }
    func type(_ name: String, _ n: Int = 0) {
        let f = all(NameField.self)[n]
        f.stringValue = name
        f.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: f))
        wait(0.1)
    }

    func shot(_ name: String) {
        wait(0.4)
        precondition(frame.bounds.size == NSSize(width: 880, height: 640), "\(name): the page does not fit into the window")
        for t in all(NSTextField.self, in: frame)
        where t.cell!.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: t.lineBreakMode == .byWordWrapping ? t.bounds.width : 9999, height: 9999)
        ).height > t.bounds.height + 1
            || t.lineBreakMode != .byWordWrapping && !t.isEditable && t.intrinsicContentSize.width > t.bounds.width + 1
        {
            fatalError("\(name): the text is cut: \(t.stringValue)")
        }
        let image = picture(frame)
        let side = browser.sidebar.view
        let table = browser.sidebar.table
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            // The sidebar is glass, and glass is drawn only on a real screen. A plain system colour stands in for it and for the selection, the rest is drawn by the views themselves.
            let glass = side.convert(side.bounds, to: frame)
            NSColor.underPageBackgroundColor.setFill()
            glass.fill()
            NSColor.separatorColor.setFill()
            NSRect(x: glass.maxX - 0.5, y: 0, width: 0.5, height: glass.height).fill(using: .sourceOver)
            if table.selectedRow >= 0,
                let effect = table.rowView(atRow: table.selectedRow, makeIfNecessary: true)?.subviews.first(where: {
                    $0 is NSVisualEffectView
                })
            {
                effect.isHidden = true
                (window.firstResponder === table ? NSColor.controlAccentColor : .unemphasizedSelectedContentBackgroundColor).setFill()
                NSBezierPath(roundedRect: effect.convert(effect.bounds, to: frame), xRadius: 10, yRadius: 10).fill()
            }
            for v in [table] + [.closeButton, .miniaturizeButton, .zoomButton].map({ window.standardWindowButton($0)! }) {
                picture(v).draw(
                    in: v.convert(v.bounds, to: frame), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        print(name)
    }

    private func picture(_ v: NSView) -> NSBitmapImageRep {
        let b = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        b.size = v.bounds.size
        v.cacheDisplay(in: v.bounds, to: b)
        return b
    }
}
