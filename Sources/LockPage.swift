import AppKit

final class SecretField: NSSecureTextField, NSTextFieldDelegate {
    var changed: () -> Void = {}
    func controlTextDidChange(_ n: Notification) { changed() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { changed = {} }
    }
}

/// The partition as it is now, open for reading and writing. Nothing is written until the person changes files, but macOS asks for its
/// password every time it opens a disk, so it is opened for both at once. A card with its switch on is only read.
func openLocked(_ d: Disk, _ p: Partition, _ t: Tools, images: Bool) throws -> BitLocker {
    func found() throws -> (Disk, Partition) {
        guard let now = t.disks().first(where: { $0.id == d.id }) else { throw Trouble.gone }
        guard now.serial == d.serial, now.size == d.size, !now.image || images else { throw Trouble.changed }
        guard let same = now.partitions.first(where: { $0.start == p.start && $0.size == p.size }), same.format == p.format else { throw Trouble.changed }
        return (now, same)
    }
    let (now, part) = try found()
    guard part.mayBeLocked else { throw Trouble.changed }
    func back() { if part.isDisguised { try? t.diskutil(["mount", part.bsd]) { _ in } } }
    if !part.mounts.isEmpty {
        do { try t.diskutil(["unmount", part.bsd]) { _ in } } catch {
            var only = now
            only.partitions = [part]
            throw withHolders(error, only)
        }
    }
    let fd: Int32
    do { fd = try (now.writable ? t.open : t.openToRead)("/dev/r" + part.bsd) } catch {
        back()
        throw error
    }
    let lock = BitLocker(fd, part.size, now.sector)
    lock.after = back
    // The window with the password may have stayed open for long.
    guard try found().1.bsd == part.bsd else { throw Trouble.changed }
    return lock
}

extension Partition {
    /// Not recognised, or a FAT32 that is not connected: one with BitLocker under it is known only when it is.
    var mayBeLocked: Bool { !isOpened && (format == nil || isDisguised || format == .fat32 && mounts.isEmpty) }
}

extension BitLocker.Problem {
    var words: String {
        switch self {
        case .plain: L("This is not BitLocker, so the app does not know how to open it. Connect the disk to the device where it was used.")
        case .secret: L("This password or key does not fit.")
        case .unfinished: L("Windows has not finished locking or unlocking this disk. Connect it to that computer and wait until Windows is done.")
        case .unknown: L("It was locked in a way of an old Windows, or in one the app does not know. Open it in Windows.")
        case .onlyKey: L("There is no password on this disk, only a recovery key of 48 digits. It is not the password one signs in to Windows with. The key is usually in the Microsoft account of its owner: account.microsoft.com/devices/recoverykey. For a computer from work, ask its administrator. It may also have been saved to a file or printed.")
        case .notShown: L("The password fits, but macOS has not taken the disk. Try once more. If that does not help, restart the Mac.")
        case .unreadable: L("The disk cannot be read. Connect it again, to another port if there is one.")
        case .changed: L("The disk has been disconnected or replaced. Nothing has been changed: check the disk and start again.")
        case .ordinary: L("There is no BitLocker on it, it is a FAT32 disk like any other. Press “Open”.")
        case .damaged: L("What BitLocker keeps on the disk is damaged. Connect it to a computer with Windows: it may be able to repair that.")
        }
    }
}

