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
        case .plain: L("The disk isn’t encrypted with BitLocker, its format isn’t supported. Connect it to the device where it was used.")
        case .secret: L("Incorrect password or recovery key.")
        case .unfinished: L("Encrypting or decrypting of the disk isn’t finished. Connect it to the same Windows computer and wait until it’s done.")
        case .unknown: L("The encryption method isn’t supported. Unlock the disk in Windows.")
        case .onlyKey: L("No password is set for this disk. Enter the 48-digit recovery key. The Windows sign-in password won’t work. The key is usually stored in the Microsoft account of the disk’s owner: account.microsoft.com/devices/recoverykey. For a work computer, ask the administrator for the key. It may also have been saved to a file or printed.")
        case .notShown: L("The password is correct, but macOS didn’t mount the disk. Try again. If this doesn’t help, restart the Mac.")
        case .unreadable: L("The disk couldn’t be read. Connect it again, to another port if possible.")
        case .changed: L("The disk was disconnected or replaced. No changes were made. Check the disk and start again.")
        case .ordinary: L("The disk isn’t encrypted with BitLocker, its format is FAT32. Click Open.")
        case .damaged: L("The BitLocker data is damaged. Connect the disk to a Windows computer: it may be able to repair the data.")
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
        let open = primary(button(L("Unlock")) { [unowned self] in unlock(shown ?? d, p, secret()) })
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
                heading(L("Unlock a BitLocker Disk"), L("If the disk is encrypted in Windows, enter the BitLocker password or the 48-digit recovery key. If protection is suspended or not turned on yet, leave the field empty. Silidisk doesn’t store this data.")),
                box([column([label(title, 13, .semibold), row([hidden, seen, eye, spacer()]), hint], spacing: 8)]),
            ] + (lock == nil ? [passwordBox(L("It’s required to read an encrypted disk."))] : []),
            right: [button(L("Cancel")) { [unowned self] in showDisk(shown ?? d) }, open])
        view.window?.makeFirstResponder(hidden)
    }

    private func unlock(_ d: Disk, _ p: Partition, _ secret: String) {
        turn(.work, d)
        message("lock.open.fill", .controlAccentColor, L("Unlocking the disk"), lock == nil ? L("Enter an administrator password for this Mac in the macOS window. Silidisk doesn’t receive it.") : nil, [])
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
