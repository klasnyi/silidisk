import AppKit

/// What the window asks the system to do; the answers come back on the main thread. The pictures put invented answers here.
struct Work {
    var open: (Partition, @escaping (Bool) -> Void) -> Void
    var eject: (Disk, @escaping (Trouble?, [Disk]) -> Void) -> Void
    var erase: (Disk, Purpose, String, @escaping (String) -> Void, @escaping (Trouble?, [Disk]) -> Void) -> Void
    var holders: (Disk, [pid_t]) -> [Holder]

    static let real = Work(
        open: { p, done in
            aside({ for v in p.volumes where p.mounts.isEmpty { try? runDiskutil(["mount", v]) { _ in } } }) { _, disks in
                let mounts = disks.flatMap(\.partitions).first { $0.bsd == p.bsd }?.mounts ?? []
                done(!mounts.isEmpty)
                mounts.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
            }
        }, eject: { d, done in aside({ try Silidisk.eject(d) }, done) },
        erase: { d, p, name, said, done in
            aside({ try Silidisk.erase(d, for: p, name: name) { s in DispatchQueue.main.async { said(s) } } }, done)
        },
        holders: Silidisk.holders)

    private static func aside(_ work: @escaping () throws -> Void, _ done: @escaping (Trouble?, [Disk]) -> Void) {
        let awake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Working with a disk")
        DispatchQueue.global(qos: .userInitiated).async {
            defer { ProcessInfo.processInfo.endActivity(awake) }
            var trouble: Trouble?
            do { try work() } catch { trouble = error as? Trouble ?? .failed(nil) }
            let disks = realDisks()
            DispatchQueue.main.async { done(trouble, disks) }
        }
    }
}

/// The only window: disks on the left, one page on the right.
final class Browser: NSSplitViewController {
    private enum Page { case empty, disk, choice, consent, work, result }
    private enum Notice {
        case held([Holder], erasing: Bool)
        case stays, closed
    }
    private(set) var disks: [Disk]
    let sidebar = Sidebar()
    let pages = NSViewController()
    private let work: Work
    private var page = Page.empty, shown: Disk?, notice: Notice?, consent: (Purpose, String)?, ejected: UInt64 = 0
    var busy: Bool { page == .work }

    init(_ disks: [Disk], _ work: Work) {
        self.disks = disks
        self.work = work
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        pages.view = NSView()
        let left = NSSplitViewItem(sidebarWithViewController: sidebar)
        left.minimumThickness = 230
        left.maximumThickness = 300
        left.canCollapse = false
        addSplitViewItem(left)
        addSplitViewItem(NSSplitViewItem(viewController: pages))
        sidebar.picked = { [unowned self] in showDisk($0) }
        start()
    }

    /// Something has happened to the disks.
    func update(_ all: [Disk]) {
        let new = all.filter { $0.id != ejected }  // a late event may still tell about it
        guard new != disks else { return }
        let old = disks
        disks = new
        guard page != .work else { return }
        let now = new.first { $0.id == shown?.id }
        let added = new.first { d in d.kind != .builtIn && !old.contains { $0.id == d.id } }
        switch page {
        case .empty, .result:
            if let added, now == nil { return showDisk(added) }
        case .disk, .choice, .consent:
            guard let now else { return start() }
            if page == .disk, now != shown { return showDisk(now, notice) }
            if page == .consent, now.partitions != shown?.partitions, let (p, name) = consent { return showConsent(now, p, name) }
            shown = now
        case .work: break
        }
        sidebar.update(disks, selected: now)
    }

    // MARK: Pages

    private func start() { if let first = disks.first(where: { $0.kind != .builtIn }) { showDisk(first) } else { showNoDisks() } }

    private func turn(_ p: Page, _ d: Disk?) {
        page = p
        shown = d
        sidebar.locked = p == .work
        sidebar.update(disks, selected: d)
        view.window?.standardWindowButton(.closeButton)?.isEnabled = p != .work
    }

    private func showNoDisks() {
        turn(.empty, nil)
        message("externaldrive.badge.plus", .tertiaryLabelColor, L("Insert a flash drive or connect a disk"), nil, [])
    }

    func showDisk(_ d: Disk) { showDisk(d, nil) }

