import AppKit

/// Finder shows «/» where the file itself has «:», and takes it the same way.
func shown(_ name: String) -> String { name.replacingOccurrences(of: ":", with: "/") }
private func typed(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: ":") }

/// The files of an NTFS partition: a list, what can be done with it, and the work that goes on now. Only this page may change anything there.
final class FilesPage: NSObject {
    enum Panel {
        case none
        case name(Thing?)  // for a new folder or, with a thing, instead of its name
        case remove([Thing], Int?)
        case told(String, String, [Obstacle], Int)
    }
    let disk: Disk, partition: Partition
    private(set) var files: OpenFiles
    unowned let browser: Browser
    private(set) var way = [DiskPlace.root], look = OpenFiles.Look(things: [], whole: true, free: 0, onlyRead: nil)
    private(set) var carrier: Carrier?  // while the work goes on
    let table = FilesTable()
    private var panel = Panel.none, waiting: [(Errand, String, (Error?) -> Void)] = []
    let promises = OperationQueue()
    var folder: Thing { way.last! }

    init(_ d: Disk, _ p: Partition, _ f: OpenFiles, _ b: Browser) {
        (disk, partition, files, browser) = (d, p, f, b)
        super.init()
        promises.maxConcurrentOperationCount = 1
        for (id, title, width) in [("name", L("Name"), 260.0), ("changed", L("Changed"), 90), ("size", L("Size"), 80)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.resizingMask = id == "name" ? .autoresizingMask : []
            if id == "size" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.style = .fullWidth
        table.setAccessibilityLabel(L("Files"))
        (table.dataSource, table.delegate, table.target) = (self, self, self)
        table.doubleAction = #selector(entered)
        table.enter = { [unowned self] in entered() }
        table.remove = { [unowned self] in askToRemove() }
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
    }

    // MARK: The list

    /// Reads a folder and shows it. Until then the page stays as it is: whatever is pressed is about the folder that is seen.
    func read(_ p: Panel = .none, select: [String] = [], way new: [Thing]? = nil) {
        reading += 1
        if case .told = p { panel = p }  // it is not lost, whatever comes before the list
        let (mine, new) = (reading, new ?? way)
        files.look(new.last!) { [self] answer in
            guard browser.filesPage === self, carrier == nil, mine == reading else { return }
            // An event about the disk may have come in the middle of the work.
            guard browser.disks.contains(where: { $0.id == disk.id }) else { return browser.forgetFiles() }
            switch answer {
            case .success(let l):
                (way, look, files.onlyRead) = (new, l, l.onlyRead)  // it may have been in another computer
                look.things.sort { shown($0.name).localizedStandardCompare(shown($1.name)) == .orderedAscending }
                show(p, select: select)
            case .failure:
                if new.count > 1 { return read(p, way: new.dropLast()) }  // the folder is not there any more
                (way, look) = (new, .init(things: [], whole: false, free: nil, onlyRead: files.onlyRead))
                show(p)
            }
        }
    }
    private var reading = 0
    func stopReading() { reading += 1 }
    /// What has gone wrong and has not been closed by the person yet.
    var told: (title: String, note: String, left: [Obstacle], count: Int)? {
        if case .told(let title, let note, let left, let count) = panel { (title, note, left, count) } else { nil }
    }
    /// With the words about the last piece of work: nobody has read them yet.
    func readAgain() { if case .told = panel { read(panel) } else { read() } }

    func go(into t: Thing) {
        guard t.isFolder, t.why == nil else { return }
        read(way: way + [t])
    }
    func back() {
        guard way.count > 1 else { return }
        read(select: [folder.name], way: way.dropLast())
    }
    @objc private func entered() {
        guard table.selectedRowIndexes.count == 1 else { return }
        go(into: look.things[table.selectedRow])
    }
    private var selected: [Thing] { table.selectedRowIndexes.map { look.things[$0] } }

    func show(_ p: Panel = .none, select: [String] = []) {
        panel = p
        browser.turn(.files, browser.shown ?? disk)
        let done = button(L("Done")) { [unowned self] in browser.closeFiles() }
        // While something is asked, Return is not for leaving.
        let asks = if case .name = p { true } else if case .remove = p { true } else { false }
        if !asks { _ = browser.primary(done) }
        let title = row([label(L("Files on “\(partition.name)”"), 22, .bold), spacer(), done])
        let note = text(files.onlyRead == nil ? L("Drag files here from Finder, or from here to Finder. Until you are done, Finder does not show this partition.") : L("Drag files from here to Finder. Until you are done, Finder does not show this partition."), 12)
        let up = button(L("Back"), symbol: "chevron.left") { [unowned self] in back() }
        up.isEnabled = way.count > 1
        let path = label(([partition.name] + way.dropFirst().map { shown($0.name) }).joined(separator: " › "), 13, .medium)
        path.lineBreakMode = .byTruncatingHead
        var body: [NSView] = [title, note]
        if let why = files.onlyRead { body.append(warning(L("Files on this disk can only be copied from it"), words(why))) }
        if !look.whole {
            body.append(warning(L("Not all files are shown"), L("A part of this folder cannot be read, and nothing can be put here. Copy what you can to another place, then check the disk on a computer with Windows: This PC → Properties of the disk → Tools → Check.")))
        }
        if let box = panelBox(p) { body.append(box) }
        let new = button(L("New Folder")) { [unowned self] in show(.name(nil)) }
        for b in [up, new] { b.controlSize = .regular }
        body.append(row([up, path, spacer(), new]))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .lineBorder
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.setContentCompressionResistancePriority(.init(1), for: .vertical)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        body.append(scroll)
        body.append(actions(new))
        let count = look.things.isEmpty && look.whole ? L("Nothing here yet") : L("Objects: \(look.things.count)")
        body.append(text(count + (look.free.map { ", " + L("\(bytes($0)) available") } ?? ""), 12))
        table.reloadData()
        if files.onlyRead == nil { table.registerForDraggedTypes([.fileURL]) } else { table.unregisterDraggedTypes() }
        browser.fill(body)
        let names = Set(select)
        let rows = names.isEmpty ? [] : IndexSet(look.things.indices.filter { names.contains(look.things[$0].name) })
        table.selectRowIndexes(rows, byExtendingSelection: false)
        if let n = rows.first { table.scrollRowToVisible(n) }
        if case .name = p {} else { table.window?.makeFirstResponder(table) }
    }

    private var buttons: [(ActionButton, (Int) -> Bool)] = []
    private func actions(_ new: ActionButton) -> NSView {
        let may = files.onlyRead == nil && look.whole
        let free = if case .name = panel { false } else if case .remove = panel { false } else { true }
        let all: [(ActionButton, (Int) -> Bool)] = [
            (button(L("Add…"), symbol: "plus") { [unowned self] in choose(true) }, { _ in may }),
            (button(L("Copy to This Mac…")) { [unowned self] in choose(false) }, { $0 > 0 }),
            (button(L("Rename…")) { [unowned self] in selected.first.map { t in show(.name(t), select: [t.name]) } }, { may && $0 == 1 }),
            (button(L("Delete…")) { [unowned self] in askToRemove() }, { may && $0 > 0 }),
        ]
        for (b, _) in all { b.controlSize = .regular }
        buttons = (all + [(new, { _ in may })]).map { b, when in (b, { free && when($0) }) }
        selectionChanged()
        return row(all.map(\.0) + [spacer()], spacing: 8)
    }
    func selectionChanged() { for (b, when) in buttons { b.isEnabled = when(table.selectedRowIndexes.count) } }

    private func warning(_ title: String, _ note: String) -> NSView {
        box(
            [row([firstLine(symbol("exclamationmark.triangle.fill", 18, .systemOrange, width: 28)), column([label(title, 13, .semibold), text(note, 12)], spacing: 3)], .top)],
            fill: .systemOrange.withAlphaComponent(0.12))
    }
    private func firstLine(_ v: NSView) -> NSView { browser.firstLine(v) }

    private func words(_ why: NTFS.OnlyRead) -> String {
        switch why {
        case .notClosed: L("It was taken out of a computer without ejecting. Connect it to a computer with Windows, let it check the disk and eject it there.")
        case .asleep: L("Windows sleeps on it and will come back to what it remembers. Start that computer, choose Restart, not Shut Down, and take the disk out as soon as the screen goes dark.")
        case .damaged: L("The disk is damaged. Copy what you can from it, then check it on a computer with Windows: This PC → Properties of the disk → Tools → Check.")
        case .smallBlocks: L("It was formatted in an unusual way, and writing to it is not safe.")
        }
    }

    // MARK: Questions above the list

    private func panelBox(_ p: Panel) -> NSView? {
        switch p {
        case .none: return nil
        case .told(let title, let note, let some, let count):
            let ok = button(L("Close")) { [unowned self] in show() }
            guard !some.isEmpty else { return box([row([firstLine(symbol("exclamationmark.triangle.fill", 18, .systemOrange, width: 28)), column([label(title, 13, .semibold), text(note, 12)], spacing: 3), ok], .top)], fill: .systemOrange.withAlphaComponent(0.12)) }
            let more = button(L("Which ones?")) { [unowned self] in browser.showLeft(title, note, some, count) { [unowned self] in read() } }
            return box([row([firstLine(symbol("exclamationmark.triangle.fill", 18, .systemOrange, width: 28)), column([label(title, 13, .semibold), text(note, 12)], spacing: 3), more, ok], .top)], fill: .systemOrange.withAlphaComponent(0.12))
        case .name(let t):
            let field = NameField(string: t.map { shown($0.name) } ?? L("New folder"))
            let problem = text(" ", 12, .systemRed)
            field.delegate = field
            field.controlSize = .large
            field.font = .systemFont(ofSize: 13)
            field.setAccessibilityLabel(L("Name"))
            let go = button(t == nil ? L("Create") : L("Rename")) { [unowned self] in
                pressed?.isEnabled = false
                let name = typed(field.stringValue)
                if let t, name == t.name { return show(select: [t.name]) }
                start(t == nil ? .folder(name, folder) : .rename(t!, name, folder), "") { [unowned self] error in
                    switch error as? CarryTrouble {
                    case nil where error == nil: read(select: [name])
                    case .taken: show(panel); panelProblem?.stringValue = L("This name is taken"); panelField?.stringValue = shown(name)
                    case .badName: show(panel); panelProblem?.stringValue = L("Such a name is not possible"); panelField?.stringValue = shown(name)
                    default: ended(error, t == nil ? L("The folder has not been made") : L("The name has not been changed"), Carrier())
                    }
                }
            }
            field.changed = { problem.stringValue = " " }
            (panelField, panelProblem, pressed) = (field, problem, go)
            _ = browser.primary(go)
            let cancel = button(L("Cancel")) { [unowned self] in show(select: t.map { [$0.name] } ?? []) }
            cancel.keyEquivalent = "\u{1b}"
            DispatchQueue.main.async { [weak field, weak self] in
                guard let field, let window = field.window, self?.carrier == nil else { return }
                window.makeFirstResponder(field)
                // As in Finder: the ending of a file stays.
                let name = field.stringValue as NSString
                field.currentEditor()?.selectedRange = NSRange(location: 0, length: t?.isFolder == false ? (name.deletingPathExtension as NSString).length : name.length)
            }
            return box([column([label(t == nil ? L("Name of the new folder") : L("New name for “\(shown(t!.name))”"), 13, .semibold), row([field, cancel, go]), problem], spacing: 6)])
        case .remove(let all, let count):
            let title = all.count == 1 ? L("Delete “\(shown(all[0].name))”?") : L("Delete the selected objects, \(all.count) of them?")
            let what = count.map { L("Files in all: \($0).") } ?? L("Counting the files…")
            let go = button(L("Delete")) { [unowned self] in start(.remove(all, folder), L("Deleting from “\(partition.name)”")) { [unowned self] in ended($0, L("Not everything has been deleted"), last) } }
            go.hasDestructiveAction = true
            go.bezelColor = .systemRed
            go.isEnabled = count != nil
            let cancel = button(L("Cancel")) { [unowned self] in show(select: all.map(\.name)) }
            cancel.keyEquivalent = "\u{1b}"
            return box(
                [row([firstLine(symbol("trash.fill", 18, .systemRed, width: 28)), column([label(title, 13, .semibold), text(what + " " + L("This disk has no trash on a Mac: they cannot be recovered."), 12)], spacing: 3), cancel, go], .top)],
                fill: .systemRed.withAlphaComponent(0.1))
        }
    }
    private weak var panelField: NameField?, panelProblem: NSTextField?, pressed: ActionButton?

    private func askToRemove() {
        guard files.onlyRead == nil, look.whole, !selected.isEmpty, carrier == nil else { return }
        let all = selected
        show(.remove(all, nil), select: all.map(\.name))
        files.count(all) { [weak self] n in
            guard let self, case .remove(let now, nil) = panel, now == all, carrier == nil else { return }
            show(.remove(all, n), select: all.map(\.name))
        }
    }

    private func choose(_ adding: Bool) {
        let all = selected
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = adding
        p.allowsMultipleSelection = adding
        p.canCreateDirectories = !adding
        p.prompt = adding ? L("Add") : L("Copy Here")
        p.message = adding ? L("What to copy to “\(shown(folder.name.isEmpty ? partition.name : folder.name))”") : L("Where to copy the selected files")
        guard let window = table.window else { return }
        p.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let self else { return }
            adding ? put(p.urls.map(\.path)) : take(all, p.urls[0].path)
        }
    }

