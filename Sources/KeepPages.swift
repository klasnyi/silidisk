import AppKit

/// Another format with the files kept: the consent, the work step by step, what stands in the way, and files waiting on this Mac.
extension Browser {
    /// The box with a tick on both pages of consent; nil where files cannot be kept.
    func keepBox(_ d: Disk, _ job: Job) -> NSView? {
        guard let p = job.source(d), let purpose = job.purpose, let used = p.used else { return nil }
        guard purpose != .windows else {
            return box([row([symbol("tray.and.arrow.down", 18, width: 28), text(L("The files cannot be kept yet when the new format is NTFS."))])])
        }
        let tick = ActionButton(checkboxWithTitle: L("Keep the files"), target: nil, action: #selector(ActionButton.fire))
        tick.target = tick
        tick.controlSize = .large
        tick.state = keeps ? .on : .off
        tick.run = { [unowned self] in
            keeps.toggle()
            showConsent(shown ?? d, job)
        }
        let words = L("The app copies them to this Mac, checks the copy, formats the disk, returns them and checks every file once more.")
        return box([
            column([tick, text(words, 12), text(L("The files take \(bytes(used)), this Mac has \(bytes(work.room())) available."), 12)], spacing: 5)
        ])
    }

    func showKeeping(_ d: Disk, _ job: Job) {
        guard let p = job.source(d), let purpose = job.purpose, let keep = keepBox(d, job) else { return }
        turn(.consent, d)
        consent = job
        let name = purpose.format.name
        // A loader for starting a computer may lie outside the files; macOS says nothing of that, and without a password it cannot be seen.
        let gone = job.place == nil ? L("Not carried over: the trash, earlier versions of documents, hidden partitions. A computer will not start from this disk.") : L("Not carried over: the trash and earlier versions of documents.")
        var will = [L("The same files, \(name). \(purpose.title)."), gone]
        if let place = job.place, d.partitions.contains(where: { $0.start != place }) {
            will[1] += " " + L("The other partitions and their files will not change.")
        }
        var body = [
            heading(L("Another format for “\(p.name)”"), L("Check that this is the right disk.")), diskBox(d),
            sides(d, job, [told(p, named: d.partitions.count > 1)], will, kept: p.used), keep,
        ]
        let reads = Known.shared.mustRead(d)
        if p.format == .ntfs {
            let why = L("On an NTFS disk macOS shows some files wrong and says nothing. The app reads the list of files itself, so that none is lost.")
            body.append(passwordBox(why, twice: reads))
        } else if reads {
            body.append(passwordBox(L("The app first reads the partition table to see that nothing is hidden in the free space.")))
        }
        // No Return key on purpose: pressed twice, it would leave this page unread.
        let go = button(L("Change Format")) { [unowned self] in showKeepWork(d, job) }
        go.bezelColor = .controlAccentColor
        show(
            body, left: [button(L("Back")) { [unowned self] in showChoice(shown ?? d, target, purpose, name: job.typed) }],
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, go])
    }

    // MARK: The work

    /// The list of steps with a mark at each, and one bar for the step that goes on now.
    private func steps(_ all: [(KeepStep, String)]) -> (NSView, Moved) {
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.maxValue = 1
        let marks = all.map { _ in symbol("circle", 15, .tertiaryLabelColor, width: 24) }
        let names = all.map { label($0.1, 13, .regular, .secondaryLabelColor) }
        let list = column(zip(marks, names).map { row([$0, $1, spacer()]) } + [bar], spacing: 8)
        let moved: Moved = { step, part in
            for (i, s) in all.enumerated() {
                let state = s.0.rawValue - step.rawValue
                marks[i].image = NSImage(
                    systemSymbolName: state < 0 ? "checkmark.circle.fill" : state == 0 ? "arrow.right.circle.fill" : "circle", accessibilityDescription: nil)
                marks[i].contentTintColor = state < 0 ? .systemGreen : state == 0 ? .controlAccentColor : .tertiaryLabelColor
                names[i].textColor = state == 0 ? .labelColor : .secondaryLabelColor
            }
            // Neither the list nor formatting tells how much of it is done.
            bar.isIndeterminate = step == .list || step == .format
            if bar.isIndeterminate { bar.startAnimation(nil) } else { bar.stopAnimation(nil) }
            bar.doubleValue = part
        }
        return (list, moved)
    }

