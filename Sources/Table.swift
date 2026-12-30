import Foundation

/// The old partition table, MBR: four lines at the end of the first sector.
/// diskutil adds partitions only to GPT, so here the app writes the line itself. The other lines stay byte for byte.
struct MBR {
    struct Line: Equatable {
        var type: UInt8, start: Int64, size: Int64
        /// 05, 0F, 85: other partitions lie inside that one. EE: it only guards a GPT. 0 with a size: hidden from everybody on purpose.
        var isOdd: Bool { [0, 0x05, 0x0F, 0x85, 0xEE].contains(type) }
    }
    private(set) var sector: [UInt8]
    private static func place(_ i: Int) -> Int { 446 + 16 * i }

    init?(_ sector: [UInt8]) {
        guard sector.count >= 512, sector[510] == 0x55, sector[511] == 0xAA else { return nil }
        self.sector = sector
    }

    /// Those that tell of anything, in bytes.
    var lines: [Line] { (0..<4).filter { !isFree($0) }.map(line) }
    private func line(_ i: Int) -> Line {
        func number(_ at: Int) -> Int64 { (0..<4).reduce(0) { $0 | Int64(sector[Self.place(i) + at + $1]) << (8 * $1) } }
        return Line(type: sector[Self.place(i) + 4], start: number(8) * Int64(sector.count), size: number(12) * Int64(sector.count))
    }
    /// No type and no size: nothing is there, whatever the other bytes are.
    private func isFree(_ i: Int) -> Bool { line(i).type == 0 && line(i).size == 0 }

    /// Type 7 is for exFAT and NTFS; diskutil puts another one when it makes FAT32.
    mutating func add(_ start: Int64, _ size: Int64) throws {
        guard !lines.contains(where: { $0.isOdd || $0.start < start + size && start < $0.start + $0.size }),
            let free = (0..<4).first(where: isFree)
        else { throw Trouble.odd }
        let unit = Int64(sector.count)
        func bytes(_ n: Int64) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: (n / unit) >> (8 * $0)) } }
        // The old addresses by cylinders do not reach so far: FE FF FF stands for «look at the numbers».
        sector.replaceSubrange(
            Self.place(free)..<Self.place(free + 1), with: [0, 0xFE, 0xFF, 0xFF, 7, 0xFE, 0xFF, 0xFF] + bytes(start) + bytes(size))
    }

    mutating func resize(_ start: Int64, _ size: Int64) throws {
        let unit = Int64(sector.count)
        guard let i = (0..<4).first(where: { !isFree($0) && line($0).start == start }), size > 0, (start + size) / unit <= 1 << 32,
            !lines.contains(where: { $0.isOdd || $0.start > start && $0.start < start + size })
        else { throw Trouble.odd }
        let at = Self.place(i)
        sector.replaceSubrange(at + 5..<at + 8, with: [0xFE, 0xFF, 0xFF])
        sector.replaceSubrange(at + 12..<at + 16, with: (0..<4).map { UInt8(truncatingIfNeeded: (size / unit) >> (8 * $0)) })
    }
}

/// Tables the app has read itself, or left behind after its own work: there is nothing in them that macOS does not show.
final class Known {
    static let shared = Known()
    private struct Seen: Equatable { var places: [[Int64]], entries: Int, records: [UInt64] }
    private var tables: [UInt64: Seen] = [:]
    private let lock = NSLock()
    /// Whoever writes to the table, macOS makes new records of all partitions afterwards.
    private func now(_ d: Disk) -> Seen { Seen(places: d.places, entries: d.entries, records: d.partitions.map(\.id)) }
    func has(_ d: Disk) -> Bool { lock.withLock { tables[d.id] == now(d) } }
    func add(_ d: Disk) { lock.withLock { tables[d.id] = now(d) } }
    func forget(_ d: Disk) { lock.withLock { tables[d.id] = nil } }
    /// An extended partition with nothing in it is not shown by macOS, and diskutil spoils its line: the next change may cost the
    /// whole table (seen 25.12.2026). It can only be where no partition explains the place.
    func mustRead(_ d: Disk) -> Bool { d.table == .mbr && d.holes && !has(d) }
}

/// Every partition the person has seen is there, and nothing that was not shown.
private func isTheSame(_ lines: [[Int64]], _ d: Disk) -> Bool {
    lines.count == d.entries && d.partitions.allSatisfy { lines.contains([$0.start, $0.size]) }
}

