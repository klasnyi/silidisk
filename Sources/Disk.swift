import Foundation

/// The English text is the key, the Russian one is in Resources/ru.lproj/Localizable.strings.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }
let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
func bytes(_ n: Int64) -> String { n.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)) }

enum Format: Equatable {
    case exFAT, fat32, fat, apfs, hfs, ntfs, raid
    case other(String)
    /// The names are those of DiskArbitration.
    init(kind: String, type: String?) {
        switch kind {
        case "exfat": self = .exFAT
        case "msdos": self = type?.contains("FAT32") == true ? .fat32 : .fat
        case "apfs": self = .apfs
        case "hfs": self = .hfs
        case "ntfs": self = .ntfs
        default: self = .other(kind.uppercased())
        }
    }
    var name: String {
        switch self {
        case .exFAT: "exFAT"
        case .fat32: "FAT32"
        case .fat: "FAT"
        case .apfs: "APFS"
        case .hfs: "Mac OS Extended"
        case .ntfs: "NTFS"
        case .raid: "RAID"
        case .other(let s): s
        }
    }
    /// What such a partition is for: the rules for its name are the same.
    var purpose: Purpose? {
        switch self {
        case .exFAT: .both
        case .fat32, .fat: .tv
        case .apfs, .hfs: .mac
        case .ntfs: .windows
        case .raid, .other: nil
        }
    }
    var note: String {
        switch self {
        case .exFAT: L("Format: exFAT. Opens both in Windows and on a Mac.")
        case .fat32: L("Format: FAT32. Opens almost everywhere. One file can be 4 GB at most.")
        case .apfs: L("Format: APFS. Opens only on a Mac.")
        case .ntfs: L("Format: NTFS. macOS only reads such disks; here files can be added, renamed and deleted.")
        case .fat: L("Format: FAT. Opens almost everywhere.")
        case .hfs: L("Format: Mac OS Extended. Opens only on a Mac.")
        case .raid: L("One volume lies on several disks at once. Erase it in Disk Utility, or the files on the others will be lost too.")
        case .other(let s): L("Format: \(s).")
        }
    }
}

struct Partition: Equatable {
    var label: String, size: Int64, used: Int64?, format: Format?  // nil: not recognised, never «empty»
    var start: Int64 = 0  // with the size it tells one partition from another: names like disk4s2 change places after any change of the table
    var id: UInt64 = 0  // of the record in IOKit
    var bsd = "", container = "", volumes: [String] = [], mounts: [String] = []  // container: the disk APFS makes for its volumes
    var mounted: [String] = []  // together with the volumes that are not shown, as those with the data of macOS
    var length: Int64?, block: Int64?  // of an NTFS volume: it is shorter than its partition when a change of the size was not finished
    var isShort: Bool { length.map { $0 + 4 << 20 < size } ?? false }
    var free: Int64? { used.map { (isShort ? length! : size) - $0 } }
    var isOpened = false  // locked with BitLocker, and the person has given the password
    var isDisguised = false  // locked with BitLocker, and in place of its files one sees a full FAT32 with a program for an older Windows
    var everything = 1  // how many volumes there are, connected or not, shown or not
    var name: String { label.isEmpty ? L("Untitled") : label }
}

/// A place on the disk that belongs to no partition.
struct Gap: Equatable {
    var start: Int64, size: Int64, after = ""  // the partition right before it, a hidden one as well
    static let least: Int64 = 256 << 20  // smaller ones are left between partitions by those who made them
    static let step: Int64 = 1 << 20
    static let suspicious: Int64 = 16 << 20  // so much may hide a partition that macOS does not show

    /// `taken`: all partitions, the hidden ones too.
    static func all(
        _ table: Disk.Table, _ size: Int64, _ sector: Int, _ taken: [(start: Int64, size: Int64, bsd: String)], least: Int64 = Gap.least
    ) -> [Gap] {
        guard table != .none else { return [] }
        // The table itself is at the start, and GPT has a copy of it at the end. MBR counts sectors in 32 bits.
        let end = table == .gpt ? size - 34 * Int64(sector) : min(size, Int64(sector) << 32)
        var gaps: [Gap] = []
        var free = step
        var last = ""
        for p in taken.sorted(by: { $0.start < $1.start }) + [(end, 0, "")] {
            let from = (free + step - 1) / step * step
            let to = p.start / step * step
            if to - from >= least { gaps.append(Gap(start: from, size: to - from, after: last)) }
            if p.start + p.size > free { (free, last) = (p.start + p.size, p.bsd) }
        }
        return gaps
    }
}

