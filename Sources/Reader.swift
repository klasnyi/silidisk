import DiskArbitration
import Foundation
import IOKit

/// One IOMedia: a whole disk, a partition or a volume inside APFS.
private struct Media {
    let id: UInt64, above: [UInt64]  // the media it lies on, the nearest first
    let all: Set<UInt64>  // the same along every way up: a volume may lie on several disks at once
    let about: [String: Any], serial: String, base: Int64, place: Int, role: String, snapshot: Bool
    var content: String { about[kDADiskDescriptionMediaContentKey as String] as? String ?? "" }
    var bsd: String { about[kDADiskDescriptionMediaBSDNameKey as String] as? String ?? "" }
    var size: Int64 { number(kDADiskDescriptionMediaSizeKey) }
    var kind: String? { about[kDADiskDescriptionVolumeKindKey as String] as? String }
    var mount: String? { (about[kDADiskDescriptionVolumePathKey as String] as? URL)?.path }
    func text(_ k: CFString) -> String { (about[k as String] as? String ?? "").trimmingCharacters(in: .whitespaces) }
    func number(_ k: CFString) -> Int64 { (about[k as String] as? NSNumber)?.int64Value ?? 0 }
    func yes(_ k: CFString) -> Bool? { (about[k as String] as? NSNumber)?.boolValue }

    init?(_ service: io_service_t, _ session: DASession) {
        guard let disk = DADiskCreateFromIOMedia(nil, session, service), let about = DADiskCopyDescription(disk) as? [String: Any] else {
            return nil
        }
        self.about = about
        id = entryID(service)
        func own(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() }
        base = (own("Base") as? NSNumber)?.int64Value ?? 0
        place = (own("Partition ID") as? NSNumber)?.intValue ?? 0
        role = (own("Role") as? [String])?.first ?? ""
        snapshot = IOObjectConformsTo(service, "AppleAPFSSnapshot") != 0

        var above: [UInt64] = []
        var serial: String?
        var entry = service
        IOObjectRetain(entry)
        while true {
            var next: io_service_t = 0
            let more = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &next) == KERN_SUCCESS
            IOObjectRelease(entry)
            guard more else { break }
            entry = next
            if IOObjectConformsTo(entry, "IOMedia") != 0 { above.append(entryID(entry)) }
            // The number is on the drive itself or on its USB device. Higher up there are hubs with numbers of their own.
            func value(_ key: String) -> Any? {
                serial == nil ? IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue() : nil
            }
            if let s = (value("Device Characteristics") as? [String: Any])?["Serial Number"] as? String, !s.isEmpty { serial = s }
            if IOObjectConformsTo(entry, "IOUSBHostDevice") != 0 { serial = value("USB Serial Number") as? String ?? serial ?? "" }
        }
        self.above = above
        all = Media.everything(above: service)
        self.serial = (serial ?? "").trimmingCharacters(in: .whitespaces)
    }
}

extension Media {
    private static func everything(above entry: io_registry_entry_t) -> Set<UInt64> {
        var found: Set<UInt64> = []
        var parents: io_iterator_t = 0
        guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &parents) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(parents) }
        while case let p = IOIteratorNext(parents), p != 0 {
            if IOObjectConformsTo(p, "IOMedia") != 0 { found.insert(entryID(p)) }
            // Above the first disk there are only controllers.
            if IOObjectConformsTo(p, "IOBlockStorageDevice") == 0 { found.formUnion(everything(above: p)) }
            IOObjectRelease(p)
        }
        return found
    }
}

private func entryID(_ s: io_service_t) -> UInt64 {
    var id: UInt64 = 0
    IORegistryEntryGetRegistryEntryID(s, &id)
    return id
}

/// EFI and other partitions that hold no files of the person.
private let service: Set = [
    "C12A7328-F81F-11D2-BA4B-00A0C93EC93B", "E3C9E316-0B5C-4DB8-817D-F92DF00215AE", "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC", "EFI", "0xEF",
    "69646961-6700-11AA-AA11-00306543ECAC", "52637672-7900-11AA-AA11-00306543ECAC", "426F6F74-0000-11AA-AA11-00306543ECAC",
    "Apple_partition_map", "Apple_Boot",
]
private let serviceRoles: Set = ["Preboot", "Recovery", "VM", "Update", "Data", "Hardware", "xART", "Baseband", "Installer"]

