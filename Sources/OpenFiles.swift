import AppKit

/// What the page of files asks of the open partition. The answers come back on the main thread. The pictures put invented answers here.
struct OpenFiles {
    struct Look: Equatable { var things: [Thing], whole: Bool, free: Int64?, onlyRead: NTFS.OnlyRead? }
    var onlyRead: NTFS.OnlyRead?
    var look: (Thing, @escaping (Result<Look, Error>) -> Void) -> Void
    var count: ([Thing], @escaping (Int) -> Void) -> Void
    var run: (Errand, Carrier, @escaping (Error?) -> Void) -> Void
    /// macOS gets the partition back; an error: the disk is not marked as closed.
    var close: (@escaping (Error?, [Disk]) -> Void) -> Void
    /// Waits until nothing goes on there; what is known of the disk is forgotten.
    var sleep: () -> Void = {}
    /// The same after whatever goes on there, and nobody waits.
    var wake: () -> Void = {}
}
enum Errand {
    case put([String], Thing), take([Thing], String), remove([Thing], Thing), folder(String, Thing), rename(Thing, String, Thing)
}

extension NTFS.OnlyRead {
    /// What the person can do.
    var words: String {
        switch self {
        case .notClosed: L("The disk was disconnected without being ejected, the latest files may not be shown. Connect it to a Windows computer, check it and eject it.")
        case .asleep: L("The Windows computer the disk was connected to is hibernating and will restore the previous state of the disk when it’s turned on. Connect the disk to that computer, turn it on, choose Restart, not Shut down, and disconnect the disk when the screen goes dark.")
        case .damaged: L("The disk is damaged. Copy the available files, then check it in Windows: This PC → Properties → Tools → Check.")
        case .lockDamaged: L("The copies of BitLocker data on the disk differ. The files can be read. Copy them to another location, then turn BitLocker off and on again in Windows.")
        case .smallBlocks: L("The disk was formatted with non-standard settings. Writing to it isn’t safe.")
        }
    }
}

extension OpenFiles {
    init(_ shelf: Shelf, _ disks: @escaping () -> [Disk] = realDisks) {
        let queue = DispatchQueue(label: "files", qos: .userInitiated)
        func aside<T>(_ work: @escaping () -> T, _ done: @escaping (T) -> Void) {
            queue.async {
                let answer = work()
                DispatchQueue.main.async { done(answer) }
            }
        }
        onlyRead = shelf.onlyRead
        look = { folder, done in
            aside(
                {
                    Result {
                        let (all, whole) = try shelf.place.inside(folder)
                        return Look(things: all, whole: whole, free: try? shelf.place.volume.free(), onlyRead: shelf.onlyRead)
                    }
                }, done)
        }
        var counting = Stop()
        count = { things, done in
            let stop = Stop()
            counting = stop
            aside({ try? Carrier.countAll(things, shelf.place.volume, stop) }) { if let n = $0 { done(n) } }
        }
        run = { errand, c, done in
            let awake = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: "Working with files on a disk")
            c.isThere = shelf.isThere
            aside(
                {
                    defer { ProcessInfo.processInfo.endActivity(awake) }
                    do {
                        try shelf.work { v in
                            switch errand {
                            case .put(let paths, let to): try c.carry(MacPlace.things(paths), from: MacPlace(), to: shelf.place, to)
                            case .take(let all, let to): try c.carry(all, from: shelf.place, to: MacPlace(cleans: true), Thing(name: "", path: to, isFolder: true, at: to))
                            case .remove(let all, let folder): try c.remove(all, in: folder, v)
                            case .folder(let name, let folder): _ = try Carrier.makeFolder(name, in: folder, v)
                            case .rename(let t, let name, let folder): try Carrier.rename(t, to: name, in: folder, v)
                            }
                        }
                        return nil as Error?
                    } catch { return error }
                }, done)
        }
        sleep = {
            counting.ask()
            queue.sync { try? shelf.place.volume.forget() }
        }
        wake = { queue.async { try? shelf.place.volume.forget() } }
        close = { done in
            aside(
                { () -> (Error?, [Disk]) in
                    var why: Error?
                    do { try shelf.close() } catch { why = error }
                    return (why, disks())
                }, { done($0.0, $0.1) })
        }
    }
}

