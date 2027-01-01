import AppKit

/// The size of a partition: how small and how large it may be, the disk now and after, and what will happen to the files.
extension Browser {
    /// How small the partition may be, as far as it can be told without a password: the files, a little for the disk itself, whole megabytes.
    func least(_ p: Partition, _ needed: Int64 = 0) -> Int64 {
        let used = p.used ?? p.size
        let some = max(needed, used + used / 50 + (p.format == .ntfs ? 16 << 20 : 64 << 20))
        return min(p.size, max(Gap.least, (some + Gap.step - 1) / Gap.step * Gap.step))
    }

    /// Whether there is anything to choose.
    func offersSize(_ d: Disk, _ p: Partition) -> Bool {
        d.divisible && !p.isOpened && !p.isDisguised && d.canResize(p) && (![.exFAT, .fat32].contains(p.format) || p.canKeep) && (least(p) < p.size || d.most(p) > p.size || p.isShort)
    }

    /// `known`: how small it may be, when somebody has told it for certain.
    func showSize(_ asked: Disk, _ asks: Partition, least known: Int64? = nil, size chosen: Int64? = nil) {
        guard let d = disks.first(where: { $0.id == asked.id }), let p = d.partitions.first(where: { $0.start == asks.start }), offersSize(d, p),
            let format = p.format, let purpose = format.purpose
        else { return start() }
        turn(.choice, d)
        target = .partition(p)
        let (least, most) = (known.map { max(Gap.least, min($0, p.size)) } ?? least(p), d.most(p))
        let field = SizeField(most, least: least, now: chosen.map { max(least, $0) } ?? p.size)
        let hint = text("", 12), way = text("", 12)
        let place = NSView()
        let byMac = format == .apfs || format == .hfs
        let go = button(L("Change Size")) {}
        var agreed = format != .ntfs
        func job() -> Job? { field.size.map { .resize(p, $0) }.flatMap { $0.suits(d) ? $0 : nil } }
        let why: String
        switch true {
        case known == nil && p.used == nil: why = L("It cannot be smaller: the partition is not connected, and nobody knows how much its files need.")
        case format == .ntfs && known == nil: why = L("At least about \(bytes(least > 10_000_000_000 ? (least + 999_999_999) / 1_000_000_000 * 1_000_000_000 : least)): so much the files need. The app knows it exactly after the password, before anything is changed.")
        case least == Gap.least: why = L("At least \(bytes(least)): the app makes no smaller partitions.")
        case byMac: why = L("At least \(bytes(least)): so much its files and earlier states of them need.")
        case format == .ntfs: why = L("At least \(bytes(least)).")
        default: why = L("At least \(bytes(least)): so much the files need.")
        }
        let limit = most > p.size ? L("At most \(bytes(most)), with the free space behind it.") : d.after(p) == nil ? L("It cannot be larger: there is no free space of \(bytes(Gap.least)) or more right behind it.")
            : L("It cannot be larger: Windows takes no larger partitions with blocks of \(bytes(p.block ?? 0)).")
        let others = d.partitions.count > 1
        let beside = others ? " " + L("The other partitions are disconnected meanwhile, their files will not change.") : ""
        let (smaller, larger) = (
            L("The files stay on the disk: the app moves those that lie in the part to be cut off. Every one of them is read again in its new place. If the power goes in the middle, connect the disk to this Mac first, not to a computer with Windows.") + beside,
            L("The files stay where they are. If the power goes in the middle, connect the disk to this Mac first, not to a computer with Windows.") + beside
        )
        func check() {
            let now = job()
            let wrong = field.size == nil
            if format == .ntfs { way.stringValue = (field.size ?? 0) > p.size || p.isShort && field.size == p.size ? larger : smaller }
            hint.stringValue =
                wrong ? L("The size is from \(bytes(least)) to \(bytes(most)).")
                : field.size != p.size && now == nil ? purpose.problem(d, part: field.size) ?? why + " " + limit : why + " " + limit
            hint.textColor = wrong || field.size != p.size && now == nil ? .systemRed : .secondaryLabelColor
            go.isEnabled = now != nil && agreed
            place.subviews.forEach { $0.removeFromSuperview() }
            let after = field.size.map { size in now.map { sides(d, $0, [told(p, named: false)], words(d, p, size), kept: p.used) } }
            if let after = after ?? nil { pin(after, to: place, NSEdgeInsets()) } else { pin(DiskBar(d.pieces), to: place, NSEdgeInsets()) }
        }
        var body: [NSView] = [
            heading(L("The size of “\(p.name)”"), L("\(format.name), \(bytes(p.size)). Check that this is the right disk.")), diskBox(d),
            box([column([row([label(L("New size"), 13, .semibold), field], spacing: 24), hint], spacing: 6)]), place,
        ]
        if p.isShort {
            body.insert(box([text(L("Windows and macOS see only \(bytes(p.length ?? 0)) of this partition: a change of its size was not finished, or another program left it so. The files are there. Choose a size."), 12)]), at: 2)
        }
        switch format {
        case .ntfs:
            let tick = ActionButton(checkboxWithTitle: L("Important files are copied to another place"), target: nil, action: #selector(ActionButton.fire))
            tick.target = tick
            tick.controlSize = .large
            tick.run = { [unowned tick] in
                agreed = tick.state == .on
                check()
            }
            body.append(
                box([
                    column(
                        [
                            way, tick,
                        ], spacing: 9)
                ]))
            body.append(passwordBox(L("Only an administrator may write to NTFS.")))
        case .exFAT, .fat32:
            body.append(
                box([
                    text(L("macOS cannot change the size of \(format.name). The app copies the files to this Mac, checks the copy, makes the partition anew, returns them and checks every file once more. The files take \(bytes(p.used ?? 0)), this Mac has \(bytes(work.room())) available.") + (others ? " " + L("The other partitions are disconnected at the beginning and once more when the files are copied. Do not open files on them meanwhile, or the work will be stopped. They will not change.") : ""), 12),
                    text(gone(p), 12),
                ]))
            // Whatever may be wrong with the table is known before the files are copied.
            let reads = d.table == .gpt || Known.shared.mustRead(d)
            body.append(passwordBox(
                    reads
                        ? L("At once, to read the partition table and see that nothing is hidden in the free space, and when the files are copied: the app changes the table itself.")
                        : L("When the files are copied: the app changes the partition table itself."), twice: reads))
        default:
            body.append(box([text(L("macOS does this itself. The files stay where they are.") + (others ? " " + L("The other partitions and their files will not change.") : ""), 12)]))
        }
        field.changed = check
        check()
        go.run = { [unowned self] in
            let now = shown ?? d
            guard let job = job()?.on(now), job.suits(now) else { return showSize(now, p, least: known) }
            if format == .exFAT || format == .fat32 { showKeepWork(now, job) } else { showWork(now, job) }
        }
        // No Return key on purpose, as with everything that changes files.
        go.bezelColor = .controlAccentColor
        show(body, right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, go])
        if byMac, known == nil {
            work.least(p) { [weak self] said in
                guard let self, page == .choice, target == .partition(p), let said else { return }
                let sure = self.least(p, said + said / 10)
                if sure != least { showSize(d, p, least: sure, size: field.size) }
            }
        }
    }

    /// What does not come back when the partition is made anew.
    private func gone(_ p: Partition) -> String {
        var all = [L("Not carried over: the trash and earlier versions of documents."), L("If an old computer starts from this partition, it will not any more.")]
        if p.nameAnew != p.label { all.append(L("The name will be “\(p.nameAnew)”: macOS cannot give it the one it has.")) }
        return all.joined(separator: " ")
    }
    private func words(_ d: Disk, _ p: Partition, _ size: Int64) -> [String] {
        [
            size < p.size ? L("Smaller by \(bytes(p.size - size)).")
                : size > p.size ? L("Larger by \(bytes(size - p.size)).") : L("All of it can be used again.")
        ] + (gap(d, p, size).map { [$0] } ?? [])
    }
    /// What will become of the place behind it, if that is not what a person expects.
    private func gap(_ d: Disk, _ p: Partition, _ size: Int64) -> String? {
        let free = d.most(p) - size
        guard size < p.size, free > 0 else { return nil }
        if free < Gap.least { return L("The free place will be too small for a partition, and it cannot be added back later: the app shows such places from \(bytes(Gap.least)).") }
        return d.table == .mbr && d.entries > 3
            ? L("There can be no new partition in the free place: the table of this disk takes four at most.") : nil
    }
}
