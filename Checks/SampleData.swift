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
        partitions: [Partition(label: movies, size: 64 * GB, used: 41_300_000_000, format: .exFAT)]),
    Disk(
        id: 2, bsd: "disk92", kind: .external, model: "Orbita X1", serial: "OX1-90315-77", size: 1000 * GB,
        partitions: [
            Partition(label: archive, size: 700 * GB, used: 512 * GB, format: .ntfs),
            Partition(label: t("Обмен", "Exchange"), size: 300 * GB, used: 48_600_000_000, format: .exFAT),
        ]),
    Disk(
        id: 3, bsd: "disk93", kind: .card, model: "Lumen SD", serial: "LSD-004418", size: 32 * GB,
        partitions: [Partition(label: "", size: 32 * GB, used: nil, format: nil)]),
    Disk(
        id: 4, bsd: "disk90", kind: .builtIn, model: "", serial: "", size: 500 * GB,
        partitions: [Partition(label: mac, size: 500 * GB, used: 318 * GB, format: .apfs)]),
]

/// A large old disk with everything at once: many partitions, one of them not connected, FAT32 and NTFS impossible.
let crowded = Disk(
    id: 5, bsd: "disk94", kind: .external, model: "Kvant Station", serial: "", size: 4000 * GB, sector: 4096,
    partitions: [
        Partition(label: t("Фото", "Photos"), size: 2000 * GB, used: 1210 * GB, format: .exFAT),
        Partition(label: t("Система", "System"), size: 900 * GB, used: 80 * GB, format: .ntfs),
        Partition(label: t("Музыка", "Music"), size: 900 * GB, used: nil, format: .hfs),
        Partition(label: "", size: 100 * GB, used: nil, format: nil),
        Partition(label: "BOOT", size: 1 * GB, used: 300_000_000, format: .fat32),
        Partition(label: t("Резерв", "Spare"), size: 99 * GB, used: 0, format: .apfs),
    ])
var protected: Disk {
    var d = sampleDisks[2]
    d.id = 6
    d.writable = false
    d.partitions = [Partition(label: "CAMERA", size: 32 * GB, used: 9 * GB, format: .fat32)]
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
        erase: { d, p, name, said, done in
            said(L("Creating the partition table"))
            after(2) {
                if d.partitions[0].format == nil { return done(.lost, disks) }
                disks = disks.map {
                    var x = $0
                    if x.id == d.id { x.partitions = [Partition(label: p.diskName(name), size: x.size, used: 0, format: p.format)] }
                    return x
                }
                done(nil, disks)
            }
        }, holders: { _, _ in held })
}