    // MARK: The work

    private var last = Carrier()

    func put(_ paths: [String], _ to: Thing? = nil) {
        start(.put(paths, to ?? folder), L("Copying to “\(partition.name)”")) { [unowned self] in ended($0, L("Not everything has been copied"), last) }
    }
    func take(_ all: [Thing], _ to: String, _ done: ((Error?) -> Void)? = nil) {
        // Finder may ask for the next file when the page has already said something about the last one.
        unread = done == nil ? nil : told
        start(.take(all, to), L("Copying to this Mac")) { [unowned self] in
            done?($0)
            ended($0, L("Not everything has been copied"), last)
        }
    }

    /// One after another: Finder asks for several files one by one, and for the person it is one piece of work.
    private func start(_ errand: Errand, _ title: String, _ same: Carrier? = nil, _ done: @escaping (Error?) -> Void) {
        guard carrier == nil else { return waiting.append((errand, title, done)) }
        let c = same ?? Carrier()
        (carrier, last) = (c, c)
        if title.isEmpty { browser.turn(.work, browser.shown ?? disk) } else if same == nil { showWork(title, c) }
        files.run(errand, c) { [self] error in
            carrier = nil
            let rest = waiting
            waiting = []
            if error == nil, leaving == nil, browser.filesPage === self, let next = rest.first {
                // The page stays as it is until the last of them.
                more = true
                done(nil)
                more = false
                waiting = Array(rest.dropFirst())
                return start(next.0, next.1, c, next.2)
            }
            // Whoever waits for the others is told that they will not come.
            more = true
            notBegun = rest.count
            rest.forEach { $0.2(error ?? KeepTrouble.stopped) }
            more = leaving != nil
            done(error)
            more = false
            if let leaving {
                self.leaving = nil
                leaving()
            }
        }
    }
    private var more = false
    private var unread: (title: String, note: String, left: [Obstacle], count: Int)?
    private var leaving: (() -> Void)?, slept = false, notBegun = 0