    func showKeepWork(_ d: Disk, _ job: Job) {
        turn(.work, d)
        let stop = Stop()
        let (list, moved) = steps([
            (.list, L("Reading the list of files")), (.copy, L("Copying the files to this Mac")), (.check, L("Checking the copy")),
            (.format, job.isSize ? L("Changing the size") : L("Creating \(job.purpose!.format.name)")), (.back, L("Returning the files to the disk")),
            (.last, L("Checking every file on the disk")),
        ])
        let words = text(" ", 12)
        let promise = text(L("Until the disk is formatted you can stop the work: nothing on it will change."), 12)
        let end = button(L("Stop")) { stop.ask() }
        show(
            [
                heading(job.isSize ? L("Changing the size of “\(job.name)”") : L("Changing the format of “\(job.source(d)?.name ?? d.name)”"), L("Do not disconnect the disk until the work is done.")),
                box([list]), words, promise,
            ], right: [end])
        work.keep(
            d, job, stop, { words.stringValue = $0 },
            { step, part in
                moved(step, part)
                if step.rawValue >= KeepStep.format.rawValue, end.isEnabled {
                    end.isEnabled = false
                    promise.stringValue = L("All files are on this Mac and stay here until every one of them is checked on the disk.")
                }
            }
        ) { [unowned self] error, now in
            ended(error, now, d, job)
        }
    }

    private func ended(_ error: Error?, _ now: [Disk], _ old: Disk, _ job: Job) {
        disks = now
        waiting = work.waiting()
        let here = now.first { $0.id == old.id }
        if error == nil, here == nil { return showBack(nil, L("Every one of them has been checked.")) }
        func refused(_ title: String, _ words: String) {
            turn(.result, here)
            let close = primary(button(L("Close")) { [unowned self] in if let here { showDisk(shown ?? here) } else { start() } })
            message("exclamationmark.triangle.fill", .systemOrange, title, words + " " + L("Nothing on the disk has changed.") + onlyRead(here, job), [close])
        }
        let title = job.isSize ? L("The size has not been changed") : L("The format has not been changed")
        if case Trouble.busy = error ?? Trouble.gone, !onlyRead(here, job).isEmpty { return refused(title, L("Another program uses the disk.")) }
        if case Trouble.odd = error ?? Trouble.gone, job.place == nil {
            return refused(title, L("There is something on the disk that macOS does not show: a hidden or damaged partition. The files of such a disk cannot be kept. Copy them to another place yourself, then format the whole disk."))
        }
        guard let e = error as? KeepTrouble else { return finished((error as? Trouble) ?? error.map { _ in .failed(nil) }, old, job, kept: true) }
        switch e {
        case .stopped:
            if !onlyRead(here, job).isEmpty { refused(title, L("The work has been stopped.")) } else if let here { showDisk(here) } else { start() }
        case .waiting(let kept, let problem): showKept(kept, problem)
        case .obstacles(let all, let count): showObstacles(here, all, count, job)
        case .noRoomHere(let n): refused(L("Not enough room on this Mac"), n > 0 ? L("Free up \(bytes(n)) more and start again.") : L("Free up some room and start again."))
        case .noRoomThere(let n):
            refused(title, L("\(job.purpose!.format.name) keeps small files in large blocks: these files would take \(bytes(n)) more than there is on the disk."))
        case .noPermission:
            refused(
                title,
                L("macOS did not let the app read some of the files. Allow Silidisk the removable volumes in System Settings → Privacy & Security → Files & Folders and start again."))
        case .encrypted: refused(title, L("The disk is locked with a password, and in the new format anybody could open it. Copy the files yourself if this is what you want."))
        case .bitLocker: refused(title, L("Windows has locked this disk with BitLocker. This Mac sees only a small program on it, and the files behind the password would be lost. Copy them to another place in Windows first, or turn BitLocker off there."))
        case .snapshots:
            refused(
                title,
                L("The disk keeps snapshots, earlier states of the files, as Time Machine and other programs for backups make them. They cannot be carried over."))
        case .badCopy: refused(title, L("The copy on this Mac came out different from the files on the disk. Start again."))
        case .badList:
            refused(
                title,
                L("The whole list of files cannot be read: it is damaged, or the disk is failing. First copy what you can to another place. Then check the disk on a computer with Windows: This PC → Properties of the disk → Tools → Check."))
        case .unseen(let why):
            refused(title, why.words + " " + L("If there is no such computer, copy to this Mac what you see: “Change Files…” → “Copy to This Mac…”."))
        case .unread: refused(title, L("Some places of the disk cannot be read. Copy what you can to another disk before doing anything else."))
        }
    }