    /// The disk may have changed or gone since the page before was made.
    private func showDisk(_ old: Disk, _ n: Notice?) {
        guard let d = disks.first(where: { $0.id == old.id }) else { return start() }
        turn(.disk, d)
        notice = n
        var body: [NSView] = [header(d, d.locked ? [] : [button(L("Eject"), symbol: "eject.fill") { [unowned self] in eject(d) }])]
        if let n { body.append(noticeBox(d, n)) }
        body.append(DiskBar(d.partitions))
        body.append(box(d.partitions.enumerated().map { partitionRow($0, $1) }))
        if d.locked {
            body.append(
                box([
                    row([
                        symbol("lock.fill", 18, width: 28),
                        text(
                            L("This is the disk of the Mac itself. Here you can only look at it: it cannot be ejected or erased."), 13,
                            .labelColor),
                    ])
                ]))
        } else {
            let format = button(L("Format…")) { [unowned self] in showChoice(d) }
            format.isEnabled = d.writable && !d.raid
            body.append(
                box([
                    row([
                        column([
                            label(L("Formatting"), 13, .semibold),
                            text(
                                d.raid
                                    ? Format.raid.note
                                    : d.writable
                                        ? L("Deletes all files on the disk and prepares it for Windows, a Mac or a TV.")
                                        : L(
                                            "The disk is write-protected. If the card or the drive has a switch, move it and connect the disk again."
                                        )),
                        ]), format,
                    ])
                ]))
        }
        show(body)
    }

