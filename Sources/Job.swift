import Foundation

/// What the person asks to do with a disk.
enum Job: Equatable {
    case erase(Purpose, String)  // the whole disk, one partition on it
    case format(Partition, Purpose, String)
    case create(Gap, Int64, Purpose, String)
    case delete(Partition)
    case rename(Partition, String)
    case resize(Partition, Int64)  // its files stay

    /// The files of this partition will be lost; the whole disk is another matter.
    var lost: Partition? {
        switch self {
        case .format(let p, _, _), .delete(let p): p
        case .erase, .create, .rename, .resize: nil
        }
    }

    var purpose: Purpose? {
        switch self {
        case .erase(let p, _), .format(_, let p, _), .create(_, _, let p, _): p
        case .resize(let p, _): p.format?.purpose
        case .delete, .rename: nil
        }
    }

    /// The name as the person has typed it.
    var typed: String {
        switch self {
        case .erase(_, let n), .format(_, _, let n), .create(_, _, _, let n), .rename(_, let n): n
        case .delete, .resize: ""
        }
    }

    /// Where on the disk the work goes on; nil for the whole disk.
    var place: Int64? {
        switch self {
        case .erase: nil
        case .format(let p, _, _), .delete(let p), .rename(let p, _), .resize(let p, _): p.start
        case .create(let g, _, _, _): g.start
        }
    }
    var isNew: Bool { if case .create = self { true } else { false } }
    var isSize: Bool { if case .resize = self { true } else { false } }

    /// The new name, as it will be on the disk.
    var name: String {
        switch self {
        case .erase(let p, let n), .format(_, let p, let n), .create(_, _, let p, let n): p.diskName(n)
        case .rename(let x, let n): x.format?.purpose?.diskName(n) ?? n
        case .delete(let p), .resize(let p, _): p.name
        }
    }

    /// Why this cannot be done with the disk, however sure the person is.
    func suits(_ d: Disk) -> Bool {
        switch self {
        case .erase(let p, let n): p.problem(d) == nil && p.nameProblem(n) == nil
        case .format(let x, let p, let n): d.divisible && p.problem(d, part: d.room(x).0) == nil && p.nameProblem(n) == nil
        case .create(let g, let size, let p, let n):
            d.divisible && d.problem(g) == nil && size >= Gap.least && size <= g.size && size % Gap.step == 0
                && p.problem(d, part: size) == nil && p.nameProblem(n) == nil
        case .delete: d.divisible
        case .rename(let x, let n): x.canBeRenamed && x.format!.purpose!.nameProblem(n) == nil && d.writable
        case .resize(let x, let size):
            d.divisible && d.canResize(x) && (size != x.size || x.isShort) && size <= d.most(x) && size >= Gap.least && (size % Gap.step == 0 || size == x.size)
                && x.format!.purpose!.problem(d, part: size) == nil
        }
    }

    /// The same work on the disk as it is now; nil if there is no such place on it any more.
    func on(_ d: Disk) -> Job? {
        func same(_ p: Partition) -> Partition? { d.partitions.first { $0.start == p.start && $0.size == p.size } }
        switch self {
        case .erase: return self
        case .format(let p, let q, let n): return same(p).map { .format($0, q, n) }
        case .create(let g, let size, let p, let n):
            return d.gaps.first { $0.start == g.start && $0.size == g.size }.map { .create($0, size, p, n) }
        case .delete(let p): return same(p).map { .delete($0) }
        case .rename(let p, let n): return same(p).map { .rename($0, n) }
        case .resize(let p, let size): return same(p).map { .resize($0, size) }
        }
    }

