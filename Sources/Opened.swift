import Foundation

/// A locked partition the person has opened. macOS gets it as a disk it can only read: whatever it wrote could fall on the places
/// where BitLocker keeps its keys. Files on NTFS are changed on the page of files, and for that time macOS gives it back.
final class Opened {
    let lock: BitLocker
    let id: UInt64
    private var outlet: Outlet?, image = ""

    private static let guarded = NSLock()
    private static var all: [UInt64: Opened] = [:]
    static func of(_ p: Partition) -> Opened? { guarded.withLock { all[p.id] } }
    static var everything: [Opened] { guarded.withLock { Array(all.values) } }

    init(_ p: Partition, _ lock: BitLocker) { (id, self.lock) = (p.id, lock) }

    /// In Finder, only for reading.
    func show() throws {
        let outlet = try Outlet(lock.size) { [lock] in try lock.read($0, $1) }
        do {
            let said = try output("/usr/sbin/diskutil", ["image", "attach", "--readOnly", outlet.address])
            guard let name = said.firstMatch(of: #/disk[0-9]+/#) else { throw Trouble.failed(nil) }
            (self.outlet, image) = (outlet, String(name.output))
        } catch {
            outlet.close()
            throw error
        }
        outlet.settle()
        Self.guarded.withLock { Self.all[id] = self }
        for _ in 0..<100 where inside?.mounts.isEmpty != false { usleep(50_000) }
    }

    /// Finder gives it back. Somebody may be reading a file there: `Trouble.busy`.
    func hide() throws {
        guard !image.isEmpty else { return }
        do { try runDiskutil(["eject", image]) { _ in } } catch {
            guard let d = readDisks().first(where: { $0.bsd == image }) else { return gone() }
            let named = withHolders(error, d)
            try? runDiskutil(["mountDisk", image]) { _ in }
            throw named
        }
        gone()
    }

    /// Locked again: the key is forgotten.
    func close() throws {
        try hide()
        _ = Self.guarded.withLock { Self.all.removeValue(forKey: id) }
    }

    /// The disk is not there any more, or the app quits. Nothing can be lost: nothing was written.
    func drop() {
        outlet?.close()
        if !image.isEmpty {
            try? runDiskutil(["unmountDisk", "force", image]) { _ in }
            try? runDiskutil(["eject", image]) { _ in }
        }
        gone()
        _ = Self.guarded.withLock { Self.all.removeValue(forKey: id) }
    }

    private func gone() {
        outlet?.close()
        (outlet, image) = (nil, "")
    }

    private var inside: Partition? { readDisks().first { $0.bsd == image }?.partitions.first }

    /// The name, the format and the space come from what is behind the lock.
    static func fill(_ disks: [Disk], _ every: [Disk]) -> [Disk] {
        let all = guarded.withLock { Self.all }
        guard !all.isEmpty else { return disks }
        return disks.map { d in
            var d = d
            for (i, p) in d.partitions.enumerated() {
                guard let o = all[p.id] else { continue }
                var new = every.first { $0.bsd == o.image }?.partitions.first ?? p
                (new.start, new.size, new.id, new.bsd, new.isOpened) = (p.start, p.size, p.id, p.bsd, true)
                d.partitions[i] = new
            }
            return d
        }
    }
}
