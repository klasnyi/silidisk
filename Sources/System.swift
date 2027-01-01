import AppKit
import IOKit

/// Foundation's Process takes arguments apart: «й» becomes two characters, and a name of the allowed length is suddenly too long.
private func launch(_ tool: String, _ arguments: [String], output: Int32, errors: Int32) -> pid_t? {
    var pid: pid_t = 0
    var files: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    posix_spawn_file_actions_init(&files)
    posix_spawnattr_init(&attributes)
    defer {
        posix_spawn_file_actions_destroy(&files)
        posix_spawnattr_destroy(&attributes)
    }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
    for (from, to) in [(output, Int32(1)), (errors, 2)] { posix_spawn_file_actions_adddup2(&files, from, to) }
    var words = ([tool] + arguments).map { strdup($0) } + [nil]
    defer { words.forEach { free($0) } }
    return posix_spawn(&pid, tool, &files, &attributes, &words, environ) == 0 ? pid : nil
}

private func succeeded(_ pid: pid_t) -> Bool {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    return status == 0
}

/// What a tool says; an error if it has failed.
func output(_ tool: String, _ arguments: [String]) throws -> String {
    let pipe = Pipe()
    let pid = launch(tool, arguments, output: pipe.fileHandleForWriting.fileDescriptor, errors: FileHandle.nullDevice.fileDescriptor)
    try pipe.fileHandleForWriting.close()
    guard let pid else { throw Trouble.failed(nil) }
    let said = pipe.fileHandleForReading.readDataToEndOfFile()
    guard succeeded(pid) else { throw Trouble.failed(nil) }
    return String(decoding: said, as: UTF8.self)
}

