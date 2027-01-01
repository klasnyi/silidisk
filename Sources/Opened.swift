import Foundation

/// A locked partition the person has opened. macOS gets it as a disk it can only read: whatever it wrote could fall on the places
/// where BitLocker keeps its keys. Files on NTFS are changed on the page of files, and for that time macOS gives it back.
/// Ejected in Finder, it is locked again: the person is going to take the disk out.
final class Opened {
    let lock: BitLocker, id: UInt64
    private let turn = NSRecursiveLock()  // one thing at a time: a disk may be taken out while it is being locked
    private var outlet: Outlet?, awake: NSObjectProtocol?
    /// The record in IOKit of the disk macOS has got. Never its number: that goes to the next disk as soon as it is free.
    private var image: UInt64?

    #if CHECKS
        static var isLost = false  // macOS takes the disk and does not show it
    #endif
    private static let guarded = NSLock()
    private static var all: [UInt64: Opened] = [:]
    static func of(_ p: Partition) -> Opened? { guarded.withLock { all[p.id] } }
    static var everything: [Opened] { guarded.withLock { Array(all.values) } }
    private func remember(_ image: UInt64?) { Self.guarded.withLock { self.image = image } }
    private func forget() { Self.guarded.withLock { if Self.all[id] === self { Self.all[id] = nil } } }

    init(_ p: Partition, _ lock: BitLocker) { (id, self.lock) = (p.id, lock) }

    private var current: Disk? {
        let image = Self.guarded.withLock { self.image }
        return image.flatMap { image in readDisks().first { $0.id == image && $0.image } }
    }

    /// In Finder, only for reading.
    func show() throws {
        try turn.withLock {
            // Taken out meanwhile: macOS would look for it for five seconds.
            var first = [UInt8](repeating: 0, count: lock.sector)
            do { try first.withUnsafeMutableBytes { try lock.read(0, $0) } } catch { throw BitLocker.Problem.unreadable }
            guard lock.isSame else { throw BitLocker.Problem.changed }
            let outlet = try Outlet(lock.size, helped: lock.sector != 512) { [lock] in try lock.read($0, $1) }
            var new: Disk?
            do {
                let name = try Self.attach(outlet.address, lock.sector)
                for _ in 0..<40 where new == nil {
                    new = readDisks().first { $0.bsd == name && $0.image }
                    if new == nil { usleep(50_000) }
                }
                #if CHECKS
                    if Self.isLost { new = nil }
                #endif
                guard new != nil else { throw Trouble.failed(nil) }
            } catch {
                outlet.close()
                Browser.sweep()  // macOS may have taken it all the same
                throw error
            }
            outlet.settle()
            self.outlet = outlet
            // Behind other windows macOS would let the app doze, and copying in Finder with it.
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Finder reads a disk through the app")
            remember(new!.id)
            Self.guarded.withLock { Self.all[id] = self }
            for _ in 0..<40 {
                guard let p = current?.partitions.first, p.format != nil, p.mounts.isEmpty else { break }
                usleep(50_000)
            }
        }
    }

    /// macOS takes the disk from the address, and its number comes back.
    static func attach(_ address: String, _ sector: Int) throws -> String {
        // Without the policy a disk macOS cannot read would be a failure, and the person would be told that the password is wrong.
        // diskutil knows only sectors of 512 bytes, and with others FAT32 is not read (seen 01.01.2027).
        let said = try sector == 512
            ? output("/usr/sbin/diskutil", ["image", "attach", "--readOnly", "--mountPolicy", "autoMount", address])
            : output("/usr/bin/hdiutil", ["attach", "-readonly", "-nomount", "-blocksize", "\(sector)", "-imagekey", "diskimage-class=CRawDiskImage", address])
        guard let name = said.firstMatch(of: #/disk[0-9]+/#) else { throw Trouble.failed(nil) }
        if sector != 512 { try? runDiskutil(["mountDisk", String(name.output)]) { _ in } }
        return String(name.output)
    }

    /// Finder gives it back. Somebody may be reading a file there: `Trouble.busy`.
    func hide() throws {
        try turn.withLock {
            if let d = current {
                do { try runDiskutil(["eject", d.bsd]) { _ in } } catch {
                    if let still = current {
                        let named = withHolders(error, still)
                        try? runDiskutil(["mountDisk", still.bsd]) { _ in }
                        throw named
                    }
                }
            }
            gone()
        }
    }

    /// Locked again: the key is forgotten, and the disk is let go. `comesBack`: macOS gets again what it saw before, if it saw anything.
    func close(comesBack: Bool = true) throws {
        try turn.withLock {
            try hide()
            end(comesBack)
        }
    }

    /// An app works with files there. Parts of macOS, which let go by themselves, do not count.
    var isInUse: Bool {
        guard let d = current else { return false }
        if !holders(d, []).allSatisfy(\.brief) { return true }
        // Preview keeps a file only in memory.
        guard case Trouble.busy(let pids) = withHolders(Trouble.busy([]), d) else { return false }
        return !pids.allSatisfy(isBrief)
    }

    /// The disk is not there any more, or the app quits. Nothing can be lost: nothing was written from there.
    func drop(comesBack: Bool = true) {
        turn.withLock {
            outlet?.close()
            outlet = nil  // on a disk that does not answer it takes long, once is enough
            // Only now: meanwhile it may have been ejected, and its number given to another disk.
            if let d = current {
                try? runDiskutil(["unmountDisk", "force", d.bsd]) { _ in }
                if let d = current { try? runDiskutil(["eject", d.bsd]) { _ in } }
            }
            gone()
            end(comesBack)
        }
    }

    private func gone() {
        outlet?.close()
        outlet = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        remember(nil)
    }
    private func end(_ comesBack: Bool) {
        forget()
        if !comesBack { lock.after = nil }
        lock.release()
    }

    /// The name, the format and the space come from what is behind the lock.
    static func fill(_ disks: [Disk], _ every: [Disk]) -> [Disk] {
        let all = guarded.withLock { Self.all.mapValues { ($0, $0.image) } }
        guard !all.isEmpty else { return disks }
        return disks.map { d in
            var d = d
            for (i, p) in d.partitions.enumerated() {
                guard let (o, image) = all[p.id] else { continue }
                var new = p
                if let image {
                    guard let seen = every.first(where: { $0.id == image })?.partitions.first else {
                        DispatchQueue.global(qos: .userInitiated).async { o.ejected(image) }
                        continue
                    }
                    new = seen
                }
                (new.start, new.size, new.id, new.bsd, new.isOpened, new.isDisguised) = (p.start, p.size, p.id, p.bsd, true, false)
                d.partitions[i] = new
            }
            return d
        }
    }
    private func ejected(_ image: UInt64) {
        turn.withLock {
            // It may have been given back by the app itself meanwhile.
            guard Self.guarded.withLock({ self.image == image }), current == nil else { return }
            drop(comesBack: false)  // the person is going to take it out
        }
    }
}
