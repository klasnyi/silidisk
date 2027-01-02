import AppKit

/// Another format with the files kept: the consent, the work step by step, what stands in the way, and files waiting on this Mac.
extension Browser {
    /// What becomes of the files when the format changes: whether they stay, what does not come back, and the passwords on the way.
    /// `keeping`: the person has come to change the format, not to erase.
    func filesBoxes(_ d: Disk, _ job: Job, keeping: Bool, _ changed: @escaping () -> Void) -> [NSView] {
        guard !job.isNew else { return [passwordNote(d, job)].compactMap { $0 } }
        guard let p = job.source(d), let purpose = job.purpose, let used = p.used else {
            return keeping ? [box([row([symbol("tray.and.arrow.down", 18, width: 28), text(L("The files can’t be kept: the partition isn’t mounted, or the disk has several partitions or volumes."))])])] : []
        }
        guard purpose != .windows else {
            return [box([row([symbol("tray.and.arrow.down", 18, width: 28), text(L("Keeping files when changing to NTFS isn’t supported yet."))])])]
        }
        let tick = ActionButton(checkboxWithTitle: L("Keep files"), target: nil, action: #selector(ActionButton.fire))
        tick.target = tick
        tick.controlSize = .large
        tick.state = keeps ? .on : .off
        tick.run = { [unowned self] in
            keeps.toggle()
            changed()
        }
        // A loader for starting a computer may lie outside the files; macOS says nothing of that, and without a password it cannot be seen.
        let gone = job.place == nil ? L("Not kept: the Trash, previous versions of documents, hidden partitions. A computer won’t be able to start up from this disk.") : L("Not kept: the Trash and previous versions of documents.")
        let words = L("Silidisk copies the files to this Mac, verifies the copy, formats the disk, returns the files and verifies them again.")
        guard keeps else { return [box([tick])] }
        let box = box([
            column([tick, text(words, 12), text(gone, 12), text(L("Size of the files: \(bytes(used)). Available on this Mac: \(bytes(work.room()))."), 12)], spacing: 5)
        ])
        let reads = Known.shared.mustRead(d)
        if p.format == .ntfs {
            return [box, passwordBox(L("macOS shows some NTFS files incorrectly, so Silidisk reads the list of files directly from the disk."), twice: reads)]
        }
        return [box] + (reads ? [passwordBox(L("It’s required to check the disk for hidden partitions."))] : [])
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
            (.list, L("Reading the list of files")), (.copy, L("Copying the files to this Mac")), (.check, L("Verifying the copy")),
            (.format, job.isSize ? L("Changing the size") : L("Creating \(job.purpose!.format.name)")), (.back, L("Returning the files to the disk")),
            (.last, L("Verifying the files on the disk")),
        ])
        let words = text(" ", 12)
        let promise = text(L("The operation can be stopped until formatting begins. The disk won’t change."), 12)
        let end = button(L("Stop")) { stop.ask() }
        show(
            [
                heading(job.isSize ? L("Changing the size of the partition “\(job.name)”") : L("Changing the format of “\(job.source(d)?.name ?? d.name)”"), L("Don’t disconnect the disk until the operation is complete.")),
                box([list]), words, promise,
            ], right: [end])
        work.keep(
            d, job, stop, { words.stringValue = $0 },
            { step, part in
                moved(step, part)
                if step.rawValue >= KeepStep.format.rawValue, end.isEnabled {
                    end.isEnabled = false
                    promise.stringValue = L("All files are on this Mac and won’t be deleted until they have been verified on the disk.")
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
        if error == nil, here == nil { return showBack(nil, L("All files have been verified.")) }
        func refused(_ title: String, _ words: String) {
            turn(.result, here)
            let close = primary(button(L("Close")) { [unowned self] in if let here { showDisk(shown ?? here) } else { start() } })
            message("exclamationmark.triangle.fill", .systemOrange, title, words + " " + L("No changes were made.") + onlyRead(here, job), [close])
        }
        let title = job.isSize ? L("The size hasn’t been changed") : L("The format hasn’t been changed")
        if case Trouble.busy = error ?? Trouble.gone, !onlyRead(here, job).isEmpty { return refused(title, L("Another app is using the disk.")) }
        if case Trouble.odd = error ?? Trouble.gone, job.place == nil {
            return refused(title, L("The disk has a hidden or damaged partition, so the files can’t be kept automatically. Copy them to another location manually, then change the format of the whole disk."))
        }
        guard let e = error as? KeepTrouble else { return finished((error as? Trouble) ?? error.map { _ in .failed(nil) }, old, job, kept: true) }
        switch e {
        case .stopped:
            if !onlyRead(here, job).isEmpty { refused(title, L("The operation was stopped.")) } else if let here { showDisk(here) } else { start() }
        case .waiting(let kept, let problem): showKept(kept, problem)
        case .obstacles(let all, let count): showObstacles(here, all, count, job)
        case .noRoomHere(let n): refused(L("Not enough space on this Mac"), n > 0 ? L("Free up \(bytes(n)) more and start again.") : L("Free up space and start again."))
        case .noRoomThere(let n):
            refused(title, L("In \(job.purpose!.format.name) these files take more space: the disk is short of \(bytes(n))."))
        case .noPermission:
            refused(
                title,
                L("No access to some of the files. Open System Settings → Privacy & Security → Files & Folders, allow Silidisk to access removable volumes and start again."))
        case .encrypted: refused(title, L("The disk is password-protected, and in the new format the files would be available without a password, so Silidisk doesn’t move them. If this is acceptable, copy the files manually."))
        case .bitLocker: refused(title, L("The disk is encrypted with BitLocker. Formatting would destroy the encrypted files. Copy them to another location in Windows or turn off BitLocker there."))
        case .snapshots:
            refused(
                title,
                L("The disk has snapshots made by Time Machine or another backup app. They can’t be transferred."))
        case .badCopy: refused(title, L("The copy on this Mac doesn’t match the files on the disk. Start again."))
        case .badList:
            refused(
                title,
                L("The list of files couldn’t be read completely: it’s damaged or the disk is failing. Copy the available files to another location, then check the disk in Windows: This PC → Properties → Tools → Check."))
        case .unseen(let why):
            refused(title, why.words + " " + L("If you don’t have such a computer, copy the available files: “Open” → “Copy to This Mac…”."))
        case .unread: refused(title, L("Part of the disk can’t be read. First of all, copy the available files to another disk."))
        }
    }

    /// While a program holds the disk, it cannot be connected for writing again. NTFS is always like that.
    private func onlyRead(_ d: Disk?, _ job: Job) -> String {
        guard let p = d.flatMap(job.source), p.format != .ntfs, let mount = p.mounts.first, (try? isReadOnly(mount)) == true else { return "" }
        return "\n\n" + L("The disk is read-only. Disconnect it and connect it again. If this doesn’t help, check the disk.")
    }

    private func showObstacles(_ d: Disk?, _ all: [Obstacle], _ count: Int, _ job: Job) {
        turn(.result, d)
        func why(_ o: Obstacle) -> String {
            switch o.why {
            case .packed: L("The file is stored in a special Windows format and can’t be read on a Mac")
            case .link: L("A Windows link, doesn’t work in other formats")
            case .encrypted: L("The file is encrypted in Windows")
            case .unreadable, .cloud: L("macOS couldn’t read the file")
            case .unwritten, .changing: L("Couldn’t be written")
            case .unseen: L("The file isn’t shown in macOS")
            case .special: L("The item isn’t a regular file")
            case .sameName: L("In \(job.purpose!.format.name) the name matches the name of another file in the folder")
            case .tooLarge: L("The file is larger than 4 GB, FAT32 doesn’t support such files")
            case .tooDeep: L("The path to the file is too long")
            case .tooMany: L("FAT32 doesn’t support this many files in one folder")
            case .attributes: L("The file has tags or other attributes that can’t be transferred")
            case .name: L("The name isn’t supported on a Mac")
            }
        }
        show(
            [
                heading(
                    L("Some files can’t be kept"),
                    L("No changes were made. Rename these files, delete them or move them to another location and start again.") + onlyRead(d, job))
            ] + rows(all.map { ($0.path, why($0)) }, count),
            right: (d != nil && !job.isSize && all.contains { [.tooLarge, .tooMany, .sameName].contains($0.why) } ? [button(L("Choose Another Format")) { [unowned self] in showChoice(shown ?? d!, target) }] : [])
                + [primary(button(L("Close")) { [unowned self] in if let d { showDisk(shown ?? d) } else { start() } })])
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
                L("The record of these files couldn’t be read, so it’s unknown which disk they are from. Copy the files from the folder manually. When you no longer need it, delete it in Finder."),
                [primary(reveal)])
        }
        let homes = k.homes(disks)
        if case .files(let some, let count) = problem, homes.count == 1 { return showUnreturned(k, homes[0], some, count, reveal) }
        var words = L("The operation was interrupted. All files have been saved on this Mac. Number of files: \(k.files), size: \(bytes(k.bytes)). The copy was verified before the disk was formatted.")
        switch problem {
        case .stranger(let file):
            words = L("The disk already has files, but the file “\(file)” is missing or differs from the copy. Nothing was written to the disk. If this is another disk, connect the right one. If it’s the same disk, first copy all files from it to another location: they may be newer than the copy. Then change the format of the disk with “Keep files” deselected and try again.")
        case .closed: words = L("macOS doesn’t mount the disk for writing. It may still be checking it: try again in a few minutes. If this doesn’t help, the disk is damaged and needs to be formatted. First copy any new files from it. All previous files have been saved on this Mac (total: \(k.files)).")
        case .noRoom: words = L("Not enough space on the disk: it’s taken by other data or the new format needs more. Free up space and try again.")
        case .busy: words = L("The files couldn’t be verified because another app is using the disk. Quit it and try again.")
        case .noPermission: words = L("No access to some of the files. Open System Settings → Privacy & Security → Files & Folders, allow Silidisk to access removable volumes and start again.")
        case .files, .notFormatted, .other, nil: break
        }
        // NTFS is only known to be of no use after an attempt: until the disk is formatted all files may still be on it.
        let ready = homes.count == 1 && k.place(homes[0])?.format?.purpose != nil && problem != .notFormatted
        let way = homes.count == 1 && !ready ? k.room(on: homes[0]) : nil
        let what =
            homes.isEmpty
            ? L("Connect this disk to return the files. The copy will be deleted after they have been verified on the disk.")
            : homes.count > 1
                ? L("Several identical disks are connected. Leave only the one the files were copied from.")
                : ready
                    ? L("The copy on this Mac will be deleted after the files have been returned and verified.")
                    : way == nil
                        ? L("Not enough space on the disk for these files. Copy them from the folder manually.")
                    : way!.problem ?? L("The disk has no suitable partition for the files. Click the button below, choose any format except NTFS and come back to this page.")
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
            case .changed: L("The file on the disk differs from the copy: it has been changed or the disk is failing. Move it from the disk to another location and try again")
            case .damaged: L("The copy on this Mac was damaged after it had been verified")
            case .refused: L("macOS doesn’t allow the file to be written to this disk")
            }
        }
        show(
            [
                heading(
                    L("Some files haven’t been returned to “\(d.name)”"),
                    L("The other files have been returned and verified. These files (\(count)) exist only in the folder on this Mac. Don’t delete the folder until you have copied them.")),
            ] + rows(some.map { ($0.path, why($0.why)) }, count),
            right: [reveal, primary(button(L("Try Again")) { [unowned self] in showReturn(k, d) })])
    }

    private func showReturn(_ k: Kept, _ d: Disk) {
        turn(.work, d)
        let (list, moved) = steps([(.back, L("Returning the files to the disk")), (.last, L("Verifying the files on the disk"))])
        moved(.back, 0)
        show([heading(L("Returning the files to “\(k.name)”"), L("Don’t disconnect the disk until the operation is complete.")), box([list])])
        work.back(k, d, moved) { [unowned self] error, now in
            disks = now
            waiting = work.waiting()
            if let error {
                guard waiting.contains(where: { $0.folder == k.folder }) else { return start() }  // thrown away in Finder
                if case .waiting(_, let problem) = error as? KeepTrouble { return showKept(k, problem) }
                return showKept(k, .other)
            }
            showBack(now.first { $0.id == d.id }, L("Files verified: \(k.files)."))
        }
    }

    /// The disk may have been taken out right after that.
    private func showBack(_ d: Disk?, _ words: String) {
        turn(.result, d)
        let done = primary(button(L("Done")) { [unowned self] in if let d { showDisk(shown ?? d) } else { start() } })
        message("checkmark.circle.fill", .systemGreen, L("All files have been returned to the disk"), words, [done])
    }
}

extension Kept {
    /// What to do with the disk so that there is room for the files, and nothing else on it changes.
    func room(on d: Disk) -> (title: String, target: Browser.Target, problem: String?)? {
        if d.table == .none || start == nil && d.partitions.count < 2 { return (L("Change Disk Format…"), .disk, nil) }
        if let p = place(d) { return (L("Change Format…"), .partition(p), nil) }
        return d.gaps.first { covers($0.start, $0.size) }.map { (L("Create Partition…"), .gap($0), d.problem($0)) }
    }
}
