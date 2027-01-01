import AppKit

/// What the window asks the system to do; the answers come back on the main thread. The pictures put invented answers here.
struct Work {
    var open: (Partition, @escaping (Bool) -> Void) -> Void
    var eject: (Disk, @escaping (Trouble?, [Disk]) -> Void) -> Void
    var change: (Disk, Job, Stop, @escaping (String) -> Void, @escaping (Trouble?, [Disk]) -> Void) -> Void
    /// How small macOS can make a partition of its own.
    var least: (Partition, @escaping (Int64?) -> Void) -> Void = { p, done in
        DispatchQueue.global(qos: .userInitiated).async {
            let least = try? leastByMac(p)
            DispatchQueue.main.async { done(least) }
        }
    }
    var holders: (Disk, [pid_t]) -> [Holder]
    /// Another format with the files kept, and the way back for files an interrupted work has left on this Mac.
    var keep: (Disk, Job, Stop, @escaping (String) -> Void, @escaping Moved, @escaping (Error?, [Disk]) -> Void) -> Void
    var back: (Kept, Disk, @escaping Moved, @escaping (Error?, [Disk]) -> Void) -> Void
    var waiting: () -> [Kept]
    var room: () -> Int64
    var reveal: (URL) -> Void
    /// An NTFS partition for the page of its files.
    var files: (Disk, Partition, @escaping (Result<OpenFiles, Error>, [Disk]) -> Void) -> Void
    /// A partition locked with BitLocker: the system asks for its password once, then the lock is tried with what the person has typed.
    var unlock: (Disk, Partition, BitLocker?, String, @escaping (BitLocker?, Error?, [Disk]) -> Void) -> Void = unlocking(Tools(), images: false)
    static func unlocking(_ t: Tools, images: Bool, _ disks: @escaping () -> [Disk] = realDisks) -> (Disk, Partition, BitLocker?, String, @escaping (BitLocker?, Error?, [Disk]) -> Void) -> Void {
        { d, p, lock, secret, done in
            var lock = lock
            long({
                if lock == nil { lock = try openLocked(d, p, t, images: images) }
                try lock!.unlock(secret)
                // The password was right: whatever goes wrong now is not about it.
                do { try Opened(p, lock!).show() } catch { throw error as? BitLocker.Problem ?? .notShown }
            }, disks: disks) { done(lock, $0, $1) }
        }
    }
    var relock: (Partition, @escaping (Trouble?, [Disk]) -> Void) -> Void = { p, done in aside({ try Opened.of(p)?.close() }, done) }

    static let real = Work(
        open: { p, done in
            aside({ for v in p.volumes where p.mounts.isEmpty { try? runDiskutil(["mount", v]) { _ in } } }) { _, disks in
                let mounts = disks.flatMap(\.partitions).first { $0.bsd == p.bsd }?.mounts ?? []
                done(!mounts.isEmpty)
                mounts.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
            }
        },
        eject: { d, done in
            aside({
                for p in d.partitions { try Opened.of(p)?.close(comesBack: false) }
                try Silidisk.eject(d)
            }, done)
        },
        change: { d, job, stop, said, done in
            aside({
                defer { stop.over.signal() }
                try perform(job, d, stop: stop) { s in DispatchQueue.main.async { said(s) } }
            }, done)
        },
        holders: Silidisk.holders,
        keep: { d, job, stop, said, moved, done in
            let told = rarely(moved)
            long({ try performKeeping(job, d, said: { s in DispatchQueue.main.async { said(s) } }, moved: told, stop: stop) }, done)
        }, back: { k, d, moved, done in long({ try putBack(k, d, Tools(), false, rarely(moved)) }, done) }, waiting: { Kept.waiting() },
        room: { (try? Tools().free()) ?? 0 }, reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
        files: { d, p, done in
            var shelf: Shelf?
            long({ shelf = try Shelf.open(d, p) }) { error, disks in done(shelf.map { .success(OpenFiles($0)) } ?? .failure(error ?? Trouble.changed), disks) }
        })