/// `fd` is the whole disk. The table has to be the one the person has seen.
@discardableResult
func readTable(_ fd: Int32, _ d: Disk) throws -> MBR {
    var b = [UInt8](repeating: 0, count: d.sector)
    guard pread(fd, &b, b.count, 0) == b.count else { throw Trouble.unchanged(nil) }
    guard let table = MBR(b) else { throw Trouble.odd }
    let lines = table.lines
    guard !lines.contains(where: \.isOdd), isTheSame(lines.map { [$0.start, $0.size] }, d) else { throw Trouble.odd }
    return table
}

/// `fd` is the whole disk, open for writing by nobody else. `before` makes what has to be on the partition when the system sees it.
func addToTable(_ fd: Int32, _ d: Disk, _ start: Int64, _ size: Int64, _ before: () throws -> Void) throws {
    var table = try readTable(fd, d)
    try table.add(start, size)
    // What an old partition has left there must not come back to life.
    let zeros = [UInt8](repeating: 0, count: 1 << 20)
    guard pwrite(fd, zeros, zeros.count, off_t(start)) == zeros.count else { throw Trouble.unchanged(nil) }
    try before()
    var now = [UInt8](repeating: 0, count: table.sector.count)
    guard pwrite(fd, table.sector, table.sector.count, 0) == table.sector.count, pread(fd, &now, now.count, 0) == now.count,
        now == table.sector
    else { throw Trouble.failed(nil) }
}

/// The new partition table, GPT: a header of one sector, a list, and a copy of both at the end of the disk. macOS never uses the copy: with
/// a header that does not fit its list it shows no partitions at all (seen 30.12.2026).
struct GPT {
    /// The header and where it lies, in sectors.
    private var head: [UInt8], copy: [UInt8], back: Int64
    private(set) var list: [UInt8]
    private let one: Int, sector: Int
    private static let near: Int64 = 2  // where the first list usually lies
    private var far: Int64 { number(copy, 72) }
    private var place: Int64 { number(head, 72) }
    private var last: Int64 { number(head, 48) }

    /// Everything here may be damaged: no number is worked with before it is known to lie on the disk of `size` bytes.
    init(_ fd: Int32, _ sector: Int, _ size: Int64) throws {
        let end = size / Int64(sector)
        func read(_ at: Int64, _ count: Int) throws -> [UInt8] {
            var b = [UInt8](repeating: 0, count: count)
            guard at > 0, at < end, pread(fd, &b, count, off_t(at) * off_t(sector)) == count else { throw Trouble.odd }
            return b
        }
        func header(_ at: Int64) throws -> [UInt8] {
            let b = try read(at, sector)
            let size = Int(number(b, 12, 4))
            guard b.starts(with: Array("EFI PART".utf8)), size >= 92, size <= sector, number(b, 24) == at, number(b, 16, 4) == Self.sum(b, size) else {
                throw Trouble.odd
            }
            return b
        }
        self.sector = sector
        head = try header(1)
        back = number(head, 32)
        copy = try header(back)
        one = Int(number(head, 84, 4))
        guard one >= 128, one <= 4096, one % 8 == 0 else { throw Trouble.odd }
        let count = Int(number(head, 80, 4)) * one
        guard count > 0, count <= 1 << 20, number(copy, 80, 8) == number(head, 80, 8) else { throw Trouble.odd }
        list = try read(number(head, 72), (count + sector - 1) / sector * sector)
        guard number(head, 88, 4) == Int64(crc32(list.prefix(count))) else { throw Trouble.odd }
        // The copy of the list has to lie behind all partitions and before its header: it is written there without another look.
        let sectors = Int64(list.count / sector)
        guard last > 0, last < end, far > last, far < back, far + sectors <= back, place == far || place == Self.near,
            Self.near + sectors <= number(head, 40), number(head, 40) < end,
            // A line of the list tells of sectors on this disk, or nothing in it can be trusted.
            (0..<Int(number(head, 80, 4))).allSatisfy({ i in
                let (from, to) = (number(list, i * one + 32), number(list, i * one + 40))
                return !isTaken(i) || from > 0 && from <= to && to < end
            })
        else { throw Trouble.odd }
    }

    private static func sum(_ b: [UInt8], _ size: Int) -> Int64 {
        var b = Array(b.prefix(size))
        b.replaceSubrange(16..<20, with: [0, 0, 0, 0])
        return Int64(crc32(b[...]))
    }

    /// Those that are taken: which one, where it is, in bytes.
    var lines: [(index: Int, start: Int64, size: Int64)] {
        (0..<Int(number(head, 80, 4))).filter(isTaken).map { i in
            let (from, to) = (number(list, i * one + 32), number(list, i * one + 40))
            return (i, from * Int64(sector), (to - from + 1) * Int64(sector))
        }
    }

    private func isTaken(_ i: Int) -> Bool { list[i * one..<i * one + 16].contains { $0 != 0 } }

