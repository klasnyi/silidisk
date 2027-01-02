import AppKit

/// Everything the pictures show. All names, models and serial numbers are invented.
private let GB: Int64 = 1_000_000_000
let russian = Bundle.main.preferredLocalizations.first == "ru"
private func t(_ ru: String, _ en: String) -> String { russian ? ru : en }
let movies = t("КИНО", "MOVIES")
let archive = t("Архив", "Archive")
let unnamed = "Lumen SD"  // a disk without a name is called by its model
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
/// The same large disk with both partitions connected.
var toResize: Disk {
    var d = sampleDisks[1]
    for i in d.partitions.indices {
        d.partitions[i].mounts = ["/Volumes/sample \(i)"]
        d.partitions[i].mounted = d.partitions[i].mounts
    }
    d.gaps = [Gap(start: 801 * GB, size: 189_000 << 20)]
    return d
}
let left = Kept(serial: sampleDisks[0].serial, size: sampleDisks[0].size, start: nil, name: movies, files: 1204, bytes: 12_400_000_000)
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
        change: { d, job, _, said, done in
            said(L("Changing the partition map"))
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
        }, waiting: { [] }, room: { 731 * GB }, reveal: { _ in },
        files: { _, _, done in done(.success(sampleFiles()), disks) },
        // What is typed says how it ends; the lock stays open after a mistake, as the real one.
        unlock: { d, p, lock, secret, done in
            let lock = lock ?? BitLocker(-1, p.size, 512)
            let ends: [String: Error] = [
                "wrong": BitLocker.Problem.secret, "other": BitLocker.Problem.plain, "half": BitLocker.Problem.unfinished, "no": Trouble.password, "busy": Trouble.busy([]), "odd": Trouble.failed(nil), "gone": Trouble.gone, "key": BitLocker.Problem.onlyKey, "shown": BitLocker.Problem.notShown,
            ]
            after(1) {
                if ends[secret] == nil {
                    disks = disks.map { old in
                        guard old.id == d.id, let i = old.partitions.firstIndex(where: { $0.start == p.start }) else { return old }
                        var new = old
                        (new.partitions[i].label, new.partitions[i].format, new.partitions[i].used, new.partitions[i].isOpened) = (reports, secret == "exfat" ? .exFAT : .ntfs, 9_400_000_000, true)
                        return new
                    }
                }
                done(lock, ends[secret], disks)
            }
        },
        relock: { p, done in
            attempts += 1
            if attempts > 1 { disks = all }
            done(attempts == 1 ? .busy([]) : nil, disks)
        })
}
let reports = t("Отчёты", "Reports")

private func day(_ d: Int, _ month: Int) -> Int64 { Int64(1_797_000_000 + (month * 31 + d - 380) * 86_400) * 1_000_000_000 }
let sampleThings = [
    Thing(name: t("Закаты", "Sunsets"), path: "", isFolder: true, changed: day(12, 12), id: 1), Thing(name: "IMG_0412.jpg", path: "", size: 4_100_000, changed: day(14, 12), id: 2),
    Thing(name: "IMG_0413.jpg", path: "", size: 3_800_000, changed: day(14, 12), id: 3), Thing(name: t("Водопад.mov", "Waterfall.mov"), path: "", size: 1_200_000_000, changed: day(15, 12), id: 4),
    Thing(name: t("Список на поездку 12:30.docx", "What to take 12:30.docx"), path: "", size: 48_000, changed: day(2, 11), id: 5), Thing(name: t("Зашифрованный.pdf", "Encrypted.pdf"), path: "", size: 910_000, changed: day(3, 10), id: 6, why: .encrypted),
]
/// The page of files with invented answers. `act`: what the work comes to.
func sampleFiles(_ onlyRead: NTFS.OnlyRead? = nil, whole: Bool = true, _ things: [Thing] = sampleThings, _ act: @escaping (Errand, Carrier, @escaping (Error?) -> Void) -> Void = { _, _, done in done(nil) }) -> OpenFiles {
    OpenFiles(
        onlyRead: onlyRead, look: { folder, done in done(.success(.init(things: things, whole: whole, free: 188 * GB, onlyRead: onlyRead))) }, count: { _, done in done(214) }, run: act,
        close: { done in done(nil, sampleDisks) })
}