    /// Every block of every file is too often for the window.
    private static func rarely(_ moved: @escaping Moved) -> Moved {
        var last = Date.distantPast
        var step: KeepStep?
        return { s, part in
            guard s != step || Date().timeIntervalSince(last) > 0.1 else { return }
            (last, step) = (Date(), s)
            DispatchQueue.main.async { moved(s, part) }
        }
    }

    private static func aside(_ work: @escaping () throws -> Void, _ done: @escaping (Trouble?, [Disk]) -> Void) {
        long(work) { error, disks in done(error.map { $0 as? Trouble ?? .failed(nil) }, disks) }
    }
    private static func long(_ work: @escaping () throws -> Void, disks: @escaping () -> [Disk] = realDisks, _ done: @escaping (Error?, [Disk]) -> Void) {
        let awake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "Working with a disk")
        DispatchQueue.global(qos: .userInitiated).async {
            defer { ProcessInfo.processInfo.endActivity(awake) }
            var why: Error?
            do { try work() } catch { why = error }
            let now = disks()
            DispatchQueue.main.async { done(why, now) }
        }
    }
}

/// The only window: disks on the left, one page on the right.
final class Browser: NSSplitViewController {
    enum Page { case empty, disk, choice, consent, work, result, kept, files, secret }
    enum Notice {
        case held([Holder], changing: Bool)
        case stays, closed, noPassword, notClosed
        case damaged  // the files of an NTFS partition cannot be changed
        case lock(BitLocker.Problem?)  // nil: macOS has not let the app to the disk
    }
    var disks: [Disk]
    let sidebar = Sidebar()
    let pages = NSViewController()
    let work: Work
    private(set) var page = Page.empty, notice: Notice?, ejected: UInt64 = 0
    var shown: Disk?, consent: Job?, target = Target.disk
    var keeps = true, kept: Kept?, problem: KeepTrouble.Problem?, waiting: [Kept]  // files of disks that are on this Mac
    var busy: Bool { page == .work }
    var moving: Stop?, hasSlept = false  // files on NTFS move to other places; the Mac fell asleep meanwhile
    var filesPage: FilesPage?
    var lock: BitLocker?  // open, and waits for the right password
    var asked: ((@escaping (Bool) -> Void) -> Void)?  // the checks answer here instead of the person

    init(_ disks: [Disk], _ work: Work) {
        self.disks = disks
        self.work = work
        waiting = work.waiting()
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
        sidebar.picked = { [unowned self] d in filesPage == nil ? showDisk(d) : closeFiles(then: { [unowned self] in showDisk(d) }) }
        sidebar.pickedKept = { [unowned self] k in filesPage == nil ? showKept(k) : closeFiles(then: { [unowned self] in showKept(k) }) }
        if let first = waiting.first { showKept(first) } else { start() }
    }