    /// The disk as it has to be afterwards.
    func result(_ d: Disk) -> Disk {
        var new = d
        func place(_ p: Partition) -> Int { d.partitions.firstIndex { $0.start == p.start }! }
        switch self {
        case .erase(let p, _):
            new.partitions = [Partition(label: name, size: d.size, used: 0, format: p.format)]
            new.gaps = []
        case .format(let x, let p, _):
            let (size, joined) = d.room(x)
            new.gaps.removeAll { $0 == joined }
            new.partitions[place(x)] = Partition(label: name, size: size, used: 0, format: p.format, start: x.start)
        case .create(let g, let size, let p, _):
            new.partitions.append(Partition(label: name, size: size, used: 0, format: p.format, start: g.start))
            new.partitions.sort { $0.start < $1.start }
            new.gaps.removeAll { $0 == g }
            if g.size - size >= Gap.least { new.gaps.append(Gap(start: g.start + size, size: g.size - size)) }
        case .delete(let x):
            new.partitions.remove(at: place(x))
            // The empty places on both sides become one with it.
            var free = Gap(start: x.start, size: x.size)
            for g in d.gaps {
                if abs(g.start + g.size - x.start) <= Gap.step { free = Gap(start: g.start, size: free.start + free.size - g.start) }
                if abs(x.start + x.size - g.start) <= Gap.step { free.size = g.start + g.size - free.start }
            }
            new.gaps = (d.gaps.filter { $0.start + $0.size <= free.start || $0.start >= free.start + free.size } + [free]).sorted {
                $0.start < $1.start
            }
        case .rename(let x, _): new.partitions[place(x)].label = name
        case .resize(let x, let size):
            let next = d.after(x)
            let end = next.map { $0.start + $0.size } ?? x.start + x.size
            new.partitions[place(x)].size = size
            new.gaps.removeAll { $0 == next }
            if end - x.start - size >= Gap.least { new.gaps.append(Gap(start: x.start + size, size: end - x.start - size, after: x.bsd)) }
        }
        return new
    }
}

extension Partition {
    /// One name, and macOS or the engine knows how to change it.
    var canBeRenamed: Bool { format?.purpose != nil && volumes.count < 2 && !isDisguised }
}

extension Disk {
    /// How large the partition will be when it gets another format. diskutil gives APFS the free place right after it (see `perform`).
    func room(_ p: Partition) -> (Int64, Gap?) {
        guard !p.container.isEmpty, let next = after(p) else { return (p.size, nil) }
        return (next.start + next.size - p.start, next)
    }

    /// The free place right behind the partition.
    func after(_ p: Partition) -> Gap? { gaps.first { abs(p.start + p.size - $0.start) <= Gap.step } }
    /// How large it may become: only what is right behind it can be added, and Windows takes no NTFS volume of more than 2³² - 1 blocks.
    func most(_ p: Partition) -> Int64 {
        guard let next = after(p) else { return p.size }
        let all = (next.start + next.size - p.start) / Gap.step * Gap.step
        return p.block.map { max(p.size, min(all, $0 * Int64(UInt32.max) / Gap.step * Gap.step)) } ?? all
    }

    /// macOS does it for its own formats, the app for NTFS; files on exFAT and FAT32 go to this Mac and back.
    func canResize(_ p: Partition) -> Bool {
        switch p.format {
        case .apfs: !p.container.isEmpty
        case .hfs: table == .gpt
        case .ntfs: sector == 512
        case .exFAT, .fat32: true
        default: false
        }
    }

    /// Why a partition cannot be created here.
    func problem(_ g: Gap) -> String? {
        if table == .mbr, entries > 3 {
            return L("The partition table of this disk takes four partitions at most. To create another one, delete one of them first.")
        }
        if table == .gpt, g.after.isEmpty, entries > 0 {
            return L("macOS cannot create a partition before the first one. Delete that one too, or format the whole disk.")
        }
        return nil
    }

    /// The partitions and the free places between them, from the start of the disk to its end.
    var pieces: [Piece] { pieces(like: self) }
    /// Every partition keeps the colour it has on the other disk.
    func pieces(like other: Disk) -> [Piece] {
        let all = partitions.map { p in Piece.partition(other.partitions.firstIndex { $0.start == p.start } ?? other.partitions.count, p) }
        return (all + gaps.map(Piece.gap)).sorted { $0.start < $1.start }
    }
    enum Piece {
        case partition(Int, Partition)
        case gap(Gap)
        var start: Int64 {
            switch self {
            case .partition(_, let p): p.start
            case .gap(let g): g.start
            }
        }
        var size: Int64 {
            switch self {
            case .partition(_, let p): p.size
            case .gap(let g): g.size
            }
        }
    }
}