    /// While a program holds the disk, it cannot be connected for writing again. NTFS is always like that.
    private func onlyRead(_ d: Disk?, _ job: Job) -> String {
        guard let p = d.flatMap(job.source), p.format != .ntfs, let mount = p.mounts.first, (try? isReadOnly(mount)) == true else { return "" }
        return "\n\n" + L("For now the disk can only be read. Take it out and connect it again. If this does not help, the disk needs a check.")
    }

    private func showObstacles(_ d: Disk?, _ all: [Obstacle], _ count: Int, _ job: Job) {
        turn(.result, d)
        func why(_ o: Obstacle) -> String {
            switch o.why {
            case .packed: L("Windows keeps it in a way of its own, and it cannot be read on a Mac")
            case .link: L("A link made by Windows, it would not work in another format")
            case .encrypted: L("Encrypted by Windows")
            case .unreadable, .cloud: L("macOS cannot read it")
            case .unwritten, .changing: L("It could not be written")
            case .unseen: L("macOS does not show this file")
            case .special: L("Not a file with content")
            case .sameName: L("In \(job.purpose!.format.name) this name is the same as another one in the folder")
            case .tooLarge: L("FAT32 takes files up to 4 GB")
            case .tooDeep: L("The path to it is too long")
            case .tooMany: L("FAT32 cannot take so many files in one folder")
            case .attributes: L("It has tags or other additions that cannot be carried over")
            case .name: L("This Mac does not take such a name")
            }
        }
        show(
            [
                heading(
                    L("Not all files can be kept"),
                    L("Nothing on the disk has changed. Remove or rename these files, or copy them to another place, and start again.") + onlyRead(d, job))
            ] + rows(all.map { ($0.path, why($0)) }, count),
            right: [primary(button(L("Close")) { [unowned self] in if let d { showDisk(shown ?? d) } else { start() } })])
    }

    /// Files with the reasons, and how many more there are.
    func rows(_ some: [(String, String)], _ count: Int) -> [NSView] {
        let rows = some.map { path, why in
            row([firstLine(symbol("exclamationmark.triangle.fill", 15, .systemOrange, width: 24)), column([label(path, 13, .medium), text(why, 12)], spacing: 1)], .top)
        }
        return [box(rows)] + (count > some.count ? [text(L("And \(count - some.count) more."))] : [])
    }

    // MARK: Files waiting on this Mac

    func showKept(_ k: Kept, _ problem: KeepTrouble.Problem? = nil) {
        turn(.kept, nil)
        (kept, self.problem) = (k, problem)
        let reveal = button(L("Show in Finder")) { [unowned self] in work.reveal(k.inside) }
        let title = L("The files of “\(k.name)” are on this Mac")
        guard k.isReadable else {
            return message(
                "tray.full.fill", .systemOrange, title,
                L("The note about these files cannot be read, and the app does not know which disk they are from. Copy them from the folder yourself. When you need nothing more from here, throw the folder away in Finder."),
                [primary(reveal)])
        }
        let homes = k.homes(disks)
        if case .files(let some, let count) = problem, homes.count == 1 { return showUnreturned(k, homes[0], some, count, reveal) }
        var words = L("The work was interrupted. All files are here, \(k.files) of them, \(bytes(k.bytes)): the copy was checked before the disk was formatted.")
        switch problem {
        case .stranger(let file):
            words = L("The disk has files already, and “\(file)” is not among them or is not the same as here. Nothing has been written to it. If this is another disk, connect the right one. If it is the right one, first copy everything from it to another place: the files there may be newer than here. Then format it without the tick “Keep the files” and try again.")
        case .closed: words = L("macOS does not connect the disk for writing. It may still be checking it: wait a few minutes and try again. If this does not help, the disk is damaged, and formatting on its own page makes it good again, but first look whether there is anything new on it. All files are here, \(k.files) of them.")
        case .noRoom: words = L("The files do not fit on the disk: something else takes the room, or the new format needs more of it. Free up some room and try again.")
        case .busy: words = L("Another program keeps the disk busy, and the app could not connect it once more to check the files. Close that program and try again.")
        case .noPermission: words = L("macOS did not let the app read some of the files. Allow Silidisk the removable volumes in System Settings → Privacy & Security → Files & Folders and start again.")
        case .files, .notFormatted, .other, nil: break
        }
        // NTFS is only known to be of no use after an attempt: until the disk is formatted all files may still be on it.
        let ready = homes.count == 1 && k.place(homes[0])?.format?.purpose != nil && problem != .notFormatted
        let way = homes.count == 1 && !ready ? k.room(on: homes[0]) : nil
        let what =
            homes.isEmpty
            ? L("Connect the same disk, and the app will return them. The copy goes away when every file has been checked on the disk.")
            : homes.count > 1
                ? L("Several connected disks look the same. Leave only the one these files are from.")
                : ready
                    ? L("The app can return them to this disk. The copy goes away when every file has been checked there.")
                    : way == nil
                        ? L("There is no place left on the disk for these files. Take them from the folder yourself.")
                    : way!.problem ?? L("There is nowhere on the disk to put the files yet. The button below opens the page for that: choose any format but NTFS. After that come back here.")
        let act: ActionButton =
            way.map { way in button(way.title) { [unowned self] in showChoice(homes[0], way.target) } }
            ?? button(L("Return to the Disk")) { [unowned self] in showReturn(k, homes[0]) }
        act.isEnabled = ready || way != nil && way!.problem == nil
        let which = homes.count == 1 ? diskBox(homes[0]) : nil
        which?.widthAnchor.constraint(equalToConstant: 420).isActive = true
        message(
            "tray.full.fill", problem == nil ? .controlAccentColor : .systemOrange, title, words + "\n\n" + what, [reveal, primary(act)],
            extra: which.map { [$0] } ?? [])
    }