    /// Something has happened to the disks.
    func update(_ all: [Disk]) {
        let new = all.filter { $0.id != ejected }  // a late event may still tell about it
        forgetGone(new)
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
            if page == .choice, target != .disk, now.places != shown?.places || now.gaps != shown?.gaps { return showDisk(now) }
            if page == .consent, now.partitions != shown?.partitions || now.gaps != shown?.gaps {
                guard let job = consent?.on(now) else { return showDisk(now) }
                return showConsent(now, job)
            }
            shown = now
        case .kept:
            guard let kept else { break }
            // What was wrong is about this disk as it was.
            func about(_ all: [Disk]) -> [Disk] {
                kept.homes(all).map {
                    var d = $0
                    d.partitions = d.contents
                    return d
                }
            }
            return showKept(kept, about(new) == about(old) ? problem : nil)
        case .files:
            guard let now else { return forgetFiles() }
            shown = now
        case .secret:
            guard let now else { return start() }
            shown = now
        case .work: break
        }
        sidebar.update(disks, waiting, selected: now)
    }

    // MARK: Pages

    func start() { if let first = disks.first(where: { $0.kind != .builtIn }) { showDisk(first) } else { showNoDisks() } }

    func turn(_ p: Page, _ d: Disk?) {
        page = p
        shown = d
        if p != .kept { kept = nil }
        if p != .secret, p != .work { lock = nil }
        sidebar.locked = p == .work
        sidebar.update(disks, waiting, selected: d)
        view.window?.standardWindowButton(.closeButton)?.isEnabled = p != .work
    }

    private func showNoDisks() {
        turn(.empty, nil)
        message("externaldrive.badge.plus", .tertiaryLabelColor, L("Insert a flash drive or connect a disk"), nil, [])
    }

    func showDisk(_ d: Disk) { showDisk(d, nil) }

    /// The disk may have changed or gone since the page before was made.
    func showDisk(_ old: Disk, _ n: Notice?) {
        guard let d = disks.first(where: { $0.id == old.id }) else { return start() }
        turn(.disk, d)
        notice = n
        var body: [NSView] = [header(d, d.locked ? [] : [button(L("Eject"), symbol: "eject.fill") { [unowned self] in eject(d) }])]
        if let n { body.append(noticeBox(d, n)) }
        body.append(DiskBar(d.pieces))
        body.append(
            box(
                d.pieces.map {
                    switch $0 {
                    case .partition(let i, let p): partitionRow(d, i, p)
                    case .gap(let g): gapRow(d, g)
                    }
                }))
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
            let format = button(L("Format Disk…")) { [unowned self] in showChoice(d, .disk) }
            format.isEnabled = d.writable && !d.raid && !d.isOpened
            body.append(
                box([
                    row([
                        column([
                            label(L("The whole disk"), 13, .semibold),
                            text(
                                d.raid
                                    ? Format.raid.note
                                    : d.isOpened ? L("While a partition is unlocked, the sizes, formats and names of the partitions cannot be changed. Lock it first.")
                                    : d.writable
                                        ? L("Deletes all files on the disk and prepares it for Windows, a Mac or a TV.")
                                            + (d.logical
                                                ? " "
                                                    + L(
                                                        "Single partitions of this disk cannot be changed here: some of them are logical, Windows has put them inside another one."
                                                    ) : "")
                                        : L(
                                            "The disk is write-protected. If the card or the drive has a switch, move it and connect the disk again."
                                        )),
                        ]), format,
                    ])
                ]))
        }
        show(body)
    }

    // MARK: Finder and ejecting

    func open(_ p: Partition) {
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
                return showDisk(left, .held(work.holders(left, pids), changing: false))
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
        case .lock(let problem):
            words = column([label(L("The partition has not been opened"), 13, .semibold), text(problem?.words ?? L("macOS lets the app look at such a disk only with the password of an administrator of this Mac."))], spacing: 6)
            buttons = []
        case .noPassword:
            words = column(
                [
                    label(L("The files have not been opened"), 13, .semibold),
                    text(L("macOS lets the app write to NTFS only with the password of an administrator of this Mac.")),
                ], spacing: 6)
            buttons = []
        case .damaged:
            words = column(
                [
                    label(L("The files have not been opened"), 13, .semibold),
                    text(L("Something on the disk is damaged or cannot be read. Connect it to a computer with Windows and let it check the disk.")),
                ], spacing: 6)
            buttons = []
        case .notClosed:
            words = column(
                [
                    label(L("The disk could not be closed properly"), 13, .semibold),
                    text(L("Eject it, connect it again and look whether everything is there. If macOS or Windows offers to check it, agree.")),
                ], spacing: 6)
            buttons = []
        case .stays:
            words = column(
                [
                    label(L("macOS could not eject the disk"), 13, .semibold),
                    text(L("Close the files that are open from this disk and try again.")),
                ], spacing: 6)
            buttons = [button(L("Try Again")) { [unowned self] in eject(d) }]
        case .held(let who, let changing):
            let title = label(
                changing ? L("The disk is in use, it cannot be changed yet") : L("The disk is in use, it cannot be ejected yet"), 13,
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
            buttons = changing ? [] : [button(L("Try Again")) { [unowned self] in eject(d) }]
        }
        return box(
            [row([firstLine(symbol("exclamationmark.triangle.fill", 20, .systemOrange, width: 28)), words] + buttons, .top)],
            fill: .systemOrange.withAlphaComponent(0.12))
    }

    private func partitionRow(_ d: Disk, _ i: Int, _ p: Partition) -> NSView {
        let dot = firstLine(
            symbol(p.format == nil ? "questionmark.circle.fill" : "circle.fill", p.format == nil ? 18 : 11, DiskBar.color(i, p), width: 18))
        let words: [NSView]
        switch p.format {
        case _ where p.isDisguised:
            words = [
                label(L("Locked with BitLocker"), 13, .semibold),
                text(L("Windows has locked it with a password. Without it only a small program for an older Windows is seen here, and no files.")),
            ]
        case nil where p.isOpened:
            words = [label(L("It is unlocked, but macOS cannot read its format"), 13, .semibold), text(L("Connect the disk to the computer where it was used."))]
        case nil:
            words = [
                label(L("The format is not recognised, there may be files on the disk"), 13, .semibold),
                text(
                    L(
                        "This happens when the disk is from another device, locked with a password or damaged. Before formatting, check it where it was used."
                    )),
            ]
        case .raid: words = [label(L("A part of a RAID set"), 13, .semibold), text(Format.raid.note)]
        case let format?:
            let space = p.used.map { L("\(bytes($0)) used, \(bytes(p.free!)) available") } ?? L("Not connected, the space used is unknown")
            let name = label(p.name, 13, .semibold)
            let changes = !d.locked && d.writable && (format == .ntfs || p.isOpened)
            words = [
                changes ? row([name, spacer(), button(L("Change Files…")) { [unowned self] in openFiles(d, p) }]) : name, offersSize(d, p) ? row([text(space, 13, .labelColor), spacer(), button(L("Change Size…")) { [unowned self] in showSize(d, p) }]) : text(space, 13, .labelColor)]
                + (p.isShort && offersSize(d, p) ? [text(L("Windows and macOS see only \(bytes(p.length!)) of this partition: a change of its size was not finished, or another program left it so. The files are there. “Change Size…” gives the rest back."), 13, .labelColor)] : []) + [text(p.isOpened ? L("Format: \(format.name), unlocked with the password of BitLocker.") + " " + (changes ? L("Finder only reads it, as long as this app is open; here files can be added, renamed and deleted.") : L("It is write-protected and can only be read, as long as this app is open. If the card or the drive has a switch, move it and connect the disk again.")) : format == .ntfs && !changes ? L("Format: NTFS. macOS only reads such disks.") : format.note),
            ]
        }
        var buttons: [NSView] = []
        if p.format != nil, p.format != .raid, !p.isDisguised { buttons.append(button(L("Open")) { [unowned self] in open(p) }) }
        if !d.locked, p.mayBeLocked { buttons.append(button(L("Open with a Password…")) { [unowned self] in showSecret(d, p) }) }
        if p.isOpened { buttons.append(button(L("Lock")) { [unowned self] in closeLocked(d, p) }) }
        if !d.locked, d.writable, !d.isOpened, p.canBeRenamed { buttons.append(button(L("Rename…")) { [unowned self] in showNewName(d, p) }) }
        if d.divisible {
            // The only partition: formatting the whole disk does the same and makes the right table.
            if d.pieces.count > 1 { buttons.append(button(L("Format…")) { [unowned self] in showChoice(d, .partition(p)) }) }
            buttons.append(button(L("Delete…")) { [unowned self] in showConsent(d, .delete(p)) })
        }
        let below = buttons.isEmpty ? [] : [row(buttons + [spacer()], spacing: 8)]
        let all = column(words + below, spacing: 3)
        if !below.isEmpty { all.setCustomSpacing(9, after: words.last!) }
        return row([dot, all], .top)
    }

    private func gapRow(_ d: Disk, _ g: Gap) -> NSView {
        let problem = d.divisible ? d.problem(g) : nil
        let words = column(
            [
                label(L("Free space, \(bytes(g.size))"), 13, .semibold),
                text(problem ?? L("macOS sees no partition here. Files cannot be put here until there is one.")),
            ], spacing: 3)
        let create = button(L("Create Partition…")) { [unowned self] in showChoice(d, .gap(g)) }
        return row(
            [firstLine(symbol("circle.dashed", 13, .secondaryLabelColor, width: 18)), words] + (d.divisible && problem == nil ? [create] : []),
            .top)
    }
}
