import Foundation

/// Disks divided by the app, for Windows to look at: raw images, and a list of what has to be on them.
func makeDisks(in folder: String) {
    var list: [[String: Any]] = []
    var kept: [String: String] = [:]  // the files before their disk got another format
    var dates: [String: [Int64]] = [:]  // when they were made and changed, for the disk written past macOS
    func expect(_ w: Written) {
        // Windows shows what a Mac writes in place of the characters it does not take.
        func there(_ path: String) -> String {
            path.split(separator: "/").map { n in
                let n = n.replacing(":", with: "\u{F022}").replacing("?", with: "\u{F025}")
                return n.hasSuffix(".") ? n.dropLast() + "\u{F029}" : n
            }.joined(separator: "/").precomposedStringWithCanonicalMapping
        }
        kept = Dictionary(uniqueKeysWithValues: w.files.map { (there($0.key), sum(Data($0.value.data))) })
        dates = Dictionary(uniqueKeysWithValues: w.files.map { (there($0.key), [$0.value.made, $0.value.changed]) })
    }
    func disk(_ name: String, _ table: String, _ parts: [String], becomes: String? = nil, _ work: (Image, (Job) -> Void, (String) -> Partition) -> Void) {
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
                "text": text as Any? ?? NSNull(), "files": kept, "dates": dates,
            ])
        }
        list.append(["name": name, "table": becomes ?? table, "volumes": volumes, "free": i.disk.gaps.map(\.size)])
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
    for (name, purpose) in [("kept-exfat", Purpose.both), ("kept-fat32", .tv)] {
        disk(name, "GPT", ["APFS", "OLD", "R"], becomes: "MBR") { i, _, _ in
            fill(rootOf(i))
            kept = sums(rootOf(i))
            let trouble = Desk(home: URL(fileURLWithPath: folder + "/home")).attempt(i, purpose)
            check("\(name): another format, \(kept.count) files stay", trouble == nil && kept.count > 300, "\(String(describing: trouble))")
        }
    }
    disk("written", "MBR", ["ExFAT", "ONE", "R"]) { i, act, p in
        act(.format(p("ONE"), .windows, "Записано с Mac"))
        do {
            let v = try openToWrite(i)
            let w = try writeFiles(v)
            try v.close()
            expect(w)
        } catch { check("written: the work goes on to the end", false, "\(error)") }
    }
    for table in ["MBR", "GPT"] {
        disk("resized-" + table.lowercased(), table, ["ExFAT", "ONE", "R"]) { i, act, p in
            act(.format(p("ONE"), .windows, "Другой размер"))
            do {
                let v = try openToWrite(i)
                let w = try writeFarFiles(v, 1200)
                try v.close()
                insist("mount", i.disk.partitions[0].bsd)
                act(.resize(p("Другой размер"), 700 << 20))
                act(.resize(p("Другой размер"), 1500 << 20))
                expect(w)
            } catch { check("resized: the work goes on to the end", false, "\(error)") }
        }
    }
    disk("carried", "MBR", ["ExFAT", "ONE", "R"]) { i, act, p in
        act(.format(p("ONE"), .windows, "Со страницы"))
        dates = [:]
        do {
            kept = try workOnThePage(folder, i)
            if rootOf(i) == "/nowhere" { insist("mount", i.disk.partitions[0].bsd) }
            let there = sums(rootOf(i))
            check("carried: macOS sees what was carried, \(kept.count) files", there == kept && kept.count > 300, difference(kept, there))
        } catch { check("carried: the work goes on to the end", false, "\(error)") }
    }
    try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: folder + "/disks.json"))
}

/// What every file has to be when Windows reads it.
private func sums(_ root: String) -> [String: String] {
    var all: [String: String] = [:]
    for path in everyName(root) where !isMadeByMac(path) {
        let name = String(path.dropFirst(root.count + 1))
        var s = stat()
        guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, !isService(String(name.split(separator: "/")[0])) else { continue }
        all[name.precomposedStringWithCanonicalMapping] = sum(try! Data(contentsOf: URL(fileURLWithPath: path)))
    }
    return all
}
