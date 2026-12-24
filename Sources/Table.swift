import Foundation

/// The old partition table, MBR: four lines at the end of the first sector.
/// diskutil adds partitions only to GPT, so here the app writes the line itself. The other lines stay byte for byte.
struct MBR {
    struct Line: Equatable { var type: UInt8, start: Int64, size: Int64 }
    private(set) var sector: [UInt8]
    private static func place(_ i: Int) -> Int { 446 + 16 * i }

    init?(_ sector: [UInt8]) {
        guard sector.count >= 512, sector[510] == 0x55, sector[511] == 0xAA else { return nil }
        self.sector = sector
    }

    /// Those in use, in bytes.
    var lines: [Line] {
        (0..<4).compactMap { i in
            func number(_ at: Int) -> Int64 { (0..<4).reduce(0) { $0 | Int64(sector[Self.place(i) + at + $1]) << (8 * $1) } }
            let type = sector[Self.place(i) + 4]
            return type == 0 ? nil : Line(type: type, start: number(8) * Int64(sector.count), size: number(12) * Int64(sector.count))
        }
    }

    /// Type 7 is for exFAT and NTFS; diskutil puts another one when it makes FAT32.
    mutating func add(_ start: Int64, _ size: Int64) throws {
        // 05, 0F, 85: other partitions lie inside that one. EE: it only guards a GPT.
        guard !lines.contains(where: { [0x05, 0x0F, 0x85, 0xEE].contains($0.type) }),
            !lines.contains(where: { $0.start < start + size && start < $0.start + $0.size }),
            let free = (0..<4).first(where: { i in sector[Self.place(i)..<Self.place(i + 1)].allSatisfy { $0 == 0 } })
        else { throw Trouble.changed }
        let unit = Int64(sector.count)
        func bytes(_ n: Int64) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: (n / unit) >> (8 * $0)) } }
        // The old addresses by cylinders do not reach so far: FE FF FF stands for «look at the numbers».
        sector.replaceSubrange(
            Self.place(free)..<Self.place(free + 1), with: [0, 0xFE, 0xFF, 0xFF, 7, 0xFE, 0xFF, 0xFF] + bytes(start) + bytes(size))
    }
}

/// `fd` is the whole disk, open for writing by nobody else. `before` makes what has to be on the partition when the system sees it.
func addToTable(_ fd: Int32, _ d: Disk, _ start: Int64, _ size: Int64, _ before: () throws -> Void) throws {
    func read() throws -> MBR {
        var b = [UInt8](repeating: 0, count: d.sector)
        guard pread(fd, &b, b.count, 0) == b.count, let table = MBR(b) else { throw Trouble.changed }
        return table
    }
    var table = try read()
    let lines = table.lines
    // The disk is the one the person has seen: every partition is there, and none that was not shown.
    guard lines.count == d.entries, d.partitions.allSatisfy({ p in lines.contains { $0.start == p.start && $0.size == p.size } }) else {
        throw Trouble.changed
    }
    try table.add(start, size)
    // What an old partition has left there must not come back to life.
    let zeros = [UInt8](repeating: 0, count: 1 << 20)
    guard pwrite(fd, zeros, zeros.count, off_t(start)) == zeros.count else { throw Trouble.unchanged(nil) }
    try before()
    guard pwrite(fd, table.sector, table.sector.count, 0) == table.sector.count, try read().sector == table.sector else {
        throw Trouble.failed(nil)
    }
}