    /// Stops at once, whatever goes on, and then does this instead of showing the list.
    func stop(_ then: @escaping () -> Void) {
        guard let carrier else { return then() }
        leaving = then
        carrier.stop.ask()
    }
    /// The Mac falls asleep in a moment: what is whole stays, and the disk is closed before that.
    func fallAsleep() {
        slept = carrier != nil
        carrier?.stop.ask()
        files.sleep()
    }

    private func showWork(_ title: String, _ c: Carrier) {
        browser.turn(.work, browser.shown ?? disk)
        let bar = NSProgressIndicator()
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let name = label(" ", 13, .medium)
        let count = label(" ", 12, .regular, .secondaryLabelColor)
        keepSize(count)
        let stop = button(L("Stop")) { c.stop.ask() }
        stop.keyEquivalent = "\u{1b}"
        let place = column([], spacing: 0)
        question = place
        let removing = title == L("Deleting from “\(partition.name)”")
        var told = Date.distantPast
        c.moved = { p in
            // Every block of every file is too often for the window.
            guard p.files == p.all || Date().timeIntervalSince(told) > 0.1 else { return }
            told = Date()
            DispatchQueue.main.async {
                name.stringValue = shown(p.name)
                count.stringValue = p.allBytes > 0 ? L("Files: \(p.files) of \(p.all), \(bytes(p.bytes)) of \(bytes(p.allBytes))") : L("Files: \(p.files) of \(p.all)")
                bar.stopAnimation(nil)
                bar.isIndeterminate = false
                bar.maxValue = Double(max(1, removing ? Int64(p.all) : p.allBytes))
                bar.doubleValue = Double(removing ? Int64(p.files) : p.bytes)
            }
        }
        c.ask = { [weak self] q in
            let done = DispatchSemaphore(value: 0)
            var said = (Carrier.Answer.skip, false)
            DispatchQueue.main.async {
                guard let self, self.carrier != nil else {
                    done.signal()
                    return
                }
                self.showTaken(q, place) {
                    said = $0
                    done.signal()
                }
            }
            // Nobody answers any more when the work has been stopped.
            while done.wait(timeout: .now() + 0.1) == .timedOut { try c.stop.check() }
            return said
        }
        browser.show(
            [
                browser.heading(title, L("Do not disconnect the disk until the work is done.")),
                box([column([row([name, spacer(), count]), bar], spacing: 8)]), place,
            ], right: [stop])
    }
    private weak var question: NSStackView?
    private var answer: (((Carrier.Answer, Bool)) -> Void)?