extension Browser {
    /// Asks for the password and opens the page. `adding`: files from this Mac that have been let go on the page of the disk.
    func openFiles(_ d: Disk, _ p: Partition, adding: [String] = []) {
        guard !busy else { return }
        turn(.work, d)
        message("key.fill", .controlAccentColor, L("Opening the files on “\(p.name)”"), p.isOpened ? L("The partition won’t be available in Finder during this time.") : L("Enter an administrator password for this Mac in the macOS window. It’s required to write to NTFS. Silidisk doesn’t receive the password."), [])
        work.files(d, p) { [unowned self] answer, now in
            disks = now
            let here = now.first { $0.id == d.id }
            switch answer {
            case .success(let f):
                guard let here else { return f.close { [unowned self] _, now in disks = now; start() } }
                let page = FilesPage(here, p, f, self)
                filesPage = page
                turn(.work, here)
                page.coming = adding
                page.read()
            case .failure(let error):
                guard let here else { return start() }
                if case Trouble.busy(let pids) = error {
                    var held = here
                    held.partitions.removeAll { $0.start != p.start }
                    return showDisk(here, .held(work.holders(held, pids), changing: true))
                }
                showDisk(here, error as? Trouble == .password ? .noPassword : .damaged)
            }
        }
    }

    /// The partition goes back to Finder. `then`: what to do instead of showing the disk; `stays`: if the disk is there and is not closed,
    /// that is said instead.
    func closeFiles(then: (() -> Void)? = nil, stays: @escaping () -> Void = {}) {
        guard let page = filesPage else {
            then?()
            return
        }
        guard page.carrier == nil else { return }
        page.stopReading()
        let d = page.disk
        turn(.work, shown ?? d)
        message("externaldrive.fill", .controlAccentColor, L("Mounting the partition “\(page.partition.name)”"), nil, [])
        page.files.close { [unowned self] error, now in
            filesPage = nil
            disks = now
            let here = now.first { $0.id == d.id }
            if error != nil, let here {
                showDisk(here, .notClosed)
                return stays()
            }
            if let then { return then() }
            if let here { showDisk(here) } else { start() }
        }
    }

    /// The person quits. Files that go on being copied are asked about, and the partition is never left without macOS.
    func leave(_ reply: @escaping (Bool) -> Void) -> NSApplication.TerminateReply {
        guard filesPage != nil || !busy else { return .terminateCancel }
        guard filesPage != nil || lock != nil || !Opened.everything.isEmpty else { return .terminateNow }
        // Everything is asked before anything is done: after «Go On» all is as it was.
        func letGo() {
            let tried = lock  // open, and the right password has not been typed
            guard tried != nil || !Opened.everything.isEmpty else { return reply(true) }
            turn(.work, shown)
            message("lock.fill", .controlAccentColor, L("Locking the disks"), nil, [])
            DispatchQueue.global(qos: .userInitiated).async {
                Opened.everything.forEach { $0.drop() }
                tried?.release()
                DispatchQueue.main.async { reply(true) }
            }
        }
        func close() {
            guard let page = filesPage else { return letGo() }
            page.stop { [unowned self] in closeFiles(then: letGo, stays: { [unowned self] in
                view.window?.makeKeyAndOrderFront(nil)  // it may have been closed, and there it is said
                reply(false)
            }) }
        }
        func askFiles() {
            guard filesPage?.carrier != nil else { return close() }
            confirm(L("Files are being copied or deleted. Stop and quit?"), L("Changes already made will be kept."), L("Stop and Quit")) { yes in yes ? close() : reply(false) }
        }
        // Finder has an unlocked disk only as long as the app is there.
        if Opened.everything.contains(where: \.isInUse) {
            view.window?.makeKeyAndOrderFront(nil)
            confirm(L("Files on the unlocked disk are in use. Lock the disk and quit?"), L("Copying files from the disk in Finder will be interrupted. The files on the disk won’t change."), L("Lock and Quit")) { yes in yes ? askFiles() : reply(false) }
        } else { askFiles() }
        return .terminateLater
    }
    private func confirm(_ title: String, _ note: String, _ yes: String, _ answer: @escaping (Bool) -> Void) {
        if let asked { return asked(answer) }
        guard let window = view.window else { return answer(false) }
        let a = NSAlert()
        (a.messageText, a.informativeText) = (title, note)
        a.addButton(withTitle: yes)
        a.addButton(withTitle: L("Continue")).keyEquivalent = "\u{1b}"
        a.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }
    /// While the Mac sleeps another computer may change the disk. So nothing goes on with it afterwards: the work ends before that.
    /// macOS waits for this half a minute at most.
    func fallAsleep() {
        filesPage?.fallAsleep()
        hasSlept = moving != nil
        moving?.ask()
        _ = moving?.over.wait(timeout: .now() + 25)
    }
    /// After sleep the disk may be another one; if it is not there any more, `update` tells.
    func wakeUp() {
        guard let page = filesPage else { return }
        page.files.wake()  // the list may have been read once more while the Mac was falling asleep, or is being read right now
        if page.carrier == nil { page.readAgain() }
    }
    /// Taken out between two pieces of work: nothing is lost. But what the person has not read yet is still said.
    func forgetFiles() {
        let told = filesPage?.told
        filesPage?.files.close { _, _ in }
        filesPage = nil
        guard let told else { return start() }
        turn(.result, nil)
        message("exclamationmark.triangle.fill", .systemOrange, told.title, told.note, [primary(button(L("Close")) { [unowned self] in start() })])
    }