/// All disks as they are at this moment, images of disks included.
func readDisks() -> [Disk] {
    guard let session = DASessionCreate(nil) else { return [] }
    var list: io_iterator_t = 0
    var all: [Media] = []
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &list)
    defer { IOObjectRelease(list) }
    repeat {  // a disk connected right now makes the list invalid
        IOIteratorReset(list)
        all = []
        while case let s = IOIteratorNext(list), s != 0 {
            if let m = Media(s, session) { all.append(m) }
            IOObjectRelease(s)
        }
    } while IOIteratorIsValid(list) == 0

    let hidden = Set(all.filter { service.contains($0.content) }.map(\.id))
    let root = stat("/").map { withUnsafeBytes(of: $0.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } }
    return all.filter(\.above.isEmpty).map { whole in
        let inside = all.filter { $0.above.last == whole.id }
        let every = inside.filter { $0.above == [whole.id] && $0.yes(kDADiskDescriptionMediaWholeKey) == false }
        let parts = every.filter { !hidden.contains($0.id) }.sorted { $0.base < $1.base }
        let table: Disk.Table =
            switch whole.content {
            case "GUID_partition_scheme": .gpt
            case "FDisk_partition_scheme": .mbr
            default: .none
            }
        // No partition table: the format may lie right on the disk. Nothing found there either is «not recognised».
        let bare = parts.isEmpty && (table == .none || whole.kind != nil)
        let partitions = (bare ? [whole] : parts).map { p -> Partition in
            // The volume lies on several disks at once, so nothing of it is told about this one.
            let shared = all.contains { $0.all.contains(p.id) && $0.all.count > $0.above.count }
            if shared || p.content == "Apple_RAID" || p.content.hasPrefix("52414944-") {
                return Partition(label: "", size: p.size, used: nil, format: .raid, start: p.base, bsd: p.bsd)
            }
            let volumes = all.filter { v in
                (v.id == p.id || v.above.contains(p.id)) && v.kind != nil && hidden.isDisjoint(with: v.above + [v.id])
                    && (!v.snapshot || v.mount == "/")
            }
            let main = volumes.filter { !serviceRoles.contains($0.role) }
            let apfs = p.content == "Apple_APFS" || p.content == "7C3457EF-0000-11AA-AA11-00306543ECAC"
            let container = apfs ? all.first { $0.above.contains(p.id) && $0.yes(kDADiskDescriptionMediaWholeKey) == true } : nil
            var new = partition(p, main.isEmpty ? volumes : main, container?.bsd ?? "", volumes.compactMap(\.mount))
            new.everything = all.filter { ($0.id == p.id || $0.above.contains(p.id)) && $0.kind != nil && !$0.snapshot }.count
            return new
        }
        let model = whole.text(kDADiskDescriptionDeviceModelKey)
        let vendor = whole.text(kDADiskDescriptionDeviceVendorKey)
        let link = whole.text(kDADiskDescriptionDeviceProtocolKey)
        let removable = whole.yes(kDADiskDescriptionMediaRemovableKey) == true
        let sector = Int(whole.number(kDADiskDescriptionMediaBlockSizeKey))
        // A card in the slot of the Mac is «internal» too, but it can be taken out. What is not known to be external is taken for built-in.
        let kind: Disk.Kind =
            !removable && whole.yes(kDADiskDescriptionDeviceInternalKey) != false
            ? .builtIn
            : link == "Secure Digital" || ["card", "reader", "sd/mmc"].contains(where: model.lowercased().contains)
                ? .card : removable ? .stick : .external
        return Disk(
            id: whole.id, bsd: whole.bsd, kind: kind, model: vendor.isEmpty || model.hasPrefix(vendor) ? model : "\(vendor) \(model)",
            serial: whole.serial, size: whole.size,
            sector: sector, partitions: partitions,
            running: ([whole] + inside).contains { "/dev/" + $0.bsd == root },
            image: link == "Virtual Interface", writable: whole.yes(kDADiskDescriptionMediaWritableKey) == true,
            table: bare ? .none : table,
            gaps: bare ? [] : Gap.all(table, whole.size, sector, every.map { ($0.base, $0.size, $0.bsd) }),
            entries: every.count,
            holes: !bare && table == .mbr
                && !Gap.all(table, whole.size, sector, every.map { ($0.base, $0.size, $0.bsd) }, least: Gap.suspicious).isEmpty,
            logical: table == .mbr && every.contains { $0.place > 4 })
    }.sorted { $0.bsd.localizedStandardCompare($1.bsd) == .orderedAscending }
}