    private func showTaken(_ q: Carrier.Question, _ place: NSStackView, _ done: @escaping ((Carrier.Answer, Bool)) -> Void) {
        let others = NSButton(checkboxWithTitle: L("The same for the others"), target: nil, action: nil)
        others.controlSize = .large
        func say(_ a: Carrier.Answer) { answer?((a, others.state == .on)) }
        answer = { [weak self] said in
            self?.answer = nil
            place.arrangedSubviews.forEach { $0.removeFromSuperview() }
            done(said)
        }
        let format = Date.FormatStyle(date: .numeric, time: .shortened, locale: locale)
        func about(_ t: Thing) -> String {
            t.isFolder ? L("a folder") : "\(Date(timeIntervalSince1970: Double(t.changed) / 1e9).formatted(format)), \(bytes(t.size))"
        }
        let toMac = q.old.at != ""
        let inside = shown((q.new.path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " › "))
        let replace = button(L("Replace")) { say(.replace) }
        replace.isEnabled = q.mayReplace
        let view = box(
            [
                column(
                    [
                        label(L("“\(shown(q.old.name))” is there already"), 13, .semibold),
                        text((inside.isEmpty ? "" : L("In the folder “\(inside)”.") + " ") + (toMac ? L("On this Mac: \(about(q.old)). On the disk: \(about(q.new)).") : L("On the disk: \(about(q.old)). On this Mac: \(about(q.new))."))),
                        row([replace, button(L("Skip")) { say(.skip) }, button(L("Keep Both")) { say(.both) }, others, spacer()], spacing: 8),
                    ], spacing: 9)
            ], fill: .systemOrange.withAlphaComponent(0.12))
        place.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: place.widthAnchor).isActive = true
    }

    /// Back to the list, with a word about what has gone wrong.
    private func ended(_ error: Error?, _ title: String, _ c: Carrier) {
        guard !more else { return }
        guard error as? CarryTrouble != .gone else { return browser.lostFiles(self, c) }
        let before = unread
        unread = nil
        func told(_ note: String) { read(.told(title, (before.map { $0.note + " " } ?? "") + note, (before?.left ?? []) + c.left, (before?.count ?? 0) + c.leftCount)) }
        func well() { if let before { read(.told(before.title, before.note, before.left, before.count)) } else { read() } }
        let done = (c.now.all > 0 ? " " + L("Files done: \(c.safe) of \(c.now.all).") : "") + (notBegun > 0 ? " " + L("Not begun: \(notBegun).") : "")
        let hasSlept = slept
        slept = false
        switch error {
        case nil: c.leftCount == 0 ? well() : told((c.removes ? L("Not deleted: \(c.leftCount).") : L("Files left out: \(c.leftCount).")) + done)
        case KeepTrouble.stopped as KeepTrouble where hasSlept:
            told(L("The Mac fell asleep, and the work was stopped so that the disk could be closed. Start it again.") + done)
        case KeepTrouble.stopped as KeepTrouble: c.safe == 0 && c.leftCount == 0 && notBegun == 0 ? well() : told(L("The work has been stopped.") + done)
        case CarryTrouble.noRoom(let n) as CarryTrouble: told((n.map { L("Not enough room: free up \(bytes($0)) more and start again.") } ?? L("There is no room left.")) + done)
        case CarryTrouble.damaged as CarryTrouble: told(L("The list of files in this folder is damaged, and nothing can be put there.") + done)
        case CarryTrouble.noPlace as CarryTrouble: told(L("The folder on this Mac is not there any more, or its disk has gone.") + done)
        case CarryTrouble.noPermission as CarryTrouble: told(L("macOS does not let the app write to this folder. Choose another one.") + done)
        default: told(L("The disk has refused it.") + done)
        }
    }
}