extension Browser {
    func showSecret(_ asked: Disk, _ p: Partition, typed: String = "", problem: BitLocker.Problem? = nil) {
        guard let d = disks.first(where: { $0.id == asked.id }) else { return start() }
        turn(.secret, d)
        let title = L("Password or recovery key")
        let hidden = SecretField(string: typed), seen = nameField(typed, title, width: 420)
        hidden.controlSize = .large
        hidden.font = .systemFont(ofSize: 13)
        hidden.delegate = hidden
        hidden.setAccessibilityLabel(title)
        hidden.widthAnchor.constraint(equalToConstant: 420).isActive = true
        seen.isHidden = true
        let hint = text(problem?.words ?? "", 12, .systemRed)
        hint.isHidden = problem == nil
        func secret() -> String { seen.isHidden ? hidden.stringValue : seen.stringValue }
        let open = primary(button(L("Open")) { [unowned self] in unlock(shown ?? d, p, secret()) })
        (hidden.changed, seen.changed) = ({ hint.isHidden = true }, { hint.isHidden = true })
        var eye: ActionButton!
        eye = button(L("Show"), symbol: "eye") {
            (seen.stringValue, hidden.stringValue) = (secret(), secret())
            (seen.isHidden, hidden.isHidden) = (hidden.isHidden, seen.isHidden)
            eye.title = seen.isHidden ? L("Show") : L("Hide")
            seen.window?.makeFirstResponder(seen.isHidden ? hidden : seen)
        }
        show(
            [
                heading(L("Open a disk locked with BitLocker"), L("If Windows has locked this disk with a password, type it here. The 48 digits of the recovery key fit too. If BitLocker is paused on it, or has no password yet, leave the field empty. The app keeps nothing of this.")),
                box([column([label(title, 13, .semibold), row([hidden, seen, eye, spacer()]), hint], spacing: 8)]),
            ] + (lock == nil ? [passwordBox(L("Only an administrator may look at a disk past macOS."))] : []),
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, open])
        view.window?.makeFirstResponder(hidden)
    }

    private func unlock(_ d: Disk, _ p: Partition, _ secret: String) {
        turn(.work, d)
        message("lock.open.fill", .controlAccentColor, L("Opening the disk"), lock == nil ? L("Type the password of an administrator of this Mac in the macOS window. The app does not see it.") : nil, [])
        work.unlock(d, p, lock, secret) { [unowned self] lock, error, now in
            disks = now
            self.lock = lock
            guard let here = now.first(where: { $0.id == d.id }) else { return start() }
            guard let error else { return showDisk(here) }
            switch error {
            // The disk stays open, and macOS does not ask for its password again.
            case let problem as BitLocker.Problem where [.secret, .onlyKey, .notShown].contains(problem): showSecret(here, p, typed: secret, problem: problem)
            case BitLocker.Problem.plain where p.format == .fat32: showDisk(here, .lock(.ordinary))
            case let problem as BitLocker.Problem: showDisk(here, .lock(problem))
            case Trouble.busy(let pids): showDisk(here, .held(work.holders(here, pids), changing: true))
            case Trouble.password: showDisk(here, .lock(nil))
            case Trouble.gone, Trouble.changed: showDisk(here, .lock(.changed))
            default: showDisk(here, .lock(.unreadable))
            }
        }
    }

    func closeLocked(_ d: Disk, _ p: Partition) {
        turn(.work, d)
        message("lock.fill", .controlAccentColor, L("Locking “\(p.name)”"), nil, [])
        work.relock(p) { [unowned self] trouble, now in
            disks = now
            guard let here = now.first(where: { $0.id == d.id }) else { return start() }
            guard let trouble else { return showDisk(here) }
            var pids: [pid_t] = []
            if case .busy(let some) = trouble { pids = some }
            showDisk(here, .held(work.holders(here, pids), changing: true))
        }
    }

    /// Unlocked disks that the app has left behind when it was killed: nobody reads them any more, and Finder shows an error.
    static func sweep() {
        /// The number of the disk behind this address as it is right now.
        func disks() -> [(port: UInt16, bsd: String)] {
            let said = (try? output("/usr/bin/hdiutil", ["info"])) ?? ""
            return said.components(separatedBy: "image-path").compactMap { one in
                guard let m = one.firstMatch(of: #/^ *: http://127\.0\.0\.1:([0-9]+)/silidisk-[-0-9A-F]+\.img/#), let port = UInt16(m.output.1), let d = one.firstMatch(of: #/\/dev\/(disk[0-9]+)/#) else { return nil }
                return (port, String(d.output.1))
            }
        }
        for dead in disks() where Outlet.isDead(dead.port) {
            for command in [["unmountDisk", "force"], ["eject"]] {
                // Its number may belong to another disk by now.
                guard let now = disks().first(where: { $0.port == dead.port }) else { break }
                try? runDiskutil(command + [now.bsd]) { _ in }
            }
        }
    }

    /// The disk was taken out while it was open.
    func forgetGone(_ now: [Disk]) {
        let there = Set(now.flatMap(\.partitions).map(\.id))
        let gone = Opened.everything.filter { !there.contains($0.id) }
        if !gone.isEmpty { DispatchQueue.global(qos: .userInitiated).async { gone.forEach { $0.drop(comesBack: false) } } }
    }
}
