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
    private(set) var page = Page.empty, ejected: UInt64 = 0
    var notice: Notice?
    var shown: Disk?, consent: Job?, target = Target.disk
    var place: Int64?  // where the chosen partition or free place begins
    var refresh: (() -> Void)?  // the disk has changed while its format is being chosen
    var typedName: String?  // by the person, on that page
    var comesBack = false  // from the consent one may go back to the choice of the format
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
        // A menu is open or a slider is being moved: made anew now, the page would leave the person with nothing in the hand.
        guard RunLoop.main.currentMode != .eventTracking else { return RunLoop.main.perform(inModes: [.default]) { [weak self] in self?.update(all) } }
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
            if let now { shown = now }
        case .disk, .choice, .consent:
            guard let now else { return start() }
            if page == .disk, now != shown { return showDisk(now, notice) }
            if page == .choice, target != .disk, now.places != shown?.places || now.gaps != shown?.gaps { return showDisk(now) }
            if page == .consent, now.partitions != shown?.partitions || now.gaps != shown?.gaps {
                guard let job = consent?.on(now) else { return showDisk(now) }
                return showConsent(now, job)
            }
            shown = now
            if page == .choice { refresh?() }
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
        refresh = nil
        if p != .secret, p != .work { lock = nil }
        sidebar.locked = p == .work
        sidebar.update(disks, waiting, selected: d)
        view.window?.standardWindowButton(.closeButton)?.isEnabled = p != .work
    }

    private func showNoDisks() {
        turn(.empty, nil)
        message("externaldrive.badge.plus", .tertiaryLabelColor, L("Connect a disk or flash drive"), nil, [])
    }

    // MARK: Finder and ejecting

    func open(_ p: Partition) {
        work.open(p) { [unowned self] opened in
            guard !opened, page == .disk || page == .result, let d = shown, d.partitions.contains(where: { $0.bsd == p.bsd }) else { return }
            place = p.start
            showDisk(d, .closed)
        }
    }

    func eject(_ d: Disk) {
        func freeze(_ v: NSView) {
            (v as? NSButton)?.isEnabled = false
            (v as? DropPage)?.drop = nil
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

    func noticeBox(_ d: Disk, _ n: Notice) -> NSView {
        let words: NSView
        let buttons: [NSView]
        switch n {
        case .closed:
            words = column(
                [
                    label(L("macOS couldn’t open the partition"), 13, .semibold),
                    text(L("The partition may be encrypted or damaged. Check it in Disk Utility.")),
                ], spacing: 6)
            buttons = []
        case .lock(let problem):
            words = column([label(L("The partition couldn’t be unlocked"), 13, .semibold), text(problem?.words ?? L("Access to this disk requires an administrator password for this Mac."))], spacing: 6)
            buttons = []
        case .noPassword:
            words = column(
                [
                    label(L("The files couldn’t be opened"), 13, .semibold),
                    text(L("Writing to NTFS requires an administrator password for this Mac.")),
                ], spacing: 6)
            buttons = []
        case .damaged:
            words = column(
                [
                    label(L("The files couldn’t be opened"), 13, .semibold),
                    text(L("Data on the disk is damaged or can’t be read. Connect it to a Windows computer and check it.")),
                ], spacing: 6)
            buttons = []
        case .notClosed:
            words = column(
                [
                    label(L("The disk couldn’t be finished with properly"), 13, .semibold),
                    text(L("Eject the disk, connect it again and check the files. If macOS or Windows offers to check the disk, agree.")),
                ], spacing: 6)
            buttons = []
        case .stays:
            words = column(
                [
                    label(L("The disk couldn’t be ejected"), 13, .semibold),
                    text(L("Close the files open from this disk and try again.")),
                ], spacing: 6)
            buttons = [button(L("Try Again")) { [unowned self] in eject(d) }]
        case .held(let who, let changing):
            let title = label(
                changing ? L("The disk is in use and can’t be changed now") : L("The disk couldn’t be ejected because it’s in use"), 13,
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
                ? (L("The app using the disk couldn’t be determined."), L("Close the files open from this disk and try again."))
                : apps.isEmpty && !who.allSatisfy(\.brief)
                    ? (L("Reason:"), L("Close the files open from this disk and try again."))
                    : apps.isEmpty
                        ? (L("macOS is using the disk:"), L("This usually doesn’t take long. Try again in a minute."))
                        : apps.count == 1
                            ? (L("App using the disk:"), L("Quit it and try again."))
                            : (L("Apps using the disk:"), L("Quit them and try again."))
            words = column([title, text(first)] + rows + [text(last)], spacing: 6)
            buttons = changing ? [] : [button(L("Try Again")) { [unowned self] in eject(d) }]
        }
        return box(
            [row([firstLine(symbol("exclamationmark.triangle.fill", 20, .systemOrange, width: 28)), words] + buttons, .top)],
            fill: .systemOrange.withAlphaComponent(0.12))
    }
}
