import AppKit

/// The disks of this Mac, only by reading: the app against diskutil. Neither names nor numbers are printed.
func checkReal(_ folder: String) {
    let disks = realDisks()
    let list = plist("list", "-plist", "physical")
    let images = Set(readDisks().filter(\.image).map(\.bsd))
    let whole = (list["WholeDisks"] as? [String] ?? []).filter { !images.contains($0) }
    check("the same \(whole.count) disks", Set(disks.map(\.bsd)) == Set(whole), "\(disks.map(\.bsd)) \(whole)")
    for d in disks {
        let i = plist("info", "-plist", d.bsd)
        let media = i["MediaName"] as? String ?? ""
        // The disk of a virtual Mac does not say its model, and diskutil shows the name of the record in IOKit instead.
        let noModel = media == i["IORegistryEntryName"] as? String
        let other = [
            ("size", i["TotalSize"] as? Int64 == d.size), ("model", d.model.contains(media) || d.model.isEmpty && noModel), ("sector", i["DeviceBlockSize"] as? Int == d.sector),
            ("built-in", (i["Internal"] as? Bool == true) == (d.kind == .builtIn)), ("writable", i["WritableMedia"] as? Bool == d.writable),
        ].filter { !$0.1 }.map(\.0)
        check("\(d.bsd): size, model, sector, built-in or not", other.isEmpty, "\(other)")
        check("\(d.bsd): the disk macOS works from is locked, others are not", d.running == (d.kind == .builtIn) && d.locked == d.running)
        print("        serial number: \(d.serial.isEmpty ? "no" : "yes"), kind: \(d.kind), partitions: \(d.partitions.count)")
        for p in d.partitions {
            let v = plist("info", "-plist", p.volumes.first ?? p.bsd)
            // Of a partition nobody can read diskutil tells what its place in the table is for: one locked with BitLocker is «exfat».
            let kind = p.format == nil && v["VolumeName"] as? String == "" ? "" : v["FilesystemType"] as? String ?? ""
            let free = (v["APFSContainerFree"] ?? v["FreeSpace"]) as? Int64 ?? -1
            check(
                "\(p.bsd): size, format, name",
                plist("info", "-plist", p.bsd)["Size"] as? Int64 == p.size
                    && kind == (p.format.map { [.fat32, .fat].contains($0) ? "msdos" : "\($0)".lowercased() } ?? "")
                    && (v["VolumeName"] as? String ?? "") == p.label)
            check(
                "\(p.bsd): free space, \(bytes(abs(p.size - (p.used ?? 0) - free))) apart",
                p.used.map { abs(p.size - $0 - free) < 1_000_000_000 } ?? p.mounts.isEmpty)
        }
    }
    if folder.isEmpty { return }
    let s = Stage(folder, disks)
    for (n, d) in disks.enumerated() {
        s.browser.showDisk(d)
        s.shot("real_\(n)")
    }
}

/// The window of the app with real disks, open outside the screen, nobody touches it.
func stayIdle(_ seconds: Double) {
    NSApplication.shared.setActivationPolicy(.accessory)
    var events = 0
    let s = Stage("", realDisks(), .real)
    _ = DiskWatcher {
        events += 1
        s.browser.update($0)
    }
    s.window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
    s.window.orderBack(nil)
    func usage() -> (cpu: Double, wakes: UInt64, memory: UInt64) {
        var u = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &u) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return (
            Double(u.ri_user_time + u.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9,
            u.ri_pkg_idle_wkups + u.ri_interrupt_wkups, u.ri_phys_footprint
        )
    }
    let t = Date()
    for _ in 0..<20 { _ = readDisks() }
    print("one look at the disks: \(String(format: "%.1f", Date().timeIntervalSince(t) * 50)) ms")
    RunLoop.main.run(until: Date() + 5)
    events = 0
    let a = usage()
    RunLoop.main.run(until: Date() + seconds)
    let b = usage()
    print(
        "window visible: \(s.window.isVisible), on a screen: \(s.window.screen != nil), \(Int(seconds)) s: processor \(String(format: "%.1f", (b.cpu - a.cpu) * 1000)) ms, wake-ups \(b.wakes - a.wakes), memory \(b.memory / 1_000_000) MB, looks at the disks \(events)"
    )
}