/// What the window shows: an opened installer of some program is not a disk one looks for here.
func realDisks() -> [Disk] {
    let all = readDisks()
    return Opened.fill(all.filter { !$0.image }, all)
}

private func partition(_ p: Media, _ volumes: [Media], _ container: String, _ mounted: [String]) -> Partition {
    var names: [String] = []
    for v in volumes {
        let n = v.text(kDADiskDescriptionVolumeNameKey)
        if !n.isEmpty, !names.contains(n) { names.append(n) }
    }
    let mounts = volumes.compactMap(\.mount)
    let space = (mounts.first ?? mounted.first).flatMap(stat)
    let format = volumes.first.map { Format(kind: $0.kind!, type: $0.text(kDADiskDescriptionVolumeTypeKey)) } ?? (container.isEmpty ? nil : .apfs)
    let length = format == .ntfs ? space.map { Int64($0.f_blocks) * Int64($0.f_bsize) } : nil
    // Volumes of APFS share the free space, so what is taken is counted from it.
    var found = Partition(
        label: names.joined(separator: ", "), size: p.size,
        used: space.flatMap {
            let left = (length ?? p.size) - Int64($0.f_bavail) * Int64($0.f_bsize)
            return left < 0 ? nil : left
        },
        format: format,
        start: p.base, id: p.id, bsd: p.bsd, container: container, volumes: volumes.map(\.bsd), mounts: mounts,
        mounted: mounted)
    found.content = p.content
    (found.length, found.block) = (length, format == .ntfs ? space.map { Int64($0.f_bsize) } : nil)
    // Only a full one is looked into: for that macOS may ask the person whether the app may see the files of the disk.
    found.isDisguised = format == .fat32 && Disguised.check(p.id, mounts.first.map { found.free == 0 && access($0 + "/BitLockerToGo.exe", F_OK) == 0 })
    return found
}

/// Partitions that have turned out to be locked, by their records in IOKit: not connected, such a one looks like any other FAT32.
private enum Disguised {
    private static let guarded = NSLock()
    private static var all: Set<UInt64> = []
    /// `looks`: what is seen on it now; nil: it is not connected.
    static func check(_ id: UInt64, _ looks: Bool?) -> Bool {
        guarded.withLock {
            if looks == true { all.insert(id) } else if looks == false { all.remove(id) }
            return all.contains(id)
        }
    }
}

private func stat(_ path: String) -> statfs? {
    var s = statfs()
    return statfs(path, &s) == 0 ? s : nil
}

/// Calls back when the system says that something has happened to a disk. Between the events it does nothing. Stays until the app quits.
final class DiskWatcher {
    private let queue = DispatchQueue(label: "disks"), session = DASessionCreate(nil)!, look: () -> [Disk], changed: ([Disk]) -> Void
    private var waiting = false

    init(_ look: @escaping () -> [Disk] = realDisks, _ changed: @escaping ([Disk]) -> Void) {
        self.look = look
        self.changed = changed
        let me = Unmanaged.passRetained(self).toOpaque()
        let event: DADiskAppearedCallback = { _, me in Unmanaged<DiskWatcher>.fromOpaque(me!).takeUnretainedValue().read() }
        DARegisterDiskAppearedCallback(session, nil, event, me)
        DARegisterDiskDisappearedCallback(session, nil, event, me)
        DARegisterDiskDescriptionChangedCallback(
            session, nil, nil, { _, _, me in Unmanaged<DiskWatcher>.fromOpaque(me!).takeUnretainedValue().read() }, me)
        DASessionSetDispatchQueue(session, queue)
    }

    func refresh() { queue.async { self.read() } }

    /// One connected disk brings a dozen events.
    private func read() {
        guard !waiting else { return }
        waiting = true
        queue.asyncAfter(deadline: .now() + 0.1) { [self] in
            waiting = false
            let disks = look()
            DispatchQueue.main.async { self.changed(disks) }
        }
    }
}