    private func showChoice(_ asked: Disk, _ start: Purpose = .both, name oldName: String? = nil) {
        guard let d = disks.first(where: { $0.id == asked.id }) else { return self.start() }
        turn(.choice, d)
        var chosen = start
        var radios: [ActionButton] = []
        let table = text("", 12)
        let hint = text("", 12)
        let next = primary(button(L("Next")) {})
        let field = NameField(
            string: oldName ?? (d.partitions.contains { $0.format == nil } || d.partitions[0].label.isEmpty ? L("USB DISK") : d.name))
        func check() {
            let problem = chosen.nameProblem(field.stringValue)
            let name = chosen.diskName(field.stringValue)
            next.isEnabled = problem == nil
            hint.stringValue =
                problem
                ?? (chosen == .tv && field.stringValue != field.stringValue.uppercased()
                    ? L("FAT32 keeps names in capital letters: \(name)") : "")
            hint.textColor = problem == nil ? .secondaryLabelColor : .systemRed
            hint.isHidden = hint.stringValue.isEmpty
        }
        func choose(_ p: Purpose) {
            guard p.problem(d) == nil else { return }
            chosen = p
            table.stringValue = p.table(d.size)
            check()
            for (r, q) in zip(radios, Purpose.allCases) { r.state = q == p ? .on : .off }
        }
        let rows = Purpose.allCases.map { p -> NSView in
            let radio = ActionButton(radioButtonWithTitle: "", target: nil, action: #selector(ActionButton.fire))
            let problem = p.problem(d)
            let color: NSColor = problem == nil ? .labelColor : .tertiaryLabelColor
            radio.target = radio
            radio.controlSize = .large
            radio.run = { choose(p) }
            radio.isEnabled = problem == nil
            radio.setAccessibilityLabel("\(p.title), \(p.format.name)")
            keepSize(radio)
            radios.append(radio)
            let format = label(p.format.name, 13, .medium, problem == nil ? .secondaryLabelColor : .tertiaryLabelColor)
            keepSize(format)
            return ClickableRow(
                row([
                    radio, symbol(p.symbol, 18, problem == nil ? .controlAccentColor : .tertiaryLabelColor, width: 30),
                    column([label(p.title, 13, .semibold, color), text(problem ?? p.note, 12)], spacing: 2), format,
                ])
            ) { choose(p) }
        }
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.delegate = field
        field.changed = check
        field.setAccessibilityLabel(L("Disk name"))
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        choose(chosen)
        next.run = { [unowned self] in showConsent(shown ?? d, chosen, field.stringValue) }
        table.isHidden = true
        let more = ActionButton(title: "", target: nil, action: #selector(ActionButton.fire))
        more.setButtonType(.pushOnPushOff)
        more.bezelStyle = .disclosure
        more.target = more
        more.setAccessibilityLabel(L("Details"))
        more.run = { [unowned more] in table.isHidden = more.state == .off }
        show(
            [
                heading(L("What is the disk for?"), L("“\(d.name)”, \(bytes(d.size)). The choice decides which devices will open it.")),
                box(rows),
                box([column([row([label(L("Disk name"), 13, .semibold), spacer(), field]), hint], spacing: 6)]),
                column(
                    [
                        ClickableRow(row([more, label(L("Details"), 12, .regular, .secondaryLabelColor), spacer()], spacing: 4)) {
                            more.performClick(nil)
                        }, table,
                    ], spacing: 6),
            ],
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, next])
    }

    private func showConsent(_ d: Disk, _ p: Purpose, _ typed: String) {
        turn(.consent, d)
        consent = (p, typed)
        let after = Partition(label: p.diskName(typed), size: d.size, used: 0, format: p.format)
        func side(_ title: String, _ part: [Partition], _ words: [String]) -> NSView {
            column([label(title, 13, .semibold), DiskBar(part)] + words.map { text($0, 12, .labelColor) }, spacing: 7)
        }
        let was = side(
            L("Now"), d.partitions,
            d.partitions.map { x in
                guard let format = x.format else { return L("The format is not recognised, there may be files on the disk.") }
                guard let used = x.used else { return L("“\(x.name)”, \(format.name): not connected, there may be files on it.") }
                return d.partitions.count > 1 ? L("“\(x.name)”, \(format.name): \(bytes(used)) used") : L("\(bytes(used)) used")
            })
        let will = side(L("After"), [after], [L("An empty disk. \(p.title).")])
        let arrow = symbol("arrow.right", 18, .secondaryLabelColor, width: 28)
        let sides = row([was, arrow, will], spacing: 10, .top)
        was.widthAnchor.constraint(equalTo: will.widthAnchor).isActive = true
        arrow.centerYAnchor.constraint(equalTo: sides.topAnchor, constant: 60).isActive = true

        let erase = button(L("Erase Disk")) { [unowned self] in showWork(d, p, typed) }
        erase.isEnabled = false
        erase.hasDestructiveAction = true  // no Return key on purpose
        let agree = ActionButton(
            checkboxWithTitle: L("I understand that all files on the disk “\(d.whole)” will be deleted"), target: nil,
            action: #selector(ActionButton.fire))
        agree.lineBreakMode = .byTruncatingMiddle
        agree.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        agree.target = agree
        agree.controlSize = .large
        agree.run = { [unowned agree] in
            erase.isEnabled = agree.state == .on
            erase.bezelColor = erase.isEnabled ? .systemRed : nil
        }

        let password = box([
            row([
                symbol("key.fill", 18, width: 38),
                column(
                    [
                        label(L("macOS will ask for a password"), 13, .semibold),
                        text(
                            L(
                                "Only an administrator may write NTFS to a disk. The system window will appear after erasing, the app does not see the password."
                            ), 12),
                    ], spacing: 2),
            ])
        ])
        show(
            [
                heading(L("Erase the disk “\(d.whole)”?"), L("Check that this is the right disk.")),
                box([
                    row([
                        symbol(d.kind.symbol, 26, .secondaryLabelColor, width: 38),
                        column(
                            [
                                label(d.title, 13, .semibold),
                                text(d.serial.isEmpty ? L("The disk does not tell its serial number") : L("Serial number \(d.serial)"), 12),
                            ], spacing: 2),
                    ])
                ]),
                sides,
            ] + (p == .windows ? [password] : []) + [
                box(
                    [
                        row([
                            symbol("exclamationmark.triangle.fill", 20, .systemRed, width: 28),
                            column(
                                [
                                    label(L("All files on the disk will be deleted and cannot be recovered"), 13, .semibold),
                                    text(L("First copy the files you need to another place.")),
                                ], spacing: 3),
                        ]), agree,
                    ],
                    fill: .systemRed.withAlphaComponent(0.1))
            ],
            left: [button(L("Back")) { [unowned self] in showChoice(shown ?? d, p, name: typed) }],
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, erase])
    }

    private func showWork(_ d: Disk, _ p: Purpose, _ name: String) {
        turn(.work, d)
        let bar = NSProgressIndicator()
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        bar.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let words = label(" ", 13, .regular, .secondaryLabelColor)
        message(
            d.kind.symbol, .controlAccentColor, L("Formatting the disk “\(d.name)”"),
            L("Do not disconnect the disk until the work is done."), [], extra: [bar, words])
        work.erase(d, p, name, { words.stringValue = $0 }) { [unowned self] trouble, now in
            disks = now
            guard let d = now.first(where: { $0.id == d.id }) else { return showFailed(d, trouble ?? .lost) }
            if case .busy(let pids) = trouble { return showDisk(d, .held(work.holders(d, pids), erasing: true)) }
            if let trouble { showFailed(d, trouble) } else { showDone(d) }
        }
    }

    private func showDone(_ d: Disk) {
        turn(.result, d)
        let p = d.partitions[0]
        let free = p.used.map { " " + L("\(bytes(p.size - $0)) available.") } ?? ""
        message(
            "checkmark.circle.fill", .systemGreen, L("The disk “\(d.name)” is ready"), (p.format?.note ?? "") + free,
            [
                button(L("Open in Finder")) { [unowned self] in open(p) },
                primary(button(L("Done")) { [unowned self] in showDisk(shown ?? d) }),
            ])
    }

    private func showFailed(_ d: Disk, _ t: Trouble) {
        let here = disks.contains { $0.id == d.id }
        turn(.result, here ? d : nil)
        message(
            "xmark.circle.fill", .systemRed, L("The disk could not be formatted"), t.words,
            here
                ? [
                    button(L("Close")) { [unowned self] in showDisk(shown ?? d) },
                    primary(button(L("Repeat")) { [unowned self] in showChoice(shown ?? d) }),
                ]
                : [primary(button(L("Close")) { [unowned self] in start() })])
    }

    // MARK: Finder and ejecting

    private func open(_ p: Partition) {
        work.open(p) { [unowned self] opened in
            if !opened, page != .work, let d = shown, d.partitions.contains(where: { $0.bsd == p.bsd }) { showDisk(d, .closed) }
        }
    }

    private func eject(_ d: Disk) {
        func freeze(_ v: NSView) {
            (v as? NSButton)?.isEnabled = false
            v.subviews.forEach(freeze)
        }
        turn(.work, d)
        freeze(pages.view)
        work.eject(d) { [unowned self] trouble, now in
            disks = now
            let left = now.first { $0.id == d.id }
            if let trouble {
                guard let left else { return start() }  // taken out without waiting
                guard case .busy(let pids) = trouble else { return showDisk(left, .stays) }
                return showDisk(left, .held(work.holders(left, pids), erasing: false))
            }
            ejected = d.id
            turn(.result, nil)
            message("checkmark.circle.fill", .systemGreen, L("The disk “\(d.name)” can be disconnected"), nil, [])
        }
    }

    private func noticeBox(_ d: Disk, _ n: Notice) -> NSView {
        let words: NSView
        let buttons: [NSView]
        switch n {
        case .closed:
            words = column(
                [
                    label(L("macOS cannot open this partition"), 13, .semibold),
                    text(L("It may be locked with a password or damaged. Open Disk Utility and check the disk there.")),
                ], spacing: 6)
            buttons = []
        case .stays:
            words = column(
                [
                    label(L("macOS could not eject the disk"), 13, .semibold),
                    text(L("Close the files that are open from this disk and try again.")),
                ], spacing: 6)
            buttons = [button(L("Try Again")) { [unowned self] in eject(d) }]
        case .held(let who, let erasing):
            let title = label(
                erasing ? L("The disk is in use, it cannot be erased yet") : L("The disk is in use, it cannot be ejected yet"), 13,
                .semibold)
            let apps = who.filter { $0.icon != nil }
            let rows = who.map { h -> NSView in
                guard let image = h.icon else { return label(h.name, 13, .semibold) }
                let icon = NSImageView(image: image)
                icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
                icon.heightAnchor.constraint(equalToConstant: 28).isActive = true
                return row([icon, label(h.name, 13, .semibold)], spacing: 8)
            }
            let (first, last) =
                who.isEmpty
                ? (L("macOS does not say which app is using it."), L("Close the files that are open from this disk and try again."))
                : apps.isEmpty && !who.allSatisfy(\.brief)
                    ? (L("It is in use by:"), L("Close the files that are open from this disk and try again."))
                    : apps.isEmpty
                        ? (L("macOS itself is using it:"), L("This does not take long. Wait a minute and try again."))
                        : apps.count == 1
                            ? (L("This app is using it:"), L("Close it and try again."))
                            : (L("These apps are using it:"), L("Close them and try again."))
            words = column([title, text(first)] + rows + [text(last)], spacing: 6)
            buttons = erasing ? [] : [button(L("Try Again")) { [unowned self] in eject(d) }]
        }
        return box(
            [row([firstLine(symbol("exclamationmark.triangle.fill", 20, .systemOrange, width: 28)), words] + buttons, .top)],
            fill: .systemOrange.withAlphaComponent(0.12))
    }

    private func partitionRow(_ i: Int, _ p: Partition) -> NSView {
        let dot = firstLine(
            symbol(p.format == nil ? "questionmark.circle.fill" : "circle.fill", p.format == nil ? 18 : 11, DiskBar.color(i, p), width: 18))
        guard let format = p.format else {
            return row(
                [
                    dot,
                    column(
                        [
                            label(L("The format is not recognised, there may be files on the disk"), 13, .semibold),
                            text(
                                L(
                                    "This happens when the disk is from another device, locked with a password or damaged. Before formatting, check it where it was used."
                                )),
                        ], spacing: 3),
                ], .top)
        }
        if format == .raid {
            return row([dot, column([label(L("A part of a RAID set"), 13, .semibold), text(format.note)], spacing: 3)], .top)
        }
        let space = p.used.map { L("\(bytes($0)) used, \(bytes(p.size - $0)) available") } ?? L("Not connected, the space used is unknown")
        return row(
            [
                dot, column([label(p.name, 13, .semibold), text(space, 13, .labelColor), text(format.note)], spacing: 3),
                button(L("Open in Finder")) { [unowned self] in open(p) },
            ], .top)
    }
}
