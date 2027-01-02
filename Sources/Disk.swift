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
        case .exFAT: L("Format: exFAT. For Windows and macOS.")
        case .fat32: L("Format: FAT32. For most devices. Files up to 4 GB.")
        case .apfs: L("Format: APFS. For macOS.")
        case .ntfs: L("Format: NTFS. For Windows. Read-only in Finder, writing is done by Silidisk.")
        case .fat: L("Format: FAT. For most devices.")
        case .hfs: L("Format: Mac OS Extended. For macOS.")
        case .raid: L("The volume spans several disks. Erase it in Disk Utility, otherwise the files on the other disks will be lost.")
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
    var content = ""  // what the partition table says it is
    var isDisguised = false  // locked with BitLocker, and in place of its files one sees a full FAT32 with a program for an older Windows
    var everything = 1  // how many volumes there are, connected or not, shown or not
    var name: String { label.isEmpty ? L("Untitled") : label }
    /// What is on it when macOS does not know its format. Only a guess: for the truth the disk has to be read, and that takes a password.
    enum Guess { case windows, linux, nothing }
    var guess: Guess {
        switch content.uppercased() {
        case "WINDOWS_NTFS", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7", "MICROSOFT BASIC DATA": .windows
        // Files, LVM, RAID.
        case "LINUX", "LINUX_LVM", "0FC63DAF-8483-4772-8E79-3D69D8477DE4", "E6D6D379-F507-44C2-A23C-238F2A3DF928", "A19D880F-05FC-4D3B-A006-743F0F84911E": .linux
        default: .nothing
        }
    }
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
    /// A disk without a name is called by its model: two of them would be «Untitled» both.
    var name: String { partitions.first.flatMap { $0.label.isEmpty ? nil : $0.label } ?? (model.isEmpty ? kind.title : model) }
    /// Logical partitions of Windows lie inside another one that macOS does not show.
    /// The app itself holds the disk then, and macOS lets nobody change its table.
    var divisible: Bool { !locked && !raid && writable && table != .none && !logical && !isOpened }
    var isOpened: Bool { partitions.contains(where: \.isOpened) }
    var title: String { (model.isEmpty ? kind.title : "\(kind.title) \(model)") + ", " + bytes(size) }
}

/// The formats the app makes, each for some devices; the partition table follows from it.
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
        case .tv: "externaldrive"
        case .mac: "laptopcomputer"
        case .windows: "pc"
        }
    }
    var title: String {
        switch self {
        case .both: L("For Windows and macOS")
        case .tv: L("For most devices")
        case .mac: L("For macOS")
        case .windows: L("For Windows")
        }
    }
    var note: String {
        switch self {
        case .both: L("For Windows and macOS. No limit on file size.")
        case .tv: L("For most devices, including older ones. Files up to 4 GB.")
        case .mac: L("For macOS. Doesn’t open in Windows.")
        case .windows: L("For Windows. Read-only in macOS, writing is done by Silidisk.")
        }
    }
    func gpt(_ size: Int64) -> Bool { self == .mac || size > Self.limit }
    func table(_ size: Int64) -> String {
        if self == .mac { return L("Partition map: GPT (standard for a Mac).") }
        return gpt(size)
            ? L("Partition map: GPT (the disk is larger than 2 TB).")
            : L("Partition map: MBR (supported by most devices).")
    }

    /// Why this disk, or one partition of it, cannot be like that. macOS would find it out only after erasing.
    func problem(_ d: Disk, part size: Int64? = nil) -> String? {
        if self == .mac, size != nil, d.table == .mbr {
            // diskutil tries, fails, and the partition is gone from the table (seen 24.12.2026).
            return L("Unavailable for a partition on a disk with an MBR map. APFS is available only for the whole disk.")
        }
        if let size, self == .tv || self == .mac, size < Self.least { return L("Unavailable: the partition is too small.") }
        // diskutil says so only when the table is written anew (measured 27.12.2026: no on 20 MB, yes on 34).
        if size == nil, self == .tv || self == .mac, d.size < 36 << 20 { return L("Unavailable: the disk is too small.") }
        if self == .tv, size ?? d.size > Self.limit { return L("Unavailable: FAT32 can’t be larger than 2 TB.") }
        if self == .windows, d.sector != 512 {
            return L("Unavailable: the disk has \(d.sector)-byte sectors, only 512 is supported.")
        }
        return nil
    }

    /// The name as the disk will keep it.
    func diskName(_ typed: String) -> String {
        let n = typed.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        return self == .tv ? n.uppercased() : n
    }

    /// The name in letters this format takes: «КИНО» becomes «KINO». nil: nothing is left of it.
    func fitting(_ name: String) -> String? {
        guard self == .tv, let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) else { return nil }
        let n = String(latin.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || " -_".contains($0)) }.prefix(11)).trimmingCharacters(in: .whitespaces)
        return n.isEmpty || nameProblem(n) != nil ? nil : n
    }

    /// For those who do not want to think of a name: macOS makes no disk without one, and Windows gives a new one this name.
    var anyName: String { self == .tv ? "NEW VOLUME" : L("New Volume") }

    /// The rules of macOS, found out by trying them: Checks/Images.swift compares them with diskutil.
    func nameProblem(_ typed: String) -> String? {
        let n = diskName(typed)
        let most = self == .windows ? 32 : 11
        if n.isEmpty { return L("Enter a name.") }
        if self == .tv, !n.allSatisfy(\.isASCII) { return L("In FAT32, a name can contain only Latin letters and digits, for example MOVIES.") }
        let forbidden =
            switch self {
            case .tv: "\"*+,./:;<=>?[\\]|"
            case .mac: ""
            default: "\"*/:<>?\\|"
            }
        if let c = n.first(where: { forbidden.contains($0) }) { return L("The name can’t contain the character \(String(c))") }
        if n.hasPrefix(".") { return L("The name can’t start with a dot.") }
        // diskutil takes this word for an order not to format.
        if n.lowercased() == "%noformat%"
            || self != .mac && n.unicodeScalars.contains(where: { [.control, .format].contains($0.properties.generalCategory) })
        {
            return L("The name isn’t valid. Enter another one.")
        }
        if self == .mac ? n.utf8.count > 255 : n.utf16.count > most {
            return self == .mac ? L("The name is too long.") : L("Maximum number of characters in a name: \(most).")
        }
        return nil
    }
}
