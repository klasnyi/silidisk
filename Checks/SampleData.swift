import AppKit

/// Everything the pictures show. All names, models and serial numbers are invented.
private let GB: Int64 = 1_000_000_000
let russian = Bundle.main.preferredLocalizations.first == "ru"
private func t(_ ru: String, _ en: String) -> String { russian ? ru : en }
let movies = t("КИНО", "MOVIES")
let archive = t("Архив", "Archive")
let untitled = t("Без имени", "Untitled")
let mac = t("Диск Mac", "Macintosh HD")

let sampleDisks = [
    Disk(
        id: 1, bsd: "disk91", kind: .stick, model: "Vela Mini", serial: "VM64-2207-K418", size: 64 * GB,
        partitions: [Partition(label: movies, size: 64 * GB - Gap.step, used: 41_300_000_000, format: .exFAT, start: Gap.step)],
        table: .mbr, entries: 1),
    Disk(
        id: 2, bsd: "disk92", kind: .external, model: "Orbita X1", serial: "OX1-90315-77", size: 1000 * GB,
        partitions: [
            Partition(label: archive, size: 500 * GB, used: 312 * GB, format: .ntfs, start: Gap.step),
            Partition(label: exchange, size: 300 * GB, used: 48_600_000_000, format: .exFAT, start: 501 * GB),
        ], table: .mbr, gaps: [Gap(start: 802 * GB, size: 190735 << 20)], entries: 2, holes: true),
    Disk(
        id: 3, bsd: "disk93", kind: .card, model: "Lumen SD", serial: "LSD-004418", size: 32 * GB,
        partitions: [Partition(label: "", size: 32 * GB, used: nil, format: nil)]),
    Disk(
        id: 4, bsd: "disk90", kind: .builtIn, model: "", serial: "", size: 500 * GB,
        partitions: [Partition(label: mac, size: 500 * GB, used: 318 * GB, format: .apfs, start: Gap.step)], table: .gpt, entries: 3),
]
let exchange = t("Обмен", "Exchange")

/// A large old disk with everything at once: many partitions, one of them not connected, FAT32 and NTFS impossible.
let crowded = Disk(
    id: 5, bsd: "disk94", kind: .external, model: "Kvant Station", serial: "", size: 4000 * GB, sector: 4096,
    partitions: [
        Partition(label: t("Фото", "Photos"), size: 2000 * GB, used: 1210 * GB, format: .exFAT, start: 1 * GB),
        Partition(label: t("Система", "System"), size: 890 * GB, used: 80 * GB, format: .ntfs, start: 2010 * GB),
        Partition(label: t("Музыка", "Music"), size: 890 * GB, used: nil, format: .hfs, start: 2905 * GB),
        Partition(label: "", size: 100 * GB, used: nil, format: nil, start: 3800 * GB),
        Partition(label: "BOOT", size: 1 * GB, used: 300_000_000, format: .fat32, start: 3900 * GB),
        Partition(label: t("Резерв", "Spare"), size: 98 * GB, used: 0, format: .apfs, start: 3902 * GB),
    ], table: .gpt, entries: 7)
/// A disk with files that can be kept, and what an interrupted work has left of it.
var fromWindows: Disk {
    var d = sampleDisks[0]
    d.partitions[0].format = .ntfs
    d.partitions[0].used = 12_400_000_000
    d.partitions[0].mounts = ["/Volumes/sample"]
    d.partitions[0].mounted = ["/Volumes/sample"]
    return d
}
let left = Kept(serial: sampleDisks[0].serial, size: sampleDisks[0].size, start: nil, name: movies, files: 1204, bytes: 12_400_000_000, safe: true)
/// The only partition has been deleted.
var divided: Disk {
    var d = sampleDisks[0]
    d = Job.delete(d.partitions[0]).result(d)
    d.entries = 0
    return d
}
var protected: Disk {
    var d = sampleDisks[2]
    d.id = 6
    d.writable = false
    d.partitions = [Partition(label: "CAMERA", size: 32 * GB, used: 9 * GB, format: .fat32, start: Gap.step)]
    d.table = .mbr
    return d
}

/// Answers instead of the system. The first disk is held at the first attempt, the card fails.
func sampleWork(
    _ all: [Disk] = sampleDisks, _ seconds: Double = 0.3,
    held: [Holder] = [Holder(name: "QuickTime Player", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/QuickTime Player.app"))]
) -> Work {
    var attempts = 0
    var disks = all
    func after(_ n: Double, _ run: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds * n, execute: run) }
    return Work(
        open: { _, done in done(false) },
        eject: { d, done in
            attempts += 1
            if attempts > 1 { disks.removeAll { $0.id == d.id } }
            done(attempts == 1 ? .busy([]) : nil, disks)
        },
        change: { d, job, said, done in
            said(L("Changing the partition table"))
            after(2) {
                if job.purpose != nil, d.partitions.contains(where: { $0.format == nil }) { return done(.lost, disks) }
                disks = disks.map { $0.id == d.id ? job.result($0) : $0 }
                done(nil, disks)
            }
        }, holders: { _, _ in held },
        keep: { d, job, _, said, moved, done in
            for (n, step) in KeepStep.allCases.enumerated() { after(Double(n)) { moved(step, 0.4) } }
            after(6) {
                disks = disks.map { old in
                    guard old.id == d.id else { return old }
                    var new = job.result(old)
                    new.partitions[0].used = old.partitions[0].used
                    return new
                }
                done(nil, disks)
            }
        },
        back: { _, _, moved, done in
            moved(.back, 0.4)
            after(2) { done(nil, disks) }
        }, waiting: { [] }, room: { 731 * GB }, reveal: { _ in })
}