    /// Some of them could not go back; whatever the person does now, only the folder on this Mac has them all.
    private func showUnreturned(_ k: Kept, _ d: Disk, _ some: [Unreturned], _ count: Int, _ reveal: ActionButton) {
        func why(_ w: Unreturned.Why) -> String {
            switch w {
            case .changed: L("On the disk it is not the same as here: somebody has changed it, or the disk is failing. Move it from the disk to another place and try again")
            case .damaged: L("The copy on this Mac has been damaged since it was checked")
            case .refused: L("macOS does not let it be written to this disk")
            }
        }
        show(
            [
                heading(
                    L("Not all files are back on “\(d.name)”"),
                    L("The others are there, and every one of them has been checked. These, \(count) in all, are only in the folder on this Mac: do not throw it away until you have taken them.")),
            ] + rows(some.map { ($0.path, why($0.why)) }, count),
            right: [reveal, primary(button(L("Try Again")) { [unowned self] in showReturn(k, d) })])
    }

    private func showReturn(_ k: Kept, _ d: Disk) {
        turn(.work, d)
        let (list, moved) = steps([(.back, L("Returning the files to the disk")), (.last, L("Checking every file on the disk"))])
        moved(.back, 0)
        show([heading(L("Returning the files of “\(k.name)”"), L("Do not disconnect the disk until the work is done.")), box([list])])
        work.back(k, d, moved) { [unowned self] error, now in
            disks = now
            waiting = work.waiting()
            if let error {
                guard waiting.contains(where: { $0.folder == k.folder }) else { return start() }  // thrown away in Finder
                if case .waiting(_, let problem) = error as? KeepTrouble { return showKept(k, problem) }
                return showKept(k, .other)
            }
            showBack(now.first { $0.id == d.id }, L("Every one of them has been checked, \(k.files) in all."))
        }
    }

    /// The disk may have been taken out right after that.
    private func showBack(_ d: Disk?, _ words: String) {
        turn(.result, d)
        let done = primary(button(L("Done")) { [unowned self] in if let d { showDisk(shown ?? d) } else { start() } })
        message("checkmark.circle.fill", .systemGreen, L("All files are back on the disk"), words, [done])
    }
}

extension Kept {
    /// What to do with the disk so that there is room for the files, and nothing else on it changes.
    func room(on d: Disk) -> (title: String, target: Browser.Target, problem: String?)? {
        if d.table == .none || start == nil && d.partitions.count < 2 { return (L("Format Disk…"), .disk, nil) }
        if let p = place(d) { return (L("Format…"), .partition(p), nil) }
        return d.gaps.first { covers($0.start, $0.size) }.map { (L("Create Partition…"), .gap($0), d.problem($0)) }
    }
}
