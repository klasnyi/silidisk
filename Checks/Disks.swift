import CryptoKit
import Foundation

/// Disks divided by the app, for Windows to look at: raw images, and a list of what has to be on them.
func makeDisks(in folder: String) {
    var list: [[String: Any]] = []
    func disk(_ name: String, _ table: String, _ parts: [String], _ work: (Image, (Job) -> Void, (String) -> Partition) -> Void) {
        let i = Image(folder, "3g")
        i.layout([table] + parts)
        work(
            i,
            { job in
                for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
                do { try performInChecks(job, i.disk, tools: ownTools, images: true) } catch { check("\(name): \(job)", false, "\(error)") }
            }, { label in i.disk.partitions.first { $0.label.precomposedStringWithCanonicalMapping == label }! })
        var volumes: [[String: Any]] = []
        for p in i.disk.partitions {
            var text: String?
            if p.format != .ntfs, p.format != .apfs, let mount = p.mounts.first {
                text = "\(p.name) \(UUID())"
                try! text!.write(toFile: mount + "/Файл Ёж.txt", atomically: false, encoding: .utf8)
            }
            volumes.append([
                "label": p.label.precomposedStringWithCanonicalMapping, "format": p.format!.name, "size": p.size, "start": p.start,
                "text": text as Any? ?? NSNull(),
            ])
        }
        list.append(["name": name, "table": table, "volumes": volumes, "free": i.disk.gaps.map(\.size)])
        // Somebody else may be reading the new files right now, Spotlight for one.
        let free = (0..<20).contains { _ in
            i.detach()
            return i.connected == nil || sleep(1) != 0
        }
        check(
            "\(name): the raw disk",
            free && run("/usr/bin/hdiutil", "convert", i.file, "-quiet", "-format", "UDTO", "-o", "\(folder)/\(name)").code == 0, "disconnected: \(free)")
    }
    disk("mbr", "MBR", ["ExFAT", "ONE", "700m", "MS-DOS FAT32", "TWO", "700m", "ExFAT", "THREE", "R"]) { i, act, p in
        act(.delete(p("TWO")))
        act(.create(i.disk.gaps[0], 300 << 20, .windows, "Первый NTFS"))
        act(.create(i.disk.gaps[0], i.disk.gaps[0].size, .tv, "MOVIES"))
        act(.rename(p("Первый NTFS"), "Кино, имя подлиннее"))
        act(.rename(p("ONE"), "Йод и Ёж"))
    }
    disk("gpt", "GPT", ["ExFAT", "ONE", "700m", "APFS", "TWO", "700m", "ExFAT", "THREE", "R"]) { i, act, p in
        act(.format(p("TWO"), .windows, "Вместо APFS"))
        act(.delete(p("ONE")))
        act(.create(i.disk.gaps[0], 300 << 20, .both, "ONE NEW"))
        act(.create(i.disk.gaps[0], i.disk.gaps[0].size, .tv, "MOVIES"))
    }
    for table in ["MBR", "GPT"] {
        disk("halves-" + table.lowercased(), table, ["ExFAT", "ONE", "R"]) { i, act, p in
            act(.delete(p("ONE")))
            act(.create(i.disk.gaps[0], 1 << 30, .both, "FIRST"))
            act(.create(i.disk.gaps[0], 1 << 30, .windows, "Вторая половина"))
        }
    }
    try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: folder + "/disks.json"))
}
