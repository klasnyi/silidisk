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

/// `fd` is the whole disk. The table has to be the one the person has seen: every partition is there, and nothing that was not shown.
@discardableResult
func readTable(_ fd: Int32, _ d: Disk) throws -> MBR {
    var b = [UInt8](repeating: 0, count: d.sector)
    guard pread(fd, &b, b.count, 0) == b.count else { throw Trouble.unchanged(nil) }
    guard let table = MBR(b) else { throw Trouble.odd }
    let lines = table.lines
    guard lines.count == d.entries, !lines.contains(where: \.isOdd),
        d.partitions.allSatisfy({ p in lines.contains { $0.start == p.start && $0.size == p.size } })
    else { throw Trouble.odd }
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
