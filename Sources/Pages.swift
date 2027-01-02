import AppKit

/// The steps of the work: what for, now and after, the work itself, the result.
extension Browser {
    /// What of the disk is meant.
    enum Target: Equatable {
        case disk, partition(Partition), gap(Gap)
    }

    func nameField(_ name: String, _ title: String, width: CGFloat = 240) -> NameField {
        let field = NameField(string: name)
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.delegate = field
        field.setAccessibilityLabel(title)
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    /// The format, the name and, for a free place, the size. `keeps`: the files are to stay, and then the work begins from this page;
    /// what erases them is asked about once more on the next one.
    func showChoice(_ asked: Disk, _ asks: Target, _ start: Purpose = .both, name oldName: String? = nil, keeps: Bool = true) {
        guard let d = disks.first(where: { $0.id == asked.id }) else { return self.start() }
        turn(.choice, d)
        target = asks
        self.keeps = keeps
        var chosen = start
        var radios: [ActionButton] = []
        var size: SizeField?
        var now: Format?  // what it is
        let table = text("", 12)
        let hint = text("", 12)
        let files = NSView()  // what becomes of them, and who asks for a password
        let next = button(L("Next")) {}
        let title = asks == .disk ? L("Disk name") : L("Partition name")
        let old: String
        let part: Int64?
        let about: String
        switch asks {
        case .disk:
            old = d.partitions.contains { $0.format == nil } || d.partitions.first?.label.isEmpty != false ? "" : d.name
            part = nil
            now = d.partitions.count == 1 ? d.partitions[0].format : nil
            about = L("“\(d.name)”, \(d.title)") + (now.map { ", " + $0.name } ?? "")
        case .partition(let p):
            old = p.format == nil ? "" : p.label
            part = d.room(p).0
            now = p.format
            about = L("The partition “\(p.name)”, \(bytes(p.size))") + (now.map { ", " + $0.name } ?? "") + ". " + d.title
        case .gap(let g):
            old = ""
            part = g.size
            size = SizeField(g.size)
            about = L("New partition on the disk “\(d.name)”") + ". " + d.title
        }
        // FAT32 takes only Latin letters. The person has not chosen the old name now, so it is not an error of theirs: it is changed for them.
        var own = oldName ?? old, isOwn = oldName != nil
        let field = nameField(own, title)
        func typed() -> String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? chosen.anyName : field.stringValue }
        func job() -> Job {
            switch asks {
            case .disk: .erase(chosen, typed())
            case .partition(let p): .format(p, chosen, typed())
            case .gap(let g): .create(g, size?.size ?? 0, chosen, typed())
            }
        }
        func stays() -> Bool { self.keeps && chosen != .windows && job().source(shown ?? d)?.used != nil }
        func check() {
            let wrongSize = size != nil && size!.size == nil
            let problem =
                wrongSize ? L("Allowed size: from \(bytes(Gap.least)) to \(bytes(part ?? 0)).") : chosen.nameProblem(typed())
            let name = chosen.diskName(typed())
            // With the files kept there is nothing to do where the format is the same.
            next.isEnabled = problem == nil && job().suits(d) && !(stays() && chosen.format == now)
            hint.stringValue =
                problem
                ?? (chosen == .tv && !isOwn && field.stringValue != own
                    ? L("The name has been changed to “\(name)”: FAT32 allows only Latin letters and digits.")
                    : chosen == .tv && typed() != typed().uppercased() ? L("FAT32 stores the name in capital letters: \(name)") : "")
            hint.textColor = problem == nil ? .secondaryLabelColor : .systemRed
            hint.isHidden = hint.stringValue.isEmpty
            // A coloured button that cannot be pressed has no readable title.
            next.bezelColor = next.isEnabled && next.keyEquivalent.isEmpty ? .controlAccentColor : nil
        }
        func showFiles() {
            files.subviews.forEach { $0.removeFromSuperview() }
            let boxes = filesBoxes(shown ?? d, job(), keeping: keeps) { showFiles() }
            if !boxes.isEmpty { pin(column(boxes, spacing: 14), to: files, NSEdgeInsets()) }
            files.isHidden = boxes.isEmpty
            next.title = size != nil ? L("Create Partition") : stays() ? L("Change Format") : L("Next")
            // No Return key where the work begins at once: pressed twice, it would leave this page unread.
            next.keyEquivalent = stays() || size != nil ? "" : "\r"
            check()
        }
        func choose(_ p: Purpose) {
            guard p.problem(d, part: part) == nil else { return }
            chosen = p
            if !isOwn { field.stringValue = p.nameProblem(own) == nil || own.isEmpty ? own : p.fitting(own) ?? own }
            field.placeholderString = p.anyName
            table.stringValue = p.table(d.size)
            for (r, q) in zip(radios, Purpose.allCases) { r.state = q == p ? .on : .off }
            showFiles()
        }
        let rows = Purpose.allCases.map { p -> NSView in
            let radio = ActionButton(radioButtonWithTitle: "", target: nil, action: #selector(ActionButton.fire))
            let problem = p.problem(d, part: part)
            let color: NSColor = problem == nil ? .labelColor : .tertiaryLabelColor
            radio.target = radio
            radio.controlSize = .large
            radio.run = { choose(p) }
            radio.isEnabled = problem == nil
            radio.setAccessibilityLabel(p.format.name)
            radio.setAccessibilityHelp(problem ?? p.note)
            keepSize(radio)
            radios.append(radio)
            return ClickableRow(
                row([
                    radio, symbol(p.symbol, 18, problem == nil ? .controlAccentColor : .tertiaryLabelColor, width: 30),
                    column([label(p.format.name, 13, .semibold, color), text(problem ?? p.note, 12)], spacing: 2),
                ] + (p.format == now ? [{ let l = label(L("Current"), 12, .regular, .secondaryLabelColor); keepSize(l); return l }()] : []))
            ) { choose(p) }
        }
        field.changed = {
            (own, isOwn) = (field.stringValue, true)
            check()
        }
        size?.changed = check
        choose(chosen)
        next.run = { [unowned self] in
            // Files may have been put on it since this page was opened.
            let now = shown ?? d
            let job = job().on(now) ?? job()
            typedName = isOwn ? field.stringValue : nil
            guard size == nil else { return showWork(now, job) }
            if stays() { showKeepWork(now, job) } else { showConsent(now, job) }
        }
        table.isHidden = true
        let more = ActionButton(title: "", target: nil, action: #selector(ActionButton.fire))
        more.setButtonType(.pushOnPushOff)
        more.bezelStyle = .disclosure
        more.target = more
        more.setAccessibilityLabel(L("Details"))
        more.run = { [unowned more] in table.isHidden = more.state == .off }
        let details = column(
            [
                ClickableRow(row([more, label(L("Details"), 12, .regular, .secondaryLabelColor), spacer()], spacing: 4)) {
                    more.performClick(nil)
                }, table,
            ], spacing: 6)
        show(
            [
                heading(asks == .disk ? L("Choose a Disk Format") : L("Choose a Partition Format"), about),
                box(rows),
                box(
                    (size.map { [row([label(L("Size"), 13, .semibold), $0], spacing: 24)] } ?? [])
                        + [column([row([label(title, 13, .semibold), spacer(), field]), hint], spacing: 6)]),
                files,
            ] + (asks == .disk ? [details] : []),
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, next])
        refresh = showFiles
    }

    /// Who will ask for a password in the middle of the work, and what for.
    func passwordNote(_ d: Disk, _ job: Job) -> NSView? {
        // A partition on MBR is created by the app itself, and that is one password for everything.
        let creates = job.isNew && d.table == .mbr && !(d.entries == 0 && Known.shared.has(d))
        let reads = !job.isNew && job.place != nil && Known.shared.mustRead(d)
        let writes = job.purpose == .windows && !creates
        return creates ? passwordBox(L("It’s required to add a partition: macOS doesn’t support this on disks of this type."))
            : reads && writes ? passwordBox(L("First to check for hidden partitions, then to write NTFS."), twice: true)
            : reads ? passwordBox(L("It’s required to check the disk for hidden partitions."))
            : writes ? passwordBox(L("It’s required to write NTFS.")) : nil
    }

    func passwordBox(_ why: String, twice: Bool = false) -> NSView {
        box([
            row([
                symbol("key.fill", 18, width: 38),
                column(
                    [
                        label(twice ? L("Administrator password required twice") : L("Administrator password required"), 13, .semibold),
                        text(why + " " + L("macOS asks for the password, Silidisk doesn’t receive it."), 12),
                    ], spacing: 2),
            ])
        ])
    }

    func told(_ x: Partition, named: Bool) -> String {
        guard let format = x.format else { return L("Unrecognized format. There may be files on the disk.") }
        guard let used = x.used else { return L("“\(x.name)”, \(format.name): the partition isn’t mounted, there may be files on it.") }
        return named ? L("“\(x.name)”, \(format.name): \(bytes(used)) used") : L("\(bytes(used)) used")
    }

    /// The disk before and after, side by side. `kept`: how much the files that stay take.
    func sides(_ d: Disk, _ job: Job, _ was: [String], _ will: [String], kept: Int64? = nil) -> NSView {
        func side(_ title: String, _ pieces: [Disk.Piece], _ words: [String]) -> NSView {
            column([label(title, 13, .semibold), DiskBar(pieces)] + words.map { text($0, 12, .labelColor) }, spacing: 7)
        }
        var result = job.result(d)
        if let kept, let i = result.partitions.firstIndex(where: { $0.start == job.place ?? $0.start }) { result.partitions[i].used = kept }
        let left = side(L("Now"), d.pieces, was)
        let right = side(L("After"), job.place == nil ? result.pieces : result.pieces(like: d), will)
        let arrow = symbol("arrow.right", 18, .secondaryLabelColor, width: 28)
        let sides = row([left, arrow, right], spacing: 10, .top)
        left.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
        arrow.centerYAnchor.constraint(equalTo: sides.topAnchor, constant: 60).isActive = true
        return sides
    }

    func diskBox(_ d: Disk) -> NSView {
        box([
            row([
                symbol(d.kind.symbol, 26, .secondaryLabelColor, width: 38),
                column(
                    [
                        label(d.title, 13, .semibold),
                        text(d.serial.isEmpty ? L("Serial number unavailable") : L("Serial number \(d.serial)"), 12),
                    ], spacing: 2),
            ])
        ])
    }

    /// Before anything that takes files away: the disk now and after, and the person says that they know it.
    func showConsent(_ d: Disk, _ job: Job) {
        if page != .consent { comesBack = page == .choice }
        turn(.consent, d)
        consent = job
        let title: String
        let doing: String
        let warning: String
        let promise: String
        var was = d.partitions.map { told($0, named: d.partitions.count > 1) }
        var will: [String]
        switch job {
        case .erase(let p, _):
            // The disk has the name of its first partition, and here all of them are meant.
            let whole = d.partitions.count > 1 && !d.model.isEmpty ? d.model : d.name
            title = L("Erase the disk “\(whole)”?")
            doing = L("Erase Disk")
            warning = L("All files on the disk will be permanently deleted")
            promise = (2...3).contains(d.partitions.count)
                ? L("I understand that all files on the partitions \(d.partitions.map { L("“\($0.name)”") }.joined(separator: ", ")) will be deleted")
                : L("I understand that all files on the disk “\(whole)” will be deleted")
            if was.isEmpty { was = [L("macOS found no partitions on this disk.")] }
            will = [L("Empty disk. \(p.title).")]
        case .format(let x, let p, _):
            title = L("Erase the partition “\(x.name)”?")
            doing = L("Erase Partition")
            warning = L("All files on the partition will be permanently deleted")
            promise = L("I understand that all files on the partition “\(x.name)” will be deleted")
            was = [told(x, named: true)]
            will = [L("Empty partition. \(p.title).")]
        case .delete(let x), .rename(let x, _), .resize(let x, _):
            title = L("Delete the partition “\(x.name)”?")
            doing = L("Delete Partition")
            warning = L("All files on the partition will be permanently deleted")
            promise = L("I understand that all files on the partition “\(x.name)” will be deleted")
            was = [told(x, named: true)]
            will = [L("Free space.")]
        case .create: return showChoice(d, target)
        }
        if let place = job.place, job.result(d).partitions.contains(where: { $0.start != place }) {
            will.append(L("The other partitions and their files won’t change."))
        }
        let go = button(doing) { [unowned self] in showWork(d, job) }
        var body: [NSView] = [
            heading(title, L("Make sure this is the right disk.")), diskBox(d), sides(d, job, was, will),
        ]
        if let note = passwordNote(d, job) { body.append(note) }
        go.isEnabled = false
        go.hasDestructiveAction = true  // no Return key on purpose
        let agree = ActionButton(checkboxWithTitle: promise, target: nil, action: #selector(ActionButton.fire))
        agree.lineBreakMode = .byTruncatingMiddle
        agree.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        agree.target = agree
        agree.controlSize = .large
        agree.run = { [unowned agree] in
            go.isEnabled = agree.state == .on
            go.bezelColor = go.isEnabled ? .systemRed : nil
        }
        let danger = box(
            [
                row([
                    symbol("exclamationmark.triangle.fill", 20, .systemRed, width: 28),
                    column([label(warning, 13, .semibold), text(L("Copy the files you need to another location first."))], spacing: 3),
                ]), agree,
            ],
            fill: .systemRed.withAlphaComponent(0.1))
        let back: [NSView]
        if let purpose = job.purpose, comesBack {
            back = [button(L("Back")) { [unowned self] in showChoice(shown ?? d, target, purpose, name: typedName, keeps: keeps) }]
        } else {
            back = []
        }
        show(body, last: danger, left: back, right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, go])
    }

    func showWork(_ d: Disk, _ job: Job) {
        turn(.work, d)
        let bar = NSProgressIndicator()
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        bar.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let words = label(" ", 13, .regular, .secondaryLabelColor)
        let title: String
        switch job {
        case .erase: title = L("Erasing the disk “\(d.name)”")
        case .format(let p, _, _): title = L("Erasing the partition “\(p.name)”")
        case .create: title = L("Creating the partition “\(job.name)”")
        case .delete(let p): title = L("Deleting the partition “\(p.name)”")
        case .rename(let p, _): title = L("Renaming the partition “\(p.name)”")
        case .resize(let p, _): title = L("Changing the size of the partition “\(p.name)”")
        }
        let stop = Stop()
        moving = job.isSize && job.purpose == .windows ? stop : nil
        // Files on NTFS may take hours to move, and between two of them the work may be left.
        let halt = button(L("Stop")) {}
        halt.run = { [unowned halt] in
            stop.ask()
            halt.isEnabled = false
        }
        let end = moving == nil ? [] : [halt]
        message(d.kind.symbol, .controlAccentColor, title, L("Don’t disconnect the disk until the operation is complete."), end, extra: [bar, words])
        work.change(d, job, stop, {
            words.stringValue = $0
            halt.isHidden = stop.isTooLate
        }) { [unowned self] trouble, now in
            (disks, moving) = (now, nil)
            defer { hasSlept = false }
            finished(trouble, d, job)
        }
    }

    /// `kept`: the files are back on the disk.
    func finished(_ trouble: Trouble?, _ old: Disk, _ job: Job, kept: Bool = false) {
        guard let d = disks.first(where: { $0.id == old.id }) else { return showFailed(old, job, trouble ?? .lost) }
        if case .busy(let pids) = trouble {
            // Only the partition that was to be changed is asked about.
            var held = d
            if let place = job.place, !job.isNew, !job.isSize { held.partitions.removeAll { $0.start != place } }
            return showDisk(d, .held(work.holders(held, pids), changing: true))
        }
        if let trouble { showFailed(d, job, trouble) } else { showDone(d, job, before: old, kept: kept) }
    }

    private func showDone(_ d: Disk, _ job: Job, before: Disk, kept: Bool) {
        let p: Partition?
        let title: String
        switch job {
        case .delete, .rename: return showDisk(d)
        case .erase:
            p = d.partitions.first
            title = L("The disk “\(d.name)” is ready to use")
        case .resize(let x, _):
            p = d.partitions.first { $0.start == x.start }
            title = L("The partition “\(p?.name ?? job.name)” is now \(bytes(p?.size ?? 0))")
        case .format(let x, _, _):
            p = d.partitions.first { $0.start == x.start }
            title = L("The partition “\(p?.name ?? job.name)” is ready to use")
        case .create(let g, _, _, _):
            p = d.new(in: g, before: before)
            title = L("The partition “\(p?.name ?? job.name)” is ready to use")
        }
        guard let p else { return showDisk(d) }
        place = p.start
        turn(.result, d)
        let free = p.free.map { " " + L("\(bytes($0)) available.") } ?? ""
        var next: [NSView] = [button(L("Eject"), symbol: "eject.fill") { [unowned self] in eject(shown ?? d) }, button(L("Open")) { [unowned self] in openAny(shown ?? d, p) }]
        // Made smaller, it was to make room for another one.
        if case .resize(let x, _) = job, p.size < x.size, let g = d.after(p), d.divisible, d.problem(g) == nil {
            next.append(button(L("Create Partition…")) { [unowned self] in showChoice(shown ?? d, .gap(g)) })
        }
        message(
            "checkmark.circle.fill", .systemGreen, title,
            (kept ? L("All files have been kept and verified.") : job.isSize ? L("The files have been kept.") : "")
                + (job.isSize ? free : (kept ? " " : "") + (p.format?.note ?? "") + free),
            next + [primary(button(L("Done")) { [unowned self] in showDisk(shown ?? d) })])
    }

    private func showFailed(_ d: Disk, _ job: Job, _ t: Trouble) {
        let here = disks.contains { $0.id == d.id }
        turn(.result, here ? d : nil)
        let title: String
        switch job {
        case .erase: title = L("The disk couldn’t be formatted")
        case .format: title = L("The partition couldn’t be formatted")
        case .create: title = L("The partition couldn’t be created")
        case .delete: title = L("The partition couldn’t be deleted")
        case .rename: title = L("The partition couldn’t be renamed")
        case .resize: title = L("The size couldn’t be changed")
        }
        let close = button(L("Close")) { [unowned self] in if here { showDisk(shown ?? d) } else { start() } }
        if case .erase = job, here {
            let again = primary(button(L("Repeat")) { [unowned self] in showConsent(shown ?? d, job) })
            return message("xmark.circle.fill", .systemRed, title, t.words(job), [close, again])
        }
        if case .resize(let p, _) = job, here {
            var known: Int64?
            if case .tooSmall(let n, _) = t { known = n }
            var isBetween = false
            if case .between = t { isBetween = true }
            if known != nil || isBetween || t == .stopped {
                let again = primary(button(L("Choose Another Size")) { [unowned self] in showSize(shown ?? d, p, least: known) })
                let words = hasSlept && t == .stopped ? L("The operation was stopped because the Mac went to sleep. All files have been kept.") : t.words(job)
                return message("exclamationmark.triangle.fill", .systemOrange, L("The size hasn’t been changed"), words, [close, again])
            }
        }
        message("xmark.circle.fill", .systemRed, title, t.words(job), [primary(close)])
    }
}
