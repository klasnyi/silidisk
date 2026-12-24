# Silidisk

All your flash drives and external disks in one window, on a Mac with Apple Silicon: what is on them, which app keeps them busy, and formatting for Windows, a Mac or a TV, NTFS included.
Free and open source under the [MIT license](LICENSE), a 2.9 MB download.

![Silidisk: a disk with two partitions, and the last page before erasing](docs/silidisk.jpg)

## What it does

- **Shows every disk**: model, size, partitions, formats, space used. The disk of the Mac itself is there under a lock: the app cannot eject or erase it.
- **Formats a disk by its purpose**: for Windows and Mac (exFAT), for a TV or a car stereo (FAT32), only for Mac (APFS), only for Windows (NTFS). The right partition table, MBR or GPT, is chosen for you.
- **Creates NTFS**, which macOS cannot do. Windows checks such disks with `chkdsk` on every change of the code and finds nothing to correct.
- **Ejects a disk, or says what stops it**, with the name and the icon of the app. It also finds apps that keep a file only in memory, as Preview does with a picture.
- **Is honest before erasing**: “now” and “after” side by side, the serial number, and a tick you have to put yourself. A format it does not know is called unknown, not empty.

Right before erasing, the disk is looked for once more by its record in the system, its serial number and its size. A number like `disk4` can pass from one disk to another; these cannot.

## What it cannot do yet

- **Write files to NTFS.** For now files on such a disk can be opened and copied, as macOS allows without the app. Writing from Finder is the goal of the next version.
- Change partitions, or format only one of them.
- NTFS on disks with 4096-byte sectors, FAT32 larger than 2 TB, names other than Latin in FAT32.
- Open disks locked with a password.

## Install

1. Download the `.dmg` file from [Releases](../../releases/latest), open it and drag Silidisk into Applications.
2. Open Silidisk. macOS will refuse the first time, because the app is not notarized by Apple.
3. Go to System Settings → Privacy & Security, find the message about Silidisk at the bottom and click **Open Anyway**. You need to do this once for each version you download.

For NTFS macOS asks for the password of an administrator every time, in its own window: the app does not see it. Other formats do not need a password.

To remove Silidisk, move it to the Trash. It keeps no settings.

## Before you format

**Copy the files you need to another place first.** Erased files cannot be recovered, and this is a new program.

It needs an Apple Silicon Mac with macOS 26 or later. So far it has been run only on a 14-inch MacBook Pro with M5 Max and macOS 27.3, with one USB flash drive and with disk images. Memory cards, Thunderbolt disks and macOS 26 have not been tried.
If something is wrong on your Mac, please open an issue with the version of macOS and the model of the disk.

## Privacy and cost

Silidisk collects nothing and never uses the network. While nothing happens to the disks it does nothing either: 28 MB of memory and about 2 ms of processor time a minute.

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
| `Sources/Eraser.swift` | the only way to erase a disk, with every condition in one place |
| `Sources/Reader.swift` | the disks as they are at this moment, and the events of the system |
| `Sources/System.swift` | `diskutil`, ejecting, the password window, who keeps a disk busy |
| `Sources/Disk.swift` | formats, purposes, rules for names |
| `Sources/Browser.swift`, `Layout.swift`, `Sidebar.swift`, `Views.swift` | the window |
| `Checks/` | everything below |

`./build.sh check` tries every condition of erasing on invented disks, then really erases disk images of its own, pulling some of them out in the middle; macOS is the judge.
`./build.sh guards` takes 27 protections out of a copy of the code, one at a time, and makes sure the checks notice each.

## Thanks

NTFS is created by [rust-fs-ntfs](https://github.com/antimatter-studios/rust-fs-ntfs), with [our changes](https://github.com/klasnyi/rust-fs-ntfs/tree/diski). Licenses: [THIRD-PARTY.md](THIRD-PARTY.md).
