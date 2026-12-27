import Foundation
import IOKit

/// Tells at once that a disk has gone, and keeps its number from the next one. macOS gives the number to whatever is connected next,
/// and the service behind diskutil goes on by the number, even if diskutil is killed: a disk put in five seconds later was erased
/// every time (seen 27.12.2026). So empty disks of our own, only for reading, take the number first.
final class Watch {
    private let queue = DispatchQueue(label: "watch", qos: .userInteractive)
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private let node: String, keepsNumber: Bool
    private var note: io_object_t = 0
    private var gone = false
    private var decoys: [Decoy] = []
    var isGone: Bool { queue.sync { gone } }

    init(_ bsd: String, keepsNumber: Bool = false) {
        (node, self.keepsNumber) = ("/dev/" + bsd, keepsNumber)
        IONotificationPortSetDispatchQueue(port, queue)
        let disk = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, bsd))
        defer { IOObjectRelease(disk) }
        let went: IOServiceInterestCallback = { me, _, what, _ in
            guard what == 0xE000_0010 else { return }  // kIOMessageServiceIsTerminated
            Unmanaged<Watch>.fromOpaque(me!).takeUnretainedValue().went()
        }
        let done = IOServiceAddInterestNotification(port, disk, kIOGeneralInterest, went, Unmanaged.passUnretained(self).toOpaque(), &note)
        if done != KERN_SUCCESS { queue.sync { gone = true } }
    }

    private func went() {
        gone = true
        guard keepsNumber else { return }
        var tries = 0
        while access(node, F_OK) == 0, tries < 600 {  // the number is free a tenth of a second later
            usleep(5000)
            tries += 1
        }
        decoys = take(isFree: { access(node, F_OK) != 0 }, decoy)
    }

    /// To be called once. The service may need a moment to give up, so the number is let go later, whether the app is still there or not.
    func end() {
        queue.sync {
            IOObjectRelease(note)
            IONotificationPortDestroy(port)
        }
        guard !decoys.isEmpty else { return }
        // As long as macOS has the file, the number is its own and nobody else's.
        let away = decoys.map { "/usr/bin/hdiutil info | /usr/bin/grep -q \($0.name) && /usr/bin/hdiutil detach -quiet \($0.node)" }
        _ = try? output("/bin/sh", ["-c", "(sleep 20; \(away.joined(separator: "; "))) >/dev/null 2>&1 &"])
    }
}

struct Decoy { var name: String, node: String }

/// The lowest free number is given first, so it may take many. To stop halfway would be worse than not to begin: then the number is the
/// very next one to be given.
func take(isFree: () -> Bool, _ make: () -> Decoy?) -> [Decoy] {
    var all: [Decoy] = []
    var failures = 0
    while isFree(), failures < 50 {
        if let new = make() { all.append(new) } else { failures += 1 }
    }
    return all
}

/// nil if macOS has not made it.
private func decoy() -> Decoy? {
    let name = "silidisk-" + UUID().uuidString
    let file = NSTemporaryDirectory() + name
    defer { unlink(file) }  // the disk keeps it open
    guard FileManager.default.createFile(atPath: file, contents: Data(count: 1 << 20)) else { return nil }
    let said = try? output("/usr/bin/hdiutil", ["attach", "-readonly", "-nomount", "-noverify", "-imagekey", "diskimage-class=CRawDiskImage", file])
    return (said?.split(whereSeparator: \.isWhitespace).first).map { Decoy(name: name, node: String($0)) }
}
