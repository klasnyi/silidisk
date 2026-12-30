import CryptoKit
import Foundation

/// Where the copies of one part lie.
struct Desk {
    let home: URL
    var left: Int { (try? FileManager.default.contentsOfDirectory(atPath: home.path))?.count ?? 0 }
    var kept: [Kept] { Kept.waiting(in: home) }
    /// What was not finished is thrown away aside, a moment later.
    var isEmpty: Bool { (0..<50).contains { _ in left == 0 || usleep(100_000) != 0 } }
    /// What one check has left must not spoil the next one.
    func clear() { kept.forEach { $0.remove() } }
    func copied(_ path: String) -> String { try! FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)[0].path + "/files/" + path }

    func attempt(_ i: Image, _ job: Job, tools: Tools = ownTools, stop: Stop = Stop(), said: (String) -> Void = { _ in }, moved: @escaping Moved = { _, _ in }) -> Error? {
        for bsd in [i.disk.bsd] + i.disk.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        return autoreleasepool {
            do {
                try performKeepingInChecks(job, i.disk, said: said, moved: moved, stop: stop, tools: tools, home: home)
                return nil
            } catch { return error }
        }
    }
    func attempt(_ i: Image, _ p: Purpose, tools: Tools = ownTools, stop: Stop = Stop(), moved: @escaping Moved = { _, _ in }) -> Error? {
        attempt(i, .erase(p, "NEW"), tools: tools, stop: stop, moved: moved)
    }
    /// The app is killed at this step.
    func die(_ i: Image, at step: KeepStep) -> Bool {
        let d = i.disk
        for bsd in [d.bsd] + d.partitions.map(\.bsd) { chmod("/dev/r" + bsd, 0o600) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["keep-and-die", d.bsd, home.path, "\(step.rawValue)"]
        try! child.run()
        child.waitUntilExit()
        run("/usr/sbin/diskutil", "mountDisk", d.bsd)
        return child.terminationReason == .uncaughtSignal
    }
    func back(_ i: Image, _ tools: Tools = ownTools) -> KeepTrouble.Problem? {
        guard let k = kept.first else { return .other }
        do { try putBack(k, i.disk, tools, true) { _, _ in } } catch { return problem(error) }
        return nil
    }
}
func problem(_ e: Error?) -> KeepTrouble.Problem? { if case .waiting(_, let p) = e as? KeepTrouble { p } else { nil } }
func only(_ path: String, _ why: Unreturned.Why) -> KeepTrouble.Problem { .files([Unreturned(path: path, why: why)], 1) }
func obstacles(_ e: Error?) -> [Obstacle] { if case .obstacles(let all, _) = e as? KeepTrouble { all } else { [] } }
func rootOf(_ i: Image, _ n: Int = 0) -> String { i.disk.partitions.indices.contains(n) ? i.disk.partitions[n].mounts.first ?? "/nowhere" : "/nowhere" }
func writable(_ i: Image) -> Bool {
    let f = rootOf(i) + "/probe"
    defer { unlink(f) }
    return FileManager.default.createFile(atPath: f, contents: nil)
}
func save(_ text: String, _ path: String) { try! text.write(toFile: path, atomically: false, encoding: .utf8) }
/// It happens at this step, once.
func at(_ step: KeepStep, _ from: Double = 0, _ act: @escaping () -> Void) -> Moved {
    var once = true
    return { s, part in
        guard s == step, part >= from, once else { return }
        once = false
        act()
    }
}
let tagged = 6
/// No other check has this name, not even in another copy of the checks: here two disks fight for one place.
let twinName = "TWIN\(getpid())"
/// macOS itself may hold a disk for a moment.
func insist(_ arguments: String...) { _ = (0..<10).contains { _ in (try? runDiskutil(arguments) { _ in }) != nil || usleep(500_000) != 0 } }
func tag(_ path: String, _ value: String) {
    precondition(setxattr(path, "com.apple.metadata:_kMDItemUserTags", value, value.utf8.count, 0, 0) == 0, "no tag on \(path)")
}
func tenths(_ d: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(d)) }
func flip(_ path: String, _ at: off_t = 5) {
    let fd = open(path, O_RDWR)
    var b: UInt8 = 0
    pread(fd, &b, 1, at)
    b ^= 1
    check("the byte is changed", pwrite(fd, &b, 1, at) == 1, quiet: true)
    fsync(fd)
    close(fd)
}

