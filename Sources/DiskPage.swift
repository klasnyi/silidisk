import AppKit

/// The page of a disk: its partitions side by side, one of them chosen, and what can be done with that one.
extension Browser {
    func showDisk(_ d: Disk) { showDisk(d, nil) }

    /// The disk may have changed or gone since the page before was made. `naming`: the name of the chosen partition is being typed.
    /// `focus`: it was chosen from the keyboard, which goes on from there.
    func showDisk(_ old: Disk, _ n: Notice?, naming: Bool = false, focus: Bool = false) {
        guard let d = disks.first(where: { $0.id == old.id }) else { return start() }
        if shown?.id != d.id, !d.pieces.contains(where: { $0.start == place }) { place = nil }
        turn(naming ? .choice : .disk, d)
        notice = n
        let pieces = d.pieces
        let chosen = pieces.firstIndex { $0.start == place } ?? pieces.firstIndex { $0.partition != nil } ?? 0
        let piece = pieces.indices.contains(chosen) ? pieces[chosen] : nil
        let alone = pieces.count < 2
        if naming, let p = piece?.partition { target = .partition(p) }
        let eject = d.locked || naming ? [] : [button(L("Eject"), symbol: "eject.fill") { [unowned self] in self.eject(d) }]
        var body: [NSView] = [header(d, alone ? piece?.partition.map { nameView(d, $0, 22, naming) } : nil, eject)]
        if let n { body.append(noticeBox(d, n)) }
        let bar = DiskBar(pieces, chosen: alone ? nil : chosen) { [unowned self] i, twice, keyboard in
            guard page == .disk || naming && page == .choice else { return }
            let p = pieces[i].partition
            if twice { if let p, page == .disk { openAny(d, p) } } else if i != chosen || naming {
                place = pieces[i].start
                showDisk(d, nil, focus: keyboard)
            }
        }
        body.append(bar)
        var drop: (([String]) -> Void)?
        switch piece {
        case .partition(let i, let p):
            body.append(box([partitionCard(d, i, p, alone, naming)]))
            if !naming, d.changes(p) { drop = { [unowned self] in openFiles(d, p, adding: $0) } }
        case .gap(let g): body.append(box([gapCard(d, g)]))
        case nil: body.append(box([bareCard(d)]))
        }
        if d.locked {
            body.append(box([row([symbol("lock.fill", 18, width: 28), text(d.kind == .builtIn ? L("The built-in disk of this Mac. It can’t be ejected or erased.") : L("This Mac has started up from this disk. It can’t be ejected or erased."), 13, .labelColor)])]))
        } else if let why = limits(d) {
            body.append(box([text(why)]))
        }
        if drop != nil {
            body.append(row([symbol("square.and.arrow.down", 13, width: 18), text(L("To add files, drag them here."), 12)], spacing: 6))
        }
        show(body, drop: drop)
        if focus { view.window?.makeFirstResponder(bar.button(chosen)) }
    }

    /// Why less can be done with this disk than with others.
    private func limits(_ d: Disk) -> String? {
        d.raid ? Format.raid.note
            : d.isOpened ? L("While a partition is unlocked, the sizes, formats and names of the partitions on this disk can’t be changed. Lock it first.")
            : !d.writable ? L("The disk is write-protected. If it has a lock switch, move the switch and connect the disk again.")
            : d.logical ? L("Individual partitions can’t be changed: the disk has logical partitions.") : nil
    }

    // MARK: The name

    private func mayRename(_ d: Disk, _ p: Partition) -> Bool { !d.locked && d.writable && !d.isOpened && p.canBeRenamed }