/// Runs diskutil and hands over its lines as they come.
func runDiskutil(_ arguments: [String], _ line: (String) -> Void) throws {
    // Not looked for by its form: the name of a volume may be «disk5» too.
    let place = ["apfs": 2, "addPartition": 1, "partitionDisk": 1, "rename": 1, "resizeVolume": 1][arguments[0]] ?? arguments.count - 1
    let disk = String(arguments[place].firstMatch(of: #/^disk[0-9]+/#)?.output ?? "")
    let watch = Watch(disk, keepsNumber: ["eraseDisk", "eraseVolume", "addPartition", "partitionDisk", "apfs", "rename", "resizeVolume"].contains(arguments[0]))
    defer { watch.end() }
    guard !watch.isGone else { throw Trouble.failed(nil) }  // whatever has this number a moment later is another disk
    let pipe = Pipe()
    let pid = launch(
        "/usr/sbin/diskutil", arguments, output: pipe.fileHandleForWriting.fileDescriptor, errors: pipe.fileHandleForWriting.fileDescriptor)
    try pipe.fileHandleForWriting.close()
    guard let pid else { throw Trouble.failed(nil) }
    var all = Data()
    var read = 0
    var missing = 0
    let out = pipe.fileHandleForReading
    while true {
        var ready = pollfd(fd: out.fileDescriptor, events: Int16(POLLIN), revents: 0)
        if poll(&ready, 1, 1000) == 0 {
            // Taken out in the middle, a disk may leave diskutil waiting for ever. By itself it gives up after five seconds.
            missing += watch.isGone ? 1 : 0
            if missing == 15 { kill(pid, SIGKILL) }
            continue
        }
        let d = out.availableData
        if d.isEmpty { break }
        all += d
        while let end = all[read...].firstIndex(of: 10) {
            line(String(decoding: all[read..<end], as: UTF8.self))
            read = end + 1
        }
    }
    if !succeeded(pid) { throw trouble(String(decoding: all, as: UTF8.self)) }
}

private func trouble(_ said: String) -> Trouble {
    let code = said.firstMatch(of: #/-69[0-9]{3}/#).flatMap { Int($0.output) }
    let holder = said.firstMatch(of: #/(?:process|PID) ([0-9]+)/#).flatMap { pid_t($0.output.1) }.flatMap { $0 > 0 ? $0 : nil }  // 0 is the kernel, which knows more than it says
    if code == -69888 || holder != nil || said.contains("could not be unmounted") { return .busy(holder.map { [$0] } ?? []) }
    return code == -69772 ? .readOnly : .failed(code)
}

func eject(_ d: Disk) throws {
    try letGo {
        guard let now = readDisks().first(where: { $0.id == d.id }), !now.locked else { throw Trouble.gone }
        return now
    }
}
/// `find` gives the disk as it is at this moment; if there is none, there is nothing to do.
func letGo(_ find: () throws -> Disk?) throws {
    for more in [true, true, true, false] {
        guard let now = try find() else { return }
        do { return try runDiskutil(["eject", now.bsd]) { _ in } } catch {
            guard let now = try find() else { return }
            let named = withHolders(error, now)
            // macOS itself may hold a disk for a moment. An app of the person is named at once.
            let isApp = if case Trouble.busy(let pids) = named { !pids.allSatisfy(isBrief) } else { false }
            if more, !isApp {
                usleep(700_000)
                continue
            }
            try? runDiskutil(["mountDisk", now.bsd]) { _ in }  // the partitions nobody holds have been closed
            throw named
        }
    }
}

/// A program that only has a file of the disk in memory, as Preview does with a picture, is named neither by diskutil nor by
/// proc_listpidspath. To find it takes half a second, so it is looked for only when nobody has been named.
func withHolders(_ error: Error, _ d: Disk) -> Error {
    guard case Trouble.busy(let named) = error, named.isEmpty else { return error }
    let devices = Set(
        d.partitions.flatMap(\.mounted).compactMap { path -> UInt32? in
            var s = stat()
            return lstat(path, &s) == 0 ? UInt32(bitPattern: s.st_dev) : nil
        })
    var pids = [pid_t](repeating: 0, count: 16384)
    let n = devices.isEmpty ? 0 : proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    return Trouble.busy(pids.prefix(Int(max(0, n))).filter { $0 > 0 && $0 != getpid() && maps($0, devices) })
}

private func maps(_ pid: pid_t, _ devices: Set<UInt32>) -> Bool {
    var region = proc_regionwithpathinfo()
    var at: UInt64 = 0
    while proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, at, &region, Int32(MemoryLayout.size(ofValue: region))) > 0 {
        if devices.contains(region.prp_vip.vip_vi.vi_stat.vst_dev) { return true }
        at = region.prp_prinfo.pri_address + region.prp_prinfo.pri_size
    }
    return false
}

/// The partition opened by macOS after the person has typed the password. Only macOS sees the password.
/// O_EXLOCK: not while it is connected, and nobody connects it while it is open.
/// Only to read, the disk may stay connected.
func openWithPassword(_ path: String, reading: Bool = false, tool: String = "/usr/libexec/authopen") throws -> Int32 {
    // Held by somebody, it is not given for writing, whatever the password is. macOS itself holds it for a moment, to look what is on it.
    var tries = 0
    while !reading && isOpen(path) {
        guard tries < 100 else { throw Trouble.busy([]) }
        tries += 1
        usleep(100_000)
    }
    let mode = reading ? O_RDONLY : O_RDWR
    var ends: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw Trouble.password }
    defer { close(ends[0]) }
    let errors = Pipe()
    let pid = launch(
        tool, ["-stdoutpipe", "-o", "\(mode | (reading ? 0 : O_EXLOCK) | O_NONBLOCK)", path], output: ends[1], errors: errors.fileHandleForWriting.fileDescriptor)
    close(ends[1])
    try errors.fileHandleForWriting.close()
    guard let pid else { throw Trouble.password }
    let fd = receiveDescriptor(ends[0])
    let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    _ = succeeded(pid)
    // Somebody has opened the disk while the password was typed: «couldn't open /dev/rdisk4: Resource busy».
    guard let fd else { throw said.contains("Resource busy") ? Trouble.busy([]) : .password }
    guard fcntl(fd, F_GETFL) & O_ACCMODE == mode else {
        close(fd)
        throw Trouble.password
    }
    return fd
}

/// The disk or its partition is open, if only for reading. It takes no rights to know that.
private func isOpen(_ path: String) -> Bool {
    let media = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, String(path.dropFirst("/dev/r".count))))
    defer { IOObjectRelease(media) }
    return IORegistryEntryCreateCFProperty(media, "Open" as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
}

private func receiveDescriptor(_ socket: Int32) -> Int32? {
    var byte: UInt8 = 0
    var control = [UInt32](repeating: 0, count: 4)  // cmsghdr is three numbers, the descriptor follows
    let got = withUnsafeMutablePointer(to: &byte) { b in
        control.withUnsafeMutableBytes { c in
            var io = iovec(iov_base: b, iov_len: 1)
            var n = 0
            return withUnsafeMutablePointer(to: &io) { io in
                var m = msghdr(
                    msg_name: nil, msg_namelen: 0, msg_iov: io, msg_iovlen: 1, msg_control: c.baseAddress, msg_controllen: 16, msg_flags: 0)
                repeat { n = recvmsg(socket, &m, 0) } while n < 0 && errno == EINTR
                return n > 0 && m.msg_controllen == 16
            }
        }
    }
    return got && control[1] == UInt32(SOL_SOCKET) && control[2] == UInt32(SCM_RIGHTS) ? Int32(bitPattern: control[3]) : nil
}

/// The engine in Rust. What is open must not be opened again by its path. `at`: where the partition starts, when the whole disk is open.
func formatNTFS(_ fd: Int32, _ at: Int64, _ size: Int64, _ sector: Int, _ name: String) throws {
    try ntfs { disks_format_ntfs(fd, UInt64(at), UInt64(size), UInt32(sector), name, $0, $1) }
}

func renameNTFS(_ fd: Int32, _ size: Int64, _ sector: Int, _ name: String) throws {
    try ntfs(refused: .notClosed) { disks_label_ntfs(fd, UInt64(size), UInt32(sector), name, $0, $1) }
}

/// `refused`: what it is if nothing has been written.
private func ntfs(refused: Trouble? = nil, _ work: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws {
    var why = [CChar](repeating: 0, count: 256)
    let code = work(&why, why.count)
    if code == EPERM, let refused { throw refused }
    guard code == 0 else { throw Trouble.ntfs(String(cString: why)) }
}

private func answer(_ arguments: [String]) throws -> [String: Any] {
    var said = ""
    try runDiskutil(arguments) { said += $0 + "\n" }
    return try PropertyListSerialization.propertyList(from: Data(said.utf8), format: nil) as? [String: Any] ?? [:]
}

/// Earlier states of all files, as Time Machine and programs for backups keep them. They are not among the files macOS shows.
func countSnapshots(_ volume: String) throws -> Int {
    guard let all = try answer(["apfs", "listSnapshots", volume, "-plist"])["Snapshots"] as? [Any] else { throw Trouble.unchanged(nil) }
    return all.count
}

/// How small macOS can make a partition of its own.
func leastByMac(_ p: Partition) throws -> Int64? {
    try answer((p.container.isEmpty ? ["resizeVolume"] : ["apfs", "resizeContainer"]) + [p.bsd, "limits", "-plist"])["MinimumSizeNoGuard"] as? Int64
}

/// APFS keeps the volume locked with a password; the new format would not.
func isEncrypted(_ volume: String) throws -> Bool {
    let all = try answer(["info", "-plist", volume])
    guard all["VolumeName"] != nil else { throw Trouble.unchanged(nil) }
    return all["FileVault"] as? Bool == true || all["Encryption"] as? Bool == true
}

struct Holder {
    var name: String, icon: NSImage? = nil, brief = false  // no icon: a background process; brief: a part of macOS that goes away by itself
}

/// Who keeps files of the disk open. Without administrator rights only the person's own processes are seen; `named` are those diskutil has complained about.
func holders(_ d: Disk, _ named: [pid_t]) -> [Holder] {
    var found = named
    for path in d.partitions.flatMap(\.mounted) {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = proc_listpidspath(
            UInt32(PROC_ALL_PIDS), 0, path, UInt32(PROC_LISTPIDSPATH_PATH_IS_VOLUME | PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), &pids,
            Int32(pids.count * 4))
        if n > 0 { found += pids.prefix(Int(n) / 4) }
    }
    var all: [Holder] = []
    for h in found.compactMap(holder) where !all.contains(where: { $0.name == h.name }) { all.append(h) }
    let apps = all.filter { $0.icon != nil }
    return apps.isEmpty ? all : apps
}

/// A part of macOS that lets the disk go by itself, or a program that is gone already.
func isBrief(_ pid: pid_t) -> Bool { holder(pid)?.brief ?? true }

private func holder(_ pid: pid_t) -> Holder? {
    guard let path = executable(pid) else { return nil }
    if path.hasSuffix("/loginwindow") { return Holder(name: L("while the screen is locked, macOS keeps disks connected"), brief: true) }
    // A helper lives inside its app, a command belongs to the app it was started from.
    var p = pid
    while p > 1 {
        if let app = Holder(app: p) { return app }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var key = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p]
        guard sysctl(&key, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
        p = info.kp_eproc.e_ppid
    }
    let name = (path as NSString).lastPathComponent
    if name.hasPrefix("md") { return Holder(name: L("Spotlight, the search on this Mac"), brief: true) }
    if name.hasPrefix("backupd") { return Holder(name: "Time Machine", brief: true) }
    if name.hasPrefix("fsck") { return Holder(name: L("the check of the disk after connecting"), brief: true) }
    if path.lowercased().contains("quicklook") { return Holder(name: L("Quick Look, the file previews"), brief: true) }
    if name.hasPrefix("diskimage") { return Holder(name: L("an image of a disk opened from here, eject it first")) }
    return Holder(name: L("a background process, \(name)"))
}

func executable(_ pid: pid_t) -> String? {
    var b = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    return proc_pidpath(pid, &b, UInt32(b.count)) > 0 ? String(cString: b) : nil
}

extension Holder {
    fileprivate init?(app pid: pid_t) {
        guard let path = executable(pid), let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.lowerBound]) + ".app"
        self.init(name: FileManager.default.displayName(atPath: bundle), icon: NSWorkspace.shared.icon(forFile: bundle))
    }
}
