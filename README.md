# Silidisk

All your flash drives and external disks in one window, on a Mac with Apple Silicon: what is on them, which app keeps them busy, partitions, and formatting for Windows, a Mac or a TV, NTFS included.
Free and open source under the [MIT license](LICENSE), a 3 MB download.

![Silidisk: a disk with two partitions and free space, and the page before a new partition is created](docs/silidisk.jpg)

## What it does

- **Shows every disk**: model, size, partitions, formats, space used. The disk of the Mac itself is there under a lock: the app cannot eject or erase it.
- **Formats a disk by its purpose**: for Windows and Mac (exFAT), for a TV or a car stereo (FAT32), only for Mac (APFS), only for Windows (NTFS). The right partition table, MBR or GPT, is chosen for you.
- **Changes partitions one by one**: creates them in free space, deletes, renames, gives another format. The files on the other partitions stay. To divide a flash drive in two, copy its files away, delete its only partition and create two in its place.
- **Creates NTFS**, which macOS cannot do. Windows has checked such disks with `chkdsk` and found nothing to correct.
- **Ejects a disk, or says what stops it**, with the name and the icon of the app. It also finds apps that keep a file only in memory, as Preview does with a picture.
- **Is honest before erasing**: “now” and “after” side by side, the serial number, and a tick you have to put yourself. A format it does not know is called unknown, not empty.

Right before erasing, the disk is looked for once more by its record in the system, its serial number and its size, and a partition by where it lies. Names like `disk4s2` pass from one to another; these do not.
A partition is closed first, and if an app has files open on it, nothing happens and the app is named. `diskutil` alone would delete it with the open files.

## What it cannot do yet

- **Write files to NTFS.** For now files on such a disk can be opened and copied, as macOS allows without the app. Writing from Finder is planned.
- Change the size of a partition with files on it, or keep the files while the format changes.
- Format one partition for a Mac on a disk with the old partition table, MBR: macOS loses such a partition. The whole disk can be formatted for a Mac.
- Create a partition before the first one on a disk with GPT, or change single partitions where Windows has made logical ones.
- NTFS on disks with 4096-byte sectors, FAT32 larger than 2 TB, names other than Latin in FAT32.
- Open disks locked with a password.

## Install

1. Download the `.dmg` file from [Releases](../../releases/latest), open it and drag Silidisk into Applications.
2. Open Silidisk. macOS will refuse the first time, because the app is not notarized by Apple.
3. Go to System Settings → Privacy & Security, find the message about Silidisk at the bottom and click **Open Anyway**. You need to do this once for each version you download.

macOS asks for the password of an administrator for NTFS and for partitions on a disk with the old partition table, MBR, when it has free space. The window is its own, the app does not see the password. Before that the app says why.

To remove Silidisk, move it to the Trash. It keeps no settings.

## Before you format

**Copy the files you need to another place first.** Erased files cannot be recovered, and this is a new program.

It needs an Apple Silicon Mac with macOS 26 or later. So far it has been run only on a 14-inch MacBook Pro with M5 Max and macOS 27.3, with one USB flash drive and with disk images. Memory cards and Thunderbolt disks have not been tried. On macOS 26 only the checks have been run, with disk images on a virtual Mac: the window and the password have not been tried there.
If something is wrong on your Mac, please open an issue with the version of macOS and the model of the disk.

## Privacy and cost

Silidisk collects nothing and never uses the network. While nothing happens to the disks it does nothing either: 29 MB of memory and less than 10 ms of processor time a minute.

## Languages

English and Russian, whichever your Mac uses. To add a language, copy `Resources/ru.lproj` to `Resources/<language>.lproj`, translate the right-hand side of `Localizable.strings` and build the app. Pull requests with new languages are welcome.

## Build it yourself

Xcode is not needed, only the Command Line Tools (`xcode-select --install`) and [Rust](https://rustup.rs).

```bash
./build.sh
```

It downloads the NTFS engine, builds it and puts the app into `build/Silidisk.app`. An app you build yourself opens without the Privacy & Security step.

| Path | What's inside |
|---|---|
| `Sources/Eraser.swift` | erasing a whole disk, the conditions for touching any disk, NTFS |
| `Sources/Job.swift`, `Changer.swift` | what the person asks for, how the disk will look afterwards, and how it is done with one partition |
| `Sources/Table.swift` | a new line in the old partition table, MBR, which macOS cannot add |
| `Sources/Reader.swift` | the disks as they are at this moment, and the events of the system |
| `Sources/System.swift` | `diskutil`, ejecting, the password window, who keeps a disk busy |
| `Sources/Disk.swift` | formats, purposes, rules for names |
| `Sources/Browser.swift`, `Pages.swift`, `Layout.swift`, `Sidebar.swift`, `Views.swift` | the window |
| `Checks/` | everything below |

`./build.sh check` tries every condition of erasing on invented disks, then really erases disk images of its own, pulling some of them out in the middle; macOS is the judge.
Partitions are checked the same way, and [Windows](https://github.com/klasnyi/silidisk/tree/windows-check) opens the disks they are on: formats, files, `chkdsk`.
`./build.sh guards` takes 70 protections out of a copy of the code, one at a time, and makes sure the checks notice each.

## Thanks

NTFS is created by [rust-fs-ntfs](https://github.com/antimatter-studios/rust-fs-ntfs), with [our changes](https://github.com/klasnyi/rust-fs-ntfs/tree/diski). Licenses: [THIRD-PARTY.md](THIRD-PARTY.md).