struct Disk: Equatable {
    enum Table { case gpt, mbr, none }
    enum Kind {
        case stick, card, external, builtIn
        var title: String {
            switch self {
            case .stick: L("Flash drive")
            case .card: L("Memory card")
            case .external: L("External disk")
            case .builtIn: L("Built-in disk")
            }
        }
        var symbol: String {
            switch self {
            case .stick: "mediastick"
            case .card: "sdcard"
            case .external: "externaldrive"
            case .builtIn: "internaldrive"
            }
        }
    }
    var id: UInt64  // of the record in IOKit: a new one every time the disk is connected
    var bsd: String, kind: Kind, model: String, serial: String, size: Int64, sector = 512, partitions: [Partition]
    var running = false, image = false, writable = true  // running: macOS has started from it
    var table = Table.none, gaps: [Gap] = [], entries = 0  // entries: partitions with the hidden ones
    var holes = false  // MBR: there are places that no partition known to macOS explains
    var logical = false
    var locked: Bool { kind == .builtIn || running }
    var raid: Bool { partitions.contains { $0.format == .raid } }
    var name: String { partitions.first?.name ?? (model.isEmpty ? kind.title : model) }
    /// All of the disk is meant, not only the first of its partitions.
    var whole: String { partitions.count == 1 || model.isEmpty ? name : model }
    /// Logical partitions of Windows lie inside another one that macOS does not show.
    /// The app itself holds the disk then, and macOS lets nobody change its table.
    var divisible: Bool { !locked && !raid && writable && table != .none && !logical && !isOpened }
    var isOpened: Bool { partitions.contains(where: \.isOpened) }
    var title: String { (model.isEmpty ? kind.title : "\(kind.title) \(model)") + ", " + bytes(size) }
}

/// What the disk is for. The person chooses this, the format and the partition table follow from it.
enum Purpose: CaseIterable {
    case both, tv, mac, windows
    /// MBR and FAT32 count sectors of 512 bytes in 32 bits.
    private static let limit: Int64 = 512 << 32
    private static let least: Int64 = 64 << 20
    var format: Format {
        switch self {
        case .both: .exFAT
        case .tv: .fat32
        case .mac: .apfs
        case .windows: .ntfs
        }
    }
    var symbol: String {
        switch self {
        case .both: "arrow.left.arrow.right"
        case .tv: "tv"
        case .mac: "laptopcomputer"
        case .windows: "pc"
        }
    }
    var title: String {
        switch self {
        case .both: L("For Windows and Mac")
        case .tv: L("For a TV or a car stereo")
        case .mac: L("Only for Mac")
        case .windows: L("Only for Windows")
        }
    }
    var note: String {
        switch self {
        case .both: L("The usual choice. Files can be of any size.")
        case .tv: L("Opens almost everywhere. One file can be 4 GB at most.")
        case .mac: L("Windows will not open such a disk.")
        case .windows: L("macOS only reads it, files are changed in this app.")
        }
    }
    func gpt(_ size: Int64) -> Bool { self == .mac || size > Self.limit }
    func table(_ size: Int64) -> String {
        if self == .mac { return L("Partition table: GPT. The app has chosen it: this is the usual one for a Mac.") }
        return gpt(size)
            ? L("Partition table: GPT. The app has chosen it: the disk is larger than 2 TB.")
            : L("Partition table: MBR. The app has chosen it: most devices understand it.")
    }

    /// Why this disk, or one partition of it, cannot be like that. macOS would find it out only after erasing.
    func problem(_ d: Disk, part size: Int64? = nil) -> String? {
        if self == .mac, size != nil, d.table == .mbr {
            // diskutil tries, fails, and the partition is gone from the table (seen 24.12.2026).
            return L("Not for one partition of this disk: its partition table is MBR. The whole disk can be formatted for a Mac.")
        }
        if let size, self == .tv || self == .mac, size < Self.least { return L("The partition is too small for this.") }
        // diskutil says so only when the table is written anew (measured 27.12.2026: no on 20 MB, yes on 34).
        if size == nil, self == .tv || self == .mac, d.size < 36 << 20 { return L("The disk is too small for this.") }
        if self == .tv, size ?? d.size > Self.limit { return L("Not for this disk: FAT32 cannot be larger than 2 TB.") }
        if self == .windows, d.sector != 512 {
            return L("Not for this disk: its sectors are \(d.sector) bytes, the app can only do 512 so far.")
        }
        return nil
    }

    /// The name as the disk will keep it.
    func diskName(_ typed: String) -> String {
        let n = typed.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        return self == .tv ? n.uppercased() : n
    }

    /// For those who do not want to think of a name: macOS makes no disk without one, and Windows gives a new one this name.
    var anyName: String { self == .tv ? "NEW VOLUME" : L("New Volume") }

    /// The rules of macOS, found out by trying them: Checks/Images.swift compares them with diskutil.
    func nameProblem(_ typed: String) -> String? {
        let n = diskName(typed)
        let most = self == .windows ? 32 : 11
        if n.isEmpty { return L("Enter a name.") }
        if self == .tv, !n.allSatisfy(\.isASCII) { return L("FAT32 takes only Latin letters and digits, for example MOVIES.") }
        let forbidden =
            switch self {
            case .tv: "\"*+,./:;<=>?[\\]|"
            case .mac: ""
            default: "\"*/:<>?\\|"
            }
        if let c = n.first(where: { forbidden.contains($0) }) { return L("The name cannot contain the character \(String(c))") }
        if n.hasPrefix(".") { return L("The name cannot start with a dot.") }
        // diskutil takes this word for an order not to format.
        if n.lowercased() == "%noformat%"
            || self != .mac && n.unicodeScalars.contains(where: { [.control, .format].contains($0.properties.generalCategory) })
        {
            return L("This name does not suit, choose another one.")
        }
        if self == .mac ? n.utf8.count > 255 : n.utf16.count > most {
            return self == .mac ? L("The name is too long.") : L("The name can be \(most) characters at most.")
        }
        return nil
    }
}
