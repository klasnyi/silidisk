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
        d.divisible && !p.isDisguised && d.canResize(p) && (![.exFAT, .fat32].contains(p.format) || p.canKeep) && (least(p) < p.size || d.most(p) > p.size || p.isShort)
    }

    /// `known`: how small it may be, when somebody has told it for certain. `dividing`: the person wants two partitions instead of one.
    func showSize(_ asked: Disk, _ asks: Partition, least known: Int64? = nil, size chosen: Int64? = nil, dividing: Bool = false) {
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
        let go = button(dividing ? L("Divide Disk") : L("Change Size")) {}
        var agreed = format != .ntfs
        func job() -> Job? { field.size.map { .resize(p, $0) }.flatMap { $0.suits(d) ? $0 : nil } }
        let why: String
        switch true {
        case known == nil && p.used == nil: why = L("The partition can’t be reduced: it isn’t mounted, the size of its files is unknown.")
        case format == .ntfs && known == nil: why = L("Minimum size: about \(bytes(least > 10_000_000_000 ? (least + 999_999_999) / 1_000_000_000 * 1_000_000_000 : least)) (required for the files). The exact value will be known after the password is entered, before any changes are made.")
        case least == Gap.least: why = L("Minimum partition size in Silidisk: \(bytes(least)).")
        case byMac: why = L("Minimum size: \(bytes(least)) (required for the files and their previous versions).")
        case format == .ntfs: why = L("Minimum size: \(bytes(least)).")
        default: why = L("Minimum size: \(bytes(least)) (required for the files).")
        }
        let limit = most > p.size ? L("Maximum size: \(bytes(most)), including the free space after the partition.") : d.after(p) == nil ? L("To enlarge the partition, at least \(bytes(Gap.least)) of free space is required right after it.")
            : L("The partition can’t be enlarged: with a cluster size of \(bytes(p.block ?? 0)) Windows doesn’t support larger partitions.")
        let others = d.partitions.count > 1
        let beside = others ? " " + L("The other partitions will be temporarily unmounted. Their files won’t change.") : ""
        let (smaller, larger) = (
            L("The files stay on the disk. The files in the part being freed will be moved and verified. In case of a power failure, connect the disk to this Mac first, not to a Windows computer.") + beside,
            L("The files stay in place. In case of a power failure, connect the disk to this Mac first, not to a Windows computer.") + beside
        )
        func check() {
            let now = job()
            let wrong = field.size == nil
            if format == .ntfs { way.stringValue = (field.size ?? 0) > p.size || p.isShort && field.size == p.size ? larger : smaller }
            hint.stringValue =
                wrong ? L("Allowed size: from \(bytes(least)) to \(bytes(most)).")
                : field.size != p.size && now == nil ? purpose.problem(d, part: field.size) ?? why + " " + limit : why + " " + limit
            hint.textColor = wrong || field.size != p.size && now == nil ? .systemRed : .secondaryLabelColor
            go.isEnabled = now != nil && agreed
            go.bezelColor = go.isEnabled ? .controlAccentColor : nil  // No Return key on purpose, as with everything that changes files.
            place.subviews.forEach { $0.removeFromSuperview() }
            let after = field.size.map { size in now.map { sides(d, $0, [told(p, named: false)], words(d, p, size), kept: p.used) } }
            if let after = after ?? nil { pin(after, to: place, NSEdgeInsets()) } else { pin(DiskBar(d.pieces), to: place, NSEdgeInsets()) }
        }
        var body: [NSView] = [
            heading(dividing ? L("Divide the disk “\(p.name)”") : L("The size of “\(p.name)”"), L("\(format.name), \(bytes(p.size)). Make sure this is the right disk.")), diskBox(d),
            box([column([row([label(L("New size"), 13, .semibold), field], spacing: 24), hint], spacing: 6)]), place,
        ]
        if p.isShort {
            body.insert(box([text(L("Only \(bytes(p.length ?? 0)) of this partition is available in Windows and macOS: a size change wasn’t completed or was made by another app. The files have been kept. Choose a size."), 12)]), at: 2)
        }
        switch format {
        case .ntfs:
            let tick = ActionButton(checkboxWithTitle: L("Important files have been copied to another location"), target: nil, action: #selector(ActionButton.fire))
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
            body.append(passwordBox(L("It’s required to change an NTFS partition.")))
        case .exFAT, .fat32:
            body.append(
                box([
                    text(L("macOS can’t change the size of a partition in \(format.name). Silidisk copies the files to this Mac, verifies the copy, creates the partition again, returns the files and verifies them again. Size of the files: \(bytes(p.used ?? 0)). Available on this Mac: \(bytes(work.room())).") + (others ? " " + L("The other partitions will be unmounted at the start of the operation and after the files are copied. Don’t open files on them, otherwise the operation will be stopped. Their files won’t change.") : ""), 12),
                    text(gone(p), 12),
                ]))
            // Whatever may be wrong with the table is known before the files are copied.
            let reads = d.table == .gpt || Known.shared.mustRead(d)
            body.append(passwordBox(
                    reads
                        ? L("At the start, to check for hidden partitions, and after the files are copied, to change the map.")
                        : L("After the files are copied, to change the partition map."), twice: reads))
        default:
            body.append(box([text(L("The size is changed by macOS. The files stay in place.") + (others ? " " + L("The other partitions and their files won’t change.") : ""), 12)]))
        }
        field.changed = check
        check()
        go.run = { [unowned self] in
            let now = shown ?? d
            guard let job = job()?.on(now), job.suits(now) else { return showSize(now, p, least: known, dividing: dividing) }
            if format == .exFAT || format == .fat32 { showKeepWork(now, job) } else { showWork(now, job) }
        }
        show(body, right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, go])
        if byMac, known == nil {
            work.least(p) { [weak self] said in
                guard let self, page == .choice, field.window != nil, let said else { return }
                let sure = self.least(p, said + said / 10)
                if sure != least { showSize(d, p, least: sure, size: field.size, dividing: dividing) }
            }
        }
    }

    /// What does not come back when the partition is made anew.
    private func gone(_ p: Partition) -> String {
        var all = [L("Not kept: the Trash and previous versions of documents."), L("A computer won’t be able to start up from this partition.")]
        if p.nameAnew != p.label { all.append(L("The name will change to “\(p.nameAnew)”: macOS doesn’t support the current name.")) }
        return all.joined(separator: " ")
    }
    private func words(_ d: Disk, _ p: Partition, _ size: Int64) -> [String] {
        [
            size < p.size ? L("Decrease by \(bytes(p.size - size)).")
                : size > p.size ? L("Increase by \(bytes(size - p.size)).") : L("The full size of the partition will be available again.")
        ] + (gap(d, p, size).map { [$0] } ?? [])
    }
    /// What will become of the place behind it, if that is not what a person expects.
    private func gap(_ d: Disk, _ p: Partition, _ size: Int64) -> String? {
        let free = d.most(p) - size
        guard size < p.size, free > 0 else { return nil }
        if free < Gap.least { return L("The freed space will be too small for a new partition (minimum: \(bytes(Gap.least))), and it can’t be joined back.") }
        return d.table == .mbr && d.entries > 3
            ? L("A new partition can’t be created in the freed space: this disk can have up to four partitions.") : nil
    }
}