func fill(_ root: String) {
    let f = FileManager.default
    func put(_ path: String, _ size: Int) {
        try! f.createDirectory(atPath: ((root + "/" + path) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! Data((0..<size).map { _ in UInt8.random(in: 0...255) }).write(to: URL(fileURLWithPath: root + "/" + path))
    }
    put("фото.bin", 3_000_000)
    put("пустой.txt", 0)
    for n in 0..<300 { put("Папка/\(n).bin", 100 + n * 97) }
    put("Папка/Ёжик и Йод/глубже/ещё/имя с пробелом .txt", 10)
    put("🎉.txt", 10)
    put("CON", 3)
    put("." + String(repeating: "я", count: 120), 5)
    put("Recycler/не корзина.txt", 9)
    // Names as macOS gives to files with attributes, but these are files of the person.
    put("._корзинка/внутри.txt", 7)
    put("._один", 11)
    // Beside its «name» such a file may be text, or attributes in an old form that macOS does not read.
    for (name, content) in [("пара.txt", Array("text".utf8)), ("старый", [0, 5, 0x16, 7, 0, 1, 0, 0] + Array("Mac OS 9".utf8))] {
        f.createFile(atPath: root + "/" + name, contents: Data("pair".utf8))  // `save` would tag it with the encoding
        unlink(root + "/._" + name)
        let fd = open(root + "/._" + name, O_CREAT | O_WRONLY, 0o644)
        precondition(Darwin.write(fd, content, content.count) == content.count)
        close(fd)
    }
    try! f.createDirectory(atPath: root + "/Пустая папка", withIntermediateDirectories: true)
    symlink("Папка/1.bin", root + "/ссылка")
    symlink("нет такого", root + "/в никуда")
    for (n, path) in ["фото.bin", "Папка/7.bin", "Пустая папка"].enumerated() { tag(root + "/" + path, "метка \(n)") }
    chmod(root + "/Папка/8.bin", 0o755)
    chmod(root + "/Папка/9.bin", 0o444)
    // Such marks macOS leaves on files that somebody opens; they are nobody's loss.
    setxattr(root + "/Папка/10.bin", "com.apple.lastuseddate#PS", "0123456789abcdef", 16, 0, 0)
    // Everything from the internet has this one.
    let from = "0081;65000000;Safari;"
    precondition(setxattr(root + "/Папка/14.bin", "com.apple.quarantine", from, from.utf8.count, 0, 0) == 0)
    // With an attribute on the trash there is a file «._.Trashes» as well, and it is nobody's either.
    mkdir(root + "/.Trashes", 0o700)
    setxattr(root + "/.Trashes", "test", "1", 1, 0, 0)
    // An icon, as old programs and folders with a picture of their own have it: before the file is hidden.
    let fork = [UInt8](repeating: 7, count: 300_000)
    precondition(setxattr(root + "/Папка/11.bin", XATTR_RESOURCEFORK_NAME, fork, fork.count, 0, 0) == 0)
    // A colour and «hidden» at once.
    var label = [UInt8](repeating: 0, count: 32)
    label[9] = 0x0C
    precondition(setxattr(root + "/CON", XATTR_FINDERINFO_NAME, label, 32, 0, 0) == 0)
    lchflags(root + "/CON", UInt32(UF_HIDDEN))
    // From the deepest: what is done inside a folder changes its date.
    for path in ["фото.bin", "Папка/7.bin", "Папка/Ёжик и Йод", "Папка"] {
        // Copied by Windows, a file is «created» later than it was changed.
        try! f.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: root + "/" + path)
        try! f.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: root + "/" + path)
    }
}

/// All names there are, those that FileManager leaves out as well.
func everyName(_ root: String) -> [String] {
    autoreleasepool { run("/usr/bin/find", root, "-mindepth", "1").out.split(separator: "\n").map(String.init) }
}
/// A file «._name» with the attributes of «name», and not a file of the person.
func isMadeByMac(_ path: String) -> Bool {
    guard (path as NSString).lastPathComponent.hasPrefix("._"), let f = FileHandle(forReadingAtPath: path) else { return false }
    defer { try? f.close() }
    return (try? f.read(upToCount: 8)) == Data([0, 5, 0x16, 7, 0, 2, 0, 0])
}

/// What a person would lose: content, tags, links, marks, dates to two seconds.
func told(_ root: String, modes: Bool = false) -> [String: String] {
    var all: [String: String] = [:]
    let service = [".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100"]
    for path in everyName(root) {
        let name = String(path.dropFirst(root.count + 1)).precomposedStringWithCanonicalMapping
        if service.contains(String(name.split(separator: "/")[0])) || isMadeByMac(path) { continue }
        var s = stat()
        // Some seconds after a disk is connected macOS throws away «.DS_Store» and «._.DS_Store». Any other name that cannot be opened is a loss.
        guard lstat(path, &s) == 0 || ![".DS_Store", "._.DS_Store"].contains((path as NSString).lastPathComponent) else { continue }
        // On FAT macOS calls every name with a dot in front hidden.
        var words = ["\(s.st_mode & S_IFMT)", name.contains("/.") || name.hasPrefix(".") ? "" : "\(s.st_flags & UInt32(UF_HIDDEN))"]
        if modes { words.append(String(s.st_mode & 0o777, radix: 8)) }
        if s.st_mode & S_IFMT == S_IFREG {
            // The one of 4 GB is empty, and only its size matters.
            words.append(s.st_size >= 4 << 30 ? "\(s.st_size)" : ((try? Data(contentsOf: URL(fileURLWithPath: path))).map { SHA256.hash(data: $0).description }) ?? "not read")
        }
        if s.st_mode & S_IFMT == S_IFLNK { words.append((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?") } else {
            var tag = [UInt8](repeating: 0, count: 100)
            let n = getxattr(path, "com.apple.metadata:_kMDItemUserTags", &tag, tag.count, 0, XATTR_NOFOLLOW)
            words.append(String(decoding: tag.prefix(max(0, n)), as: UTF8.self))
            var info = [UInt8](repeating: 0, count: 32)
            getxattr(path, XATTR_FINDERINFO_NAME, &info, 32, 0, XATTR_NOFOLLOW)
            words.append("colour \(info[9])")
            words.append("fork \(max(0, getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW)))")
            // Only those that were set: the others are of this very minute.
            if s.st_mtimespec.tv_sec / 10 == 150_000_000 { words.append("the date is kept") }
            if s.st_birthtimespec.tv_sec / 10 == 160_000_000 { words.append("so is the other one") }
        }
        all[name] = words.joined(separator: " ")
    }
    return all
}
func difference(_ a: [String: String], _ b: [String: String]) -> String {
    Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted().prefix(6).map { "\($0): \(a[$0] ?? "-") | \(b[$0] ?? "-")" }.joined(separator: "; ")
}
