import Foundation

/// An NTFS partition while its page is open: it is taken from macOS, and the person works with its files. The disk is marked as closed after
/// every piece of work, so it may be taken out between them. One caller at a time.
final class Shelf {
    let disk: Disk, partition: Partition
    let place: DiskPlace
    /// nil: files can be changed.
    var onlyRead: NTFS.OnlyRead? { place.volume.onlyRead ?? (isRootWhole ? nil : .damaged) }
    private let isRootWhole: Bool
    private let tools: Tools, images: Bool

    /// Asks for the password of macOS. Whatever goes wrong, macOS gets the partition back.
    static func open(_ d: Disk, _ p: Partition) throws -> Shelf { try Shelf(d, p, Tools(), images: false) }
    init(_ d: Disk, _ p: Partition, _ t: Tools, images: Bool) throws {
        func found() throws -> (Disk, Partition) {
            let now = try verified(d, t, images)
            guard let same = now.partitions.first(where: { $0.start == p.start && $0.size == p.size }), same.format == .ntfs else { throw Trouble.changed }
            return (now, same)
        }
        let (now, part) = try found()
        (disk, partition, tools, self.images) = (now, part, t, images)
        if !part.mounts.isEmpty {
            do { try t.diskutil(["unmount", part.bsd]) { _ in } } catch {
                var only = now
                only.partitions = [part]
                throw withHolders(error, only)
            }
        }
        do {
            let fd = try t.open("/dev/r" + part.bsd)
            // The window with the password may have stayed open for long.
            guard let still = try? found().1, still.bsd == part.bsd, still.mounts.isEmpty else {
                Darwin.close(fd)
                throw Trouble.changed
            }
            let volume = try NTFS(fd, part.size, now.sector, writable: true)
            place = DiskPlace(volume)
            do {
                // What is not whole lies in the root, so with a damaged root there is no place for it.
                isRootWhole = try volume.onlyRead != nil || place.tidy()
            } catch {
                try? volume.close()  // or macOS could not have it
                throw error
            }
        } catch {
            try? t.diskutil(["mount", part.bsd]) { _ in }
            throw error
        }
    }

    func isThere() -> Bool { tools.disks().contains { $0.id == disk.id } }

    /// One piece of work. Whatever its end is, the disk is left closed; if that fails, nothing else matters.
    func work<T>(_ act: (NTFS) throws -> T) throws -> T {
        let done = Result { try act(place.volume) }
        if place.volume.onlyRead == nil { do { try place.rest() } catch { throw CarryTrouble.gone } }
        return try done.get()
    }

    /// macOS gets the partition back. An error: it is not marked as closed.
    func close() throws {
        // «Done» and at once «Quit»: the second one has to hear the same.
        if let closed { return try closed.get() }
        let done = Result { try place.volume.close() }
        closed = done
        try? tools.diskutil(["mount", partition.bsd]) { _ in }
        try done.get()
    }
    private var closed: Result<Void, Error>?
}
