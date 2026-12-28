import AppKit

/// The real window, a real NTFS image and the real Finder, with the mouse: only for a Mac where nobody sits. Finder has to show `there`
/// and `mine` side by side; `drop` is an empty place in the window of `there`.
func checkDragging(_ folder: String, _ there: String, _ mine: String, _ drop: CGPoint) -> Never {
    guard ProcessInfo.processInfo.environment["CI"] != nil else {
        print("It takes the mouse: only on a Mac of GitHub")
        exit(64)
    }
    let i = Image(folder, "300m")
    try! performInChecks(.erase(.windows, "MOVIES"), i.disk, tools: ownTools, images: true)
    let ours = { readDisks().filter { $0.id == i.id && $0.image } }
    var work = sampleWork()
    work.files = { d, p, done in
        DispatchQueue.global().async {
            for bsd in d.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
            let shelf = Result { try Shelf(d, p, ownTools, images: true) }
            DispatchQueue.main.async { done(shelf.map { OpenFiles($0, ours) }, ours()) }
        }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let (window, browser) = makeWindow(NSWindow.self, ours(), work)
    window.setFrameTopLeftPoint(NSPoint(x: 10, y: NSScreen.screens[0].frame.maxY - 40))
    window.makeKeyAndOrderFront(nil)
    app.activate()
    DispatchQueue.global().async {
        let hand = Hand()
        func main<T>(_ act: () -> T) -> T { DispatchQueue.main.sync(execute: act) }
        func until(_ good: () -> Bool) -> Bool { (0..<300).contains { _ in main(good) || usleep(100_000) != 0 } }
        func quiet() -> Bool { until { browser.filesPage?.carrier == nil && !browser.busy } }
        func names() -> [String] { main { browser.filesPage?.look.things.map(\.name).sorted() ?? [] } }
        func row(_ name: String) -> CGPoint {
            main {
                let page = browser.filesPage!, n = page.look.things.firstIndex { $0.name == name }!
                let r = window.convertToScreen(page.table.convert(page.table.rect(ofRow: n), to: nil))
                return CGPoint(x: r.minX + 80, y: NSScreen.screens[0].frame.maxY - r.midY)
            }
        }
        func empty() -> CGPoint {
            main {
                let t = browser.filesPage!.table.enclosingScrollView!
                let r = window.convertToScreen(t.convert(t.bounds, to: nil))
                return CGPoint(x: r.midX, y: NSScreen.screens[0].frame.maxY - r.minY - 20)
            }
        }
        func inFinder(_ folder: String) -> [String] { ((try? list(folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        check("the hand may move the mouse", AXIsProcessTrusted())
        main { browser.openFiles(i.disk, i.disk.partitions[0]) }
        check("the page is open", until { browser.filesPage != nil && !browser.busy })
        for name in ["Photo й.jpg", "Folder"] {
            guard let from = placeInFinder(name) else {
                check("Finder shows \(name)", false)
                continue
            }
            hand.drag(from, empty())
            sleep(1)
            _ = quiet()
        }
        picture(folder + "/1-from-Finder")
        check("from Finder: a file and a folder", names() == ["Folder", "Photo й.jpg"], "\(names())")
        hand.drag(row("Photo й.jpg"), drop)
        sleep(2)
        _ = quiet()
        check("to Finder: a file", inFinder(there) == ["Photo й.jpg"], "\(inFinder(there))")
        hand.drag(row("Photo й.jpg"), drop)
        sleep(2)
        _ = quiet()
        check("the same once more: Finder gives it another name", inFinder(there).count == 2, "\(inFinder(there))")
        main { browser.filesPage!.table.selectAll(nil) }
        hand.drag(row("Folder"), drop)
        sleep(3)
        _ = quiet()
        picture(folder + "/2-to-Finder")
        check("two at once, a folder among them, as one piece of work", inFinder(there).count == 4 && inFinder(there + "/Folder") == ["1.txt", "2.txt"], "\(inFinder(there))")
        // Into a folder on the page.
        if let from = placeInFinder("Photo й.jpg", 1) ?? placeInFinder("Photo й.jpg") { hand.drag(from, row("Folder")) }
        sleep(1)
        _ = quiet()
        let inside = main { browser.filesPage?.look.things.first { $0.name == "Folder" } }
        main { inside.map { browser.filesPage!.go(into: $0) } }
        sleep(1)
        check("dropped on a folder it goes into it", names().contains { $0.hasPrefix("Photo") }, "\(names())")
        // Finder shows «:» as «/», and in a name it is given «/» must not become a folder.
        let time = folder + "/Time 12:30.txt"
        FileManager.default.createFile(atPath: time, contents: Data("half past twelve".utf8))
        main { browser.filesPage!.put([time]) }
        sleep(1)
        _ = quiet()
        hand.drag(row("Time 12:30.txt"), drop)
        sleep(2)
        _ = quiet()
        check("a name with «:» to Finder", FileManager.default.contents(atPath: there + "/Time 12:30.txt") == Data("half past twelve".utf8), "\(inFinder(there)) \(main { browser.filesPage?.told?.note ?? "" })")
        picture(folder + "/3-in-a-folder")
        main { browser.closeFiles() }
        check("done: macOS has the partition again", until { browser.filesPage == nil } && rootOf(i) != "/nowhere")
        print(red == 0 ? "all passed" : "failed: \(red)")
        exit(red == 0 ? 0 : 1)
    }
    app.run()
    exit(1)
}
private func list(_ folder: String) throws -> [String] { try names(in: folder) }

private final class Hand {
    private var at = CGPoint(x: 5, y: 5)
    private func post(_ t: CGEventType) { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap) }
    private func go(_ to: CGPoint, _ t: CGEventType) {
        let from = at
        for n in 1...40 {
            at = CGPoint(x: from.x + (to.x - from.x) * CGFloat(n) / 40, y: from.y + (to.y - from.y) * CGFloat(n) / 40)
            post(t)
            usleep(12_000)
        }
    }
    func drag(_ from: CGPoint, _ to: CGPoint) {
        go(from, .mouseMoved)
        post(.leftMouseDown)
        usleep(300_000)
        go(to, .leftMouseDragged)
        usleep(700_000)
        post(.leftMouseDragged)
        post(.leftMouseUp)
    }
}

/// Where Finder shows this name; `n`: which of them.
private func placeInFinder(_ name: String, _ n: Int = 0) -> CGPoint? {
    func value(_ e: AXUIElement, _ key: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier else { return nil }
    var left = (value(AXUIElementCreateApplication(pid), "AXWindows") as? [AXUIElement]) ?? []
    var (seen, found) = (0, [CGPoint]())
    while !left.isEmpty, seen < 6000 {
        let e = left.removeFirst()
        seen += 1
        let words = ["AXValue", "AXTitle", "AXFilename", "AXDescription"].compactMap { value(e, $0) as? String }
        if (value(e, "AXRole") as? String) != "AXWindow", words.contains(where: { $0.precomposedStringWithCanonicalMapping == name }), let p = value(e, "AXPosition"), let s = value(e, "AXSize") {
            var (point, size) = (CGPoint.zero, CGSize.zero)
            AXValueGetValue(p as! AXValue, .cgPoint, &point)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            let at = CGPoint(x: point.x + min(size.width / 2, 30), y: point.y + size.height / 2)
            if size.width > 0, size.height < 60, !found.contains(where: { abs($0.y - at.y) < 5 }) { found.append(at) }
        }
        left += (value(e, "AXChildren") as? [AXUIElement]) ?? []
    }
    return found.indices.contains(n) ? found[n] : nil
}

private func picture(_ name: String) { run("/usr/sbin/screencapture", "-x", name + ".png") }
