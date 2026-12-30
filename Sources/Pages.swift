import AppKit

/// The steps of the work: what for, now and after, the work itself, the result.
extension Browser {
    /// What of the disk is meant.
    enum Target: Equatable {
        case disk, partition(Partition), gap(Gap)
    }

    private func nameField(_ name: String, _ title: String) -> NameField {
        let field = NameField(string: name)
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.delegate = field
        field.setAccessibilityLabel(title)
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        return field
    }

    func showChoice(_ asked: Disk, _ asks: Target, _ start: Purpose = .both, name oldName: String? = nil) {
        guard let d = disks.first(where: { $0.id == asked.id }) else { return self.start() }
        turn(.choice, d)
        target = asks
        keeps = true
        var chosen = start
        var radios: [ActionButton] = []
        var size: SizeField?
        let table = text("", 12)
        let hint = text("", 12)
        let next = primary(button(L("Next")) {})
        let title = asks == .disk ? L("Disk name") : L("Partition name")
        let old: String
        let part: Int64?
        let about: String
        switch asks {
        case .disk:
            old = d.partitions.contains { $0.format == nil } || d.partitions.first?.label.isEmpty != false ? "" : d.name
            part = nil
            about = L("“\(d.name)”, \(bytes(d.size)). The choice decides which devices will open it.")
        case .partition(let p):
            old = p.format == nil ? "" : p.label
            part = d.room(p).0
            about = L("The partition “\(p.name)”, \(bytes(p.size)). The choice decides which devices will open it.")
        case .gap(let g):
            old = ""
            part = g.size
            size = SizeField(g.size)
            about = L("A new partition on the disk “\(d.whole)”. The choice decides which devices will open it.")
        }
        let field = nameField(oldName ?? old, title)
        func typed() -> String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? chosen.anyName : field.stringValue }
        func job() -> Job {
            switch asks {
            case .disk: .erase(chosen, typed())
            case .partition(let p): .format(p, chosen, typed())
            case .gap(let g): .create(g, size?.size ?? 0, chosen, typed())
            }
        }
        func check() {
            let wrongSize = size != nil && size!.size == nil
            let problem =
                wrongSize ? L("The size is from \(bytes(Gap.least)) to \(bytes(part ?? 0)).") : chosen.nameProblem(typed())
            let name = chosen.diskName(typed())
            next.isEnabled = problem == nil && job().suits(d)
            hint.stringValue =
                problem
                ?? (chosen == .tv && typed() != typed().uppercased()
                    ? L("FAT32 keeps names in capital letters: \(name)") : "")
            hint.textColor = problem == nil ? .secondaryLabelColor : .systemRed
            hint.isHidden = hint.stringValue.isEmpty
        }
        func choose(_ p: Purpose) {
            guard p.problem(d, part: part) == nil else { return }
            chosen = p
            field.placeholderString = p.anyName
            table.stringValue = p.table(d.size)
            check()
            for (r, q) in zip(radios, Purpose.allCases) { r.state = q == p ? .on : .off }
        }
        let rows = Purpose.allCases.map { p -> NSView in
            let radio = ActionButton(radioButtonWithTitle: "", target: nil, action: #selector(ActionButton.fire))
            let problem = p.problem(d, part: part)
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
        field.changed = check
        size?.changed = check
        choose(chosen)
        next.run = { [unowned self] in
            // Files may have been put on it since this page was opened.
            let now = shown ?? d
            showConsent(now, job().on(now) ?? job())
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
                heading(asks == .disk ? L("What is the disk for?") : L("What is the partition for?"), about),
                box(rows),
                box(
                    (size.map { [row([label(L("Size"), 13, .semibold), $0], spacing: 24)] } ?? [])
                        + [column([row([label(title, 13, .semibold), spacer(), field]), hint], spacing: 6)]),
            ] + (asks == .disk ? [details] : []),
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, next])
    }

    func showNewName(_ asked: Disk, _ p: Partition) {
        guard let d = disks.first(where: { $0.id == asked.id }), let purpose = p.format?.purpose else { return start() }
        turn(.choice, d)
        target = .partition(p)
        let title = L("Partition name")
        let field = nameField(p.label, title)
        let hint = text("", 12)
        let rename = primary(button(L("Rename")) { [unowned self] in showWork(shown ?? d, .rename(p, field.stringValue)) })
        func check() {
            let problem = purpose.nameProblem(field.stringValue)
            rename.isEnabled = problem == nil && purpose.diskName(field.stringValue) != p.label
            hint.stringValue = problem ?? ""
            hint.textColor = .systemRed
            hint.isHidden = problem == nil
        }
        field.changed = check
        check()
        show(
            [
                heading(L("Rename the partition “\(p.name)”"), L("The files on it will not change.")),
                box([column([row([label(title, 13, .semibold), spacer(), field]), hint], spacing: 6)]),
            ] + (p.format == .ntfs ? [passwordBox(L("Only an administrator may write to NTFS."))] : []),
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, rename])
    }

    func passwordBox(_ why: String, twice: Bool = false) -> NSView {
        box([
            row([
                symbol("key.fill", 18, width: 38),
                column(
                    [
                        label(twice ? L("macOS will ask for a password twice") : L("macOS will ask for a password"), 13, .semibold),
                        text(why + " " + L("The window belongs to the system, the app does not see the password."), 12),
                    ], spacing: 2),
            ])
        ])
    }

    func told(_ x: Partition, named: Bool) -> String {
        guard let format = x.format else { return L("The format is not recognised, there may be files on the disk.") }
        guard let used = x.used else { return L("“\(x.name)”, \(format.name): not connected, there may be files on it.") }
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
                        text(d.serial.isEmpty ? L("The disk does not tell its serial number") : L("Serial number \(d.serial)"), 12),
                    ], spacing: 2),
            ])
        ])
    }

    func showConsent(_ d: Disk, _ job: Job) {
        if keeps, job.purpose != .windows, job.source(d)?.used != nil { return showKeeping(d, job) }
        turn(.consent, d)
        consent = job
        let title: String
        let doing: String
        let warning: String
        let promise: String
        var was = d.partitions.map { told($0, named: d.partitions.count > 1) }
        var will: [String] = []
        switch job {
        case .erase(let p, _):
            title = L("Erase the disk “\(d.whole)”?")
            doing = L("Erase Disk")
            warning = L("All files on the disk will be deleted and cannot be recovered")
            promise = L("I understand that all files on the disk “\(d.whole)” will be deleted")
            if was.isEmpty { was = [L("macOS shows no partitions on this disk.")] }
            will = [L("An empty disk. \(p.title).")]
        case .format(let x, let p, _):
            title = L("Erase the partition “\(x.name)”?")
            doing = L("Erase Partition")
            warning = L("All files on the partition will be deleted and cannot be recovered")
            promise = L("I understand that all files on the partition “\(x.name)” will be deleted")
            was = [told(x, named: true)]
            will = [L("An empty partition. \(p.title).")]
        case .delete(let x), .rename(let x, _), .resize(let x, _):
            title = L("Delete the partition “\(x.name)”?")
            doing = L("Delete Partition")
            warning = L("All files on the partition will be deleted and cannot be recovered")
            promise = L("I understand that all files on the partition “\(x.name)” will be deleted")
            was = [told(x, named: true)]
            will = [L("Free space.")]
        case .create(_, let size, let p, _):
            title = L("Create the partition “\(job.name)”?")
            doing = L("Create Partition")
            warning = ""
            promise = ""
            was = []
            will = [L("A new partition, \(bytes(size)). \(p.title).")]
        }
        if let place = job.place, job.result(d).partitions.contains(where: { $0.start != place }) {
            will.append(L("The other partitions and their files will not change."))
        }
        let go = button(doing) { [unowned self] in showWork(d, job) }
        var body: [NSView] = [
            heading(title, L("Check that this is the right disk.")), diskBox(d), sides(d, job, was, will),
        ]
        if let keep = keepBox(d, job) { body.append(keep) }
        // A partition on MBR is created by the app itself, and that is one password for everything.
        let creates = job.isNew && d.table == .mbr && !(d.entries == 0 && Known.shared.has(d))
        let reads = !job.isNew && job.place != nil && Known.shared.mustRead(d)
        let writes = job.purpose == .windows && !creates
        if creates {
            body.append(passwordBox(L("macOS itself cannot add a partition to a disk like this one, and only an administrator may let the app do it.")))
        } else if reads && writes {
            body.append(
                passwordBox(L("First to read the partition table and see that nothing is hidden in the free space, then to write NTFS."), twice: true))
        } else if reads {
            body.append(passwordBox(L("The app first reads the partition table to see that nothing is hidden in the free space.")))
        } else if writes {
            body.append(passwordBox(L("Only an administrator may write NTFS to a disk.")))
        }
        if case .create = job { _ = primary(go) } else {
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
            body.append(
                box(
                    [
                        row([
                            symbol("exclamationmark.triangle.fill", 20, .systemRed, width: 28),
                            column(
                                [label(warning, 13, .semibold), text(L("First copy the files you need to another place."))], spacing: 3),
                        ]), agree,
                    ],
                    fill: .systemRed.withAlphaComponent(0.1)))
        }
        let back: [NSView]
        if let purpose = job.purpose {
            back = [button(L("Back")) { [unowned self] in showChoice(shown ?? d, target, purpose, name: job.typed) }]
        } else {
            back = []
        }
        show(body, left: back, right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, go])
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
        case .erase: title = L("Formatting the disk “\(d.name)”")
        case .format(let p, _, _): title = L("Formatting the partition “\(p.name)”")
        case .create: title = L("Creating the partition “\(job.name)”")
        case .delete(let p): title = L("Deleting the partition “\(p.name)”")
        case .rename(let p, _): title = L("Renaming the partition “\(p.name)”")
        case .resize(let p, _): title = L("Changing the size of “\(p.name)”")
        }
        let stop = Stop()
        // Files on NTFS may take hours to move, and between two of them the work may be left.
        moving = job.isSize && job.purpose == .windows ? stop : nil
        // Larger is made at once, there is nothing to stop between two files.
        var end: [NSButton] = []
        if moving != nil, case .resize(let p, let size) = job, size < p.size {
            let b = button(L("Stop")) {}
            b.run = { [unowned b] in
                stop.ask()
                b.isEnabled = false
            }
            end = [b]
        }
        message(d.kind.symbol, .controlAccentColor, title, L("Do not disconnect the disk until the work is done."), end, extra: [bar, words])
        work.change(d, job, stop, { words.stringValue = $0 }) { [unowned self] trouble, now in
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
            title = L("The disk “\(d.name)” is ready")
        case .resize(let x, _):
            p = d.partitions.first { $0.start == x.start }
            title = L("“\(p?.name ?? job.name)” is \(bytes(p?.size ?? 0)) now")
        case .format(let x, _, _):
            p = d.partitions.first { $0.start == x.start }
            title = L("The partition “\(p?.name ?? job.name)” is ready")
        case .create(let g, _, _, _):
            p = d.new(in: g, before: before)
            title = L("The partition “\(p?.name ?? job.name)” is ready")
        }
        guard let p else { return showDisk(d) }
        turn(.result, d)
        let free = p.free.map { " " + L("\(bytes($0)) available.") } ?? ""
        message(
            "checkmark.circle.fill", .systemGreen, title,
            (kept ? L("All files are back, and every one of them has been checked.") : job.isSize ? L("The files are in their places.") : "")
                + (job.isSize ? free : (kept ? " " : "") + (p.format?.note ?? "") + free),
            [
                button(L("Open in Finder")) { [unowned self] in open(p) },
                primary(button(L("Done")) { [unowned self] in showDisk(shown ?? d) }),
            ])
    }

    private func showFailed(_ d: Disk, _ job: Job, _ t: Trouble) {
        let here = disks.contains { $0.id == d.id }
        turn(.result, here ? d : nil)
        let title: String
        switch job {
        case .erase: title = L("The disk could not be formatted")
        case .format: title = L("The partition could not be formatted")
        case .create: title = L("The partition could not be created")
        case .delete: title = L("The partition could not be deleted")
        case .rename: title = L("The partition could not be renamed")
        case .resize: title = L("The size could not be changed")
        }
        let close = button(L("Close")) { [unowned self] in if here { showDisk(shown ?? d) } else { start() } }
        if case .erase = job, here {
            let again = primary(button(L("Repeat")) { [unowned self] in showChoice(shown ?? d, .disk) })
            return message("xmark.circle.fill", .systemRed, title, t.words(job), [close, again])
        }
        if case .resize(let p, _) = job, here {
            var known: Int64?
            if case .tooSmall(let n, _) = t { known = n }
            if known != nil || t == .stopped {
                let again = primary(button(L("Choose Another Size")) { [unowned self] in showSize(shown ?? d, p, least: known) })
                let words = hasSlept && t == .stopped ? L("The Mac fell asleep, and the work was stopped before that. The size is what it was, and every file is there.") : t.words(job)
                return message("exclamationmark.triangle.fill", .systemOrange, L("The size has not been changed"), words, [close, again])
            }
        }
        message("xmark.circle.fill", .systemRed, title, t.words(job), [primary(close)])
    }
}
