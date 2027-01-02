import AppKit

// The checks play the part of authopen themselves: the image belongs to the person, so no password is needed.
if CommandLine.arguments.contains("-stdoutpipe") { exit(pretendToBeAuthopen()) }

// It keeps a file in memory and has it closed, as Preview does with a picture.
if CommandLine.arguments.dropFirst().first == "map" {
    let fd = open(CommandLine.arguments[2], O_RDONLY)
    let map = mmap(nil, 1, PROT_READ, MAP_PRIVATE, fd, 0)
    close(fd)
    print(map == MAP_FAILED ? "failed" : "mapped")
    fflush(stdout)
    sleep(600)
}

setlinebuf(stdout)  // what was checked before a crash stays in the file
let command = CommandLine.arguments.dropFirst().first ?? ""
let folder = CommandLine.arguments.dropFirst(2).first ?? ""
NSApplication.shared.setActivationPolicy(.prohibited)  // no icon in the Dock, the focus stays where it is
switch command {
case "snapshots": takeSnapshots(to: folder)
case "guards":
    checkGuards()
    checkPartitionGuards()
    checkDiskPages()
    checkKeptPages()
    checkFilesPages()
    checkLockPages()
    checkSizeGuards()
case "images": checkImages(in: folder, CommandLine.arguments[3])
case "keep-and-die": keepAndDie(folder, CommandLine.arguments[3], Int(CommandLine.arguments[4])!)
case "names": checkNames(in: folder)
case "drag":
    let a = CommandLine.arguments
    checkDragging(folder, a[3], a[4], CGPoint(x: Double(a[5])!, y: Double(a[6])!))
case "disks": makeDisks(in: folder)
case "real": checkReal(folder)
case "stick": checkStick(folder)
case "stick-partitions": checkStickPartitions(folder)
case "stick-keeping": checkStickKeeping(folder)
case "stick-ntfs": putNTFSOnStick(folder)
case "idle": stayIdle(Double(folder) ?? 60)
default:
    print(
        "snapshots <folder> | guards | images <folder> formats|trouble|window|partitions | names <folder> | disks <folder> | real <folder> | stick <serial number> | stick-partitions <serial number> | stick-keeping <serial number> | stick-ntfs <serial number> | idle <seconds>"
    )
    exit(64)
}
print(red == 0 ? "all passed" : "failed: \(red)")
exit(red == 0 ? 0 : 1)