    /// A click on the name makes a field of it, in the same place.
    private func nameView(_ d: Disk, _ p: Partition, _ size: CGFloat, _ naming: Bool) -> NSView {
        guard naming, let purpose = p.format?.purpose else {
            let name = size > 20 ? d.name : p.name
            guard mayRename(d, p) else { return label(name, size, size > 20 ? .bold : .semibold) }
            let b = button(name, symbol: "pencil") { [unowned self] in showDisk(d, nil, naming: true) }
            b.isBordered = false
            b.contentTintColor = .labelColor
            b.font = .systemFont(ofSize: size, weight: size > 20 ? .bold : .semibold)
            b.imagePosition = .imageTrailing
            b.imageHugsTitle = true
            b.symbolConfiguration = .init(pointSize: 13, weight: .regular)
            b.alignment = .left
            b.lineBreakMode = .byTruncatingMiddle
            b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            b.setAccessibilityLabel(L("New name of the partition “\(p.name)”"))
            return row([b, spacer()], spacing: 0)
        }
        let field = nameField(p.label, L("Partition name"), width: 220)
        let hint = text("", 12)
        let rename = primary(button(L("Rename")) { [unowned self] in showWork(shown ?? d, .rename(p, field.stringValue)) })
        let cancel = button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }
        cancel.keyEquivalent = "\u{1b}"
        func check() {
            let problem = purpose.nameProblem(field.stringValue)
            rename.isEnabled = problem == nil && purpose.diskName(field.stringValue) != p.label
            hint.stringValue = problem ?? (p.format == .ntfs ? L("Administrator password required") : L("The files won’t change."))
            hint.textColor = problem == nil ? .secondaryLabelColor : .systemRed
        }
        field.changed = check
        check()
        DispatchQueue.main.async { [weak field] in field?.window?.makeFirstResponder(field) }
        return column([row([field, cancel, rename, spacer()], spacing: 8), hint], spacing: 5)
    }

    // MARK: What is chosen

    private func partitionCard(_ d: Disk, _ i: Int, _ p: Partition, _ alone: Bool, _ naming: Bool) -> NSView {
        let note: (String) -> NSView = { text($0) }
        var words: [NSView] = []
        switch p.format {
        case _ where p.isDisguised:
            words = [label(L("Protected by BitLocker"), 13, .semibold), note(L("The partition is encrypted in Windows. Until it’s unlocked, only a Windows utility is visible, the files aren’t available."))]
        case nil where p.isOpened:
            words = [label(L("The partition is unlocked, but macOS can’t read its format"), 13, .semibold), note(L("Connect the disk to the computer where it was used."))]
        case nil where p.guess == .windows:
            words = [label(L("The partition may be protected by BitLocker"), 13, .semibold), note(L("macOS can’t read its format. If the disk was encrypted in Windows, unlock it with the password."))]
        case nil where p.guess == .linux:
            words = [label(L("Linux partition"), 13, .semibold), note(L("macOS doesn’t open such partitions, Silidisk doesn’t support them yet. Connect the disk to the device where it was used."))]
        case nil:
            words = [
                label(L("Unrecognized format. There may be files on the disk"), 13, .semibold),
                note(L("The disk may have been formatted on another device, encrypted or damaged. Before you change the format, check it where it was used.")),
            ]
        case .raid: words = [label(L("The partition is part of a RAID set"), 13, .semibold)]
        case let format?:
            if !alone { words.append(nameView(d, p, 15, naming)) }
            words.append(text(p.used.map { L("\(bytes($0)) used, \(bytes(p.free!)) available") } ?? L("The partition isn’t mounted, the used space is unknown"), 13, .labelColor))
            if p.isShort, offersSize(d, p) {
                words.append(text(L("Only \(bytes(p.length!)) of this partition is available in Windows and macOS: a size change wasn’t completed or was made by another app. The files have been kept. To get the rest back, click “Change Partition Size…”."), 13, .labelColor))
            }
            let changes = d.changes(p)
            words.append(
                note(
                    p.isOpened
                        ? L("Format: \(format.name). Unlocked (BitLocker).") + " "
                            + (changes ? L("The partition is available in Finder only while Silidisk is open, and only for reading. Writing is done by Silidisk.")
                                : L("The disk is write-protected. It’s available only while Silidisk is open, and only for reading. If it has a lock switch, move the switch and connect the disk again."))
                        : format == .ntfs && !changes ? L("Format: NTFS. For Windows. Read-only.") : format.note))
        }
        let all = column(words, spacing: 4)
        let buttons = naming ? [] : actions(d, p, alone)
        if !buttons.isEmpty {
            let below = row(buttons + [spacer()], spacing: 8)
            all.addArrangedSubview(below)
            below.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true
            all.setCustomSpacing(12, after: words.last!)
        }
        guard !alone || p.format == nil || p.isDisguised else { return all }
        let sign = p.format == nil ? "questionmark.circle.fill" : p.isDisguised ? "lock.fill" : "circle.fill"
        return row([firstLine(symbol(sign, sign == "circle.fill" ? 11 : 17, DiskBar.color(i, p), width: 18)), all], .top)
    }

    /// One main button, and the rest in a menu: what takes the files away is never beside what opens them.
    private func actions(_ d: Disk, _ p: Partition, _ alone: Bool) -> [NSView] {
        var buttons: [NSView] = []
        let inFinder = { [unowned self] in open(p) }
        if p.format != nil, p.format != .raid, !p.isDisguised {
            buttons.append(primary(button(L("Open")) { [unowned self] in openAny(d, p) }))
            if d.changes(p) { buttons.append(button(L("Open in Finder"), inFinder)) }
        }
        let unlock = { [unowned self] in showSecret(d, p) }
        let mayUnlock = !d.locked && p.mayBeLocked, seldom = p.format != nil && !p.isDisguised || p.guess == .linux
        if mayUnlock, !seldom { buttons.append(primary(button(L("Unlock…"), unlock))) }
        if p.isOpened { buttons.append(button(L("Lock")) { [unowned self] in closeLocked(d, p) }) }
        var changing: [ActionItem] = [], erasing: [ActionItem] = []
        if mayUnlock, seldom { changing.append(ActionItem(L("Unlock…"), unlock)) }
        if mayRename(d, p) { changing.append(ActionItem(L("Rename…")) { [unowned self] in showDisk(d, nil, naming: true) }) }
        if offersSize(d, p) {
            let divides = alone && !p.isShort
            changing.append(
                ActionItem(divides ? L("Divide Disk…") : L("Change Partition Size…")) { [unowned self] in showSize(d, p, size: divides ? p.size / 2 / Gap.step * Gap.step : nil) })
        }
        if d.formats {
            // The only partition: the whole disk becomes the same, and with the right table.
            let what: Target? = alone ? .disk : d.divisible ? .partition(p) : nil
            if let what {
                if p.format != nil, !p.isDisguised { changing.append(ActionItem(L("Change Format…")) { [unowned self] in showChoice(d, what) }) }
                erasing.append(ActionItem(alone ? L("Erase All Files…") : L("Erase Partition Files…"), danger: true) { [unowned self] in eraseFiles(d, what) })
            }
            if !alone {
                if d.divisible { erasing.append(ActionItem(L("Delete Partition…"), danger: true) { [unowned self] in showConsent(d, .delete(p)) }) }
                erasing.append(eraseDisk(d))
            }
        }
        return buttons + more([changing, erasing])
    }
    private func more(_ groups: [[ActionItem]]) -> [NSView] {
        let all = groups.filter { !$0.isEmpty }
        return all.isEmpty ? [] : [MoreButton(all)]
    }
    private func eraseDisk(_ d: Disk) -> ActionItem {
        ActionItem(L("Erase Whole Disk…"), danger: true) { [unowned self] in eraseFiles(d, .disk) }
    }

    private func gapCard(_ d: Disk, _ g: Gap) -> NSView {
        let problem = d.divisible ? d.problem(g) : nil
        var buttons: [NSView] = []
        if d.divisible, problem == nil { buttons.append(primary(button(L("Create Partition…")) { [unowned self] in showChoice(d, .gap(g)) })) }
        if d.formats { buttons += more([[eraseDisk(d)]]) }
        let all = column(
            [label(L("Free space, \(bytes(g.size))"), 15, .semibold), text(problem ?? L("macOS found no partitions here. To store files, create a partition."))]
                + (buttons.isEmpty ? [] : [row(buttons + [spacer()], spacing: 8)]), spacing: 4)
        if let last = all.arrangedSubviews.last, !buttons.isEmpty { all.setCustomSpacing(12, after: all.arrangedSubviews[all.arrangedSubviews.firstIndex(of: last)! - 1]) }
        return row([firstLine(symbol("circle.dashed", 13, .secondaryLabelColor, width: 18)), all], .top)
    }

    /// Neither a partition nor a free place that could be shown.
    private func bareCard(_ d: Disk) -> NSView {
        column([text(L("macOS found no partitions on this disk."), 13, .labelColor)] + (d.formats ? [row([button(L("Change Format…")) { [unowned self] in showChoice(d, .disk, keeps: false) }, spacer()])] : []), spacing: 10)
    }

    // MARK: Opening and erasing

    /// Where its files can be changed: for NTFS and unlocked disks that is the page of this app, for the others Finder.
    func openAny(_ d: Disk, _ p: Partition) {
        guard p.format != nil, p.format != .raid, !p.isDisguised else { return }
        if d.changes(p) { openFiles(d, p) } else { open(p) }
    }

    /// The format and the name stay, only the files go. Where they cannot stay, the person chooses them first: the app makes no Mac OS Extended and no old FAT.
    func eraseFiles(_ asked: Disk, _ asks: Target) {
        guard let d = disks.first(where: { $0.id == asked.id }) else { return start() }
        target = asks
        keeps = false
        let p: Partition? = if case .partition(let x) = asks { x } else { asks == .disk && d.pieces.count == 1 ? d.partitions.first : nil }
        if let p, let purpose = p.format?.purpose, !p.isDisguised {
            let name = purpose.nameProblem(p.label) == nil ? p.label : purpose.anyName
            let job: Job = asks == .disk ? .erase(purpose, name) : .format(p, purpose, name)
            if purpose.format == p.format, job.suits(d) { return showConsent(d, job) }
            return showChoice(d, asks, purpose, keeps: false)
        }
        showChoice(d, asks, keeps: false)
    }
}

extension Disk {
    /// The files of this partition are opened by the app itself: macOS only reads them.
    func changes(_ p: Partition) -> Bool { !locked && writable && p.format != nil && !p.isDisguised && (p.format == .ntfs || p.isOpened) }
    /// The whole of it may be formatted.
    var formats: Bool { !locked && writable && !raid && !isOpened }
}

extension Disk.Piece {
    var partition: Partition? { if case .partition(_, let p) = self { p } else { nil } }
}