    /// The disk has gone or fails in the middle of the work.
    func lostFiles(_ page: FilesPage, _ c: Carrier) {
        turn(.work, shown ?? page.disk)
        page.files.close { [unowned self] _, now in
            filesPage = nil
            disks = now
            turn(.result, now.first { $0.id == page.disk.id })
            message(
                "exclamationmark.triangle.fill", .systemOrange, L("The disk isn’t responding"),
                Self.lost(c) + " " + (page.partition.isOpened ? L("Connect the disk again, unlock it and click Open: Silidisk will repair the unfinished write. If the disk is opened in Windows first and it offers to check the disk, agree.") : L("Connect the disk again. If macOS or Windows offers to check it, agree.")),
                [primary(button(L("Close")) { [unowned self] in start() })])
        }
    }

    /// What has become of the files.
    static func lost(_ c: Carrier) -> String {
        if c.removes, c.now.files > 0 { return L("Some of the files have already been deleted: up to \(c.now.files) of \(c.now.all). The others haven’t changed.") }
        let done = c.now.all > 0 ? L("Files processed: \(c.safe) of \(c.now.all).") + " " : ""
        return done + (c.replaced > 0 ? L("Files replaced: up to \(c.replaced). The others haven’t changed.") : L("The files that were already on the disk haven’t changed."))
    }

    /// What could not be carried, and why.
    func showLeft(_ title: String, _ note: String, _ some: [Obstacle], _ count: Int, _ back: @escaping () -> Void) {
        func why(_ w: Obstacle.Why) -> String {
            switch w {
            case .packed: L("The file is stored in a special Windows format and can’t be read on a Mac")
            case .link: L("A link to another item: links aren’t copied")
            case .encrypted: L("The file is encrypted in Windows")
            case .unreadable: L("Couldn’t be read")
            case .unseen: L("Part of the folder can’t be read")
            case .special: L("The item isn’t a regular file")
            case .name: L("The name isn’t supported at the destination")
            case .changing: L("The file was changing while it was being copied")
            case .sameName: L("The name is already in use")
            case .attributes: L("The contents of the file are stored in macOS attributes that can’t be transferred")
            case .cloud: L("The file is stored only in the cloud. Download it to this Mac first")
            case .tooLarge: L("The file is larger than 4 GB, FAT32 doesn’t support such files")
            case .tooMany: L("FAT32 doesn’t support this many files in one folder")
            case .unwritten, .tooDeep: L("Couldn’t be written")
            }
        }
        turn(.files, shown)
        show([heading(title, note)] + rows(some.map { ($0.path, why($0.why)) }, count), right: [primary(button(L("Back to the List"), back))])
    }
}