    mutating func resize(_ start: Int64, _ size: Int64) throws {
        // A disk copied to a larger one has a table for the smaller.
        let most = (last + 1) * Int64(sector) - start
        guard size <= most else { throw Trouble.smallTable(most / Gap.step * Gap.step) }
        guard let line = lines.first(where: { $0.start == start }), size > 0, size % Int64(sector) == 0, !lines.contains(where: { $0.start > start && $0.start < start + size })
        else { throw Trouble.odd }
        put(&list, line.index * one + 40, (start + size) / Int64(sector) - 1)
    }

    /// The first header is right all the time: while its list is written, it looks at the list of the copy. `write` puts the bytes into
    /// such a sector, and they are on the disk when it returns.
    mutating func write(_ fd: Int32, _ write: ([UInt8], Int64) throws -> Void) throws {
        func leading(_ h: [UInt8], to place: Int64) -> [UInt8] {
            var h = h
            put(&h, 72, place)
            put(&h, 88, Int64(crc32(list.prefix(Int(number(h, 80, 4)) * one))), 4)
            put(&h, 16, Self.sum(h, Int(number(h, 12, 4))), 4)
            return h
        }
        var near = place
        if place == far {
            // The power has gone in the middle of this once: both headers look at one list, and it must not be touched yet.
            near = Self.near
            var now = list
            guard pread(fd, &now, now.count, off_t(far) * off_t(sector)) == now.count else { throw Trouble.odd }
            let new = list
            list = now
            try write(now, near)
            try write(leading(head, to: near), 1)
            list = new
        }
        try write(list, far)
        copy = leading(copy, to: far)
        try write(copy, back)
        try write(leading(head, to: far), 1)
        try write(list, near)
        head = leading(head, to: near)
        try write(head, 1)
    }
}

private func number(_ b: [UInt8], _ at: Int, _ count: Int = 8) -> Int64 { (0..<count).reduce(0) { $0 | Int64(b[at + $1]) << (8 * $1) } }
private func put(_ b: inout [UInt8], _ at: Int, _ n: Int64, _ count: Int = 8) {
    for i in 0..<count { b[at + i] = UInt8(truncatingIfNeeded: n >> (8 * i)) }
}

/// The sum of GPT, the one of ZIP and Ethernet.
func crc32(_ b: ArraySlice<UInt8>) -> UInt32 {
    ~b.reduce(~0) { sum, byte in (0..<8).reduce(sum ^ UInt32(byte)) { s, _ in s >> 1 ^ (s & 1 == 1 ? 0xEDB8_8320 : 0) } }
}

/// Everything written so far is on the disk after this: DKIOCSYNCHRONIZECACHE from <sys/disk.h>.
func flush(_ fd: Int32) throws { guard ioctl(fd, 0x2000_6416) == 0 else { throw Trouble.failed(nil) } }

/// Another size for the partition that starts at `start`, and nothing else on the disk changes. `fd` is the whole disk, open for writing by
/// nobody else. The table has to be the one the person has seen. Nothing is written until what it gives back is called.
func resizeInTable(_ fd: Int32, _ d: Disk, _ start: Int64, _ size: Int64) throws -> () throws -> Void {
    if d.table == .mbr {
        var table = try readTable(fd, d)
        try table.resize(start, size)
        let new = table.sector
        return {
            guard pwrite(fd, new, new.count, 0) == new.count else { throw Trouble.failed(nil) }
            try flush(fd)
            guard try MBR(first(fd, d.sector))?.sector == new else { throw Trouble.failed(nil) }
        }
    }
    // Boot Camp and some other programs keep a second list of partitions for old systems there. It would go on telling of the old size.
    let old = try first(fd, d.sector)
    guard (0..<4).allSatisfy({ [0, 0xEE].contains(old[446 + 16 * $0 + 4]) }) else { throw Trouble.odd }
    var table = try GPT(fd, d.sector, d.size)
    guard isTheSame(table.lines.map { [$0.start, $0.size] }, d) else { throw Trouble.odd }
    try table.resize(start, size)
    return {
        try table.write(fd) { b, at in
            guard pwrite(fd, b, b.count, off_t(at) * off_t(d.sector)) == b.count else { throw Trouble.failed(nil) }
            try flush(fd)
        }
        guard try GPT(fd, d.sector, d.size).list == table.list else { throw Trouble.failed(nil) }
    }
}

private func first(_ fd: Int32, _ sector: Int) throws -> [UInt8] {
    var b = [UInt8](repeating: 0, count: sector)
    guard pread(fd, &b, sector, 0) == sector else { throw Trouble.failed(nil) }
    return b
}
