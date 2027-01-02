# Silidisk

All your flash drives and external disks in one window, on a Mac with Apple Silicon: what is on them, which app keeps them busy, partitions and their sizes, files on NTFS, which macOS itself only reads, disks locked with BitLocker, and formatting as exFAT, FAT32, APFS or NTFS.
Free and open source under the [MIT license](LICENSE), under 5 MB to download.

![Silidisk: a disk with two partitions and free space, one of them chosen, and the page where the format of a flash drive is changed with its files kept](docs/silidisk.jpg)

## What it does

- **Shows every disk**: model, size, partitions, formats, space used. Click a partition in the strip to choose it: “Open” shows its files, everything else is under “More”. The disk of the Mac itself is there under a lock: the app cannot eject or erase it.
- **Formats a disk** as exFAT (Windows and macOS), FAT32 (most devices, including older ones), APFS (macOS) or NTFS (Windows), and says which devices open it. The right partition table, MBR or GPT, is chosen for you.
- **Changes partitions one by one**: creates them in free space, deletes, renames, gives another format. The files on the other partitions stay.
- **Changes the size of a partition with its files on it**: NTFS, exFAT, FAT32, APFS and Mac OS Extended. To divide a flash drive in two, choose “Divide Disk…” and create another partition in the free space. How it is done is described below.
- **Changes the format and keeps the files**: from NTFS, exFAT, FAT32, APFS or Mac OS Extended to exFAT, FAT32 or APFS, a whole disk or one partition. How it is done is described below.
- **Changes files on NTFS**: adds, replaces, renames and deletes them, makes folders, copies to the Mac and back, also by dragging to and from Finder. How it is done is described below.
- **Opens disks locked with BitLocker** in Windows, with the password or the recovery key: Finder reads the files, and they can be changed in the app. How it is done is described below.
- **Creates NTFS**, which macOS cannot do. Windows has checked such disks with `chkdsk` and found nothing to correct.
- **Ejects a disk, or says what stops it**, with the name and the icon of the app. It also finds apps that keep a file only in memory, as Preview does with a picture.
- **Is honest before erasing**: “now” and “after” side by side, the serial number, and, where files will be erased, a tick you have to put yourself. A format it does not know is called unknown, not empty.

Right before erasing, the disk is looked for once more by its record in the system, its serial number and its size, and a partition by where it lies. Names like `disk4s2` pass from one to another; these do not.
A partition is closed first, and if an app has files open on it, nothing happens and the app is named. `diskutil` alone would delete it with the open files.

## What it cannot do yet

- **Save to NTFS from other programs.** Files there are changed in the window of the app. A document on such a disk opens in its program, but to change it, copy it to the Mac and back.
- Move the beginning of a partition: it can only take free space right behind it. An NTFS partition cannot be smaller than the place where Windows keeps the list of files and its log, about 3 GB from the start on most disks.
- Keep the files when the new format is NTFS, when a whole disk has several partitions or more than one hidden, or when an APFS partition has several volumes. There is no “Keep files” on the page then, and formatting erases them.
- Format one partition for a Mac on a disk with the old partition table, MBR: macOS loses such a partition. The whole disk can be formatted for a Mac.
- Create a partition before the first one on a disk with GPT, or change single partitions where Windows has made logical ones.
- NTFS on disks with 4096-byte sectors, FAT32 larger than 2 TB, names of partitions other than Latin in FAT32.
- Lock a disk, change its password or turn BitLocker off: that is done in Windows. Open disks locked by another program, or with BitLocker by Windows 7 and earlier.

## How the files are kept

1. The disk is connected only for reading, and the app goes through every file. An NTFS disk has to be ejected in Windows first: pulled out, it may have files that only Windows can find, and the app refuses to go on. If even one of them cannot be carried over, the disk stays as it is, and you get the list with the reasons: a file larger than 4 GB for FAT32, two names that would become one, a file Windows has encrypted.
2. The files are copied to your Mac together with tags, dates and rights, and the copy is read back from the disk of the Mac and compared. The Mac needs enough free space for all of them.
3. Only then the disk is formatted. Until this moment you can stop, and nothing on the disk will have changed.
4. The files are returned, the disk is connected anew, and every file is read from it and compared once more. The copy on the Mac is deleted after that and not before.

If the disk is taken out, the app is closed or formatting fails after the copy has been checked, the files wait on the Mac, in `~/Library/Application Support/Silidisk`. Open the app, connect the disk, and it will offer to return them. A disk with other files on it, even if it looks the same, is left alone; an empty one of the same size and with the same serial number cannot be told apart, and before anything is written you see which disk it is.

macOS shows some files on NTFS wrong and says nothing: programs packed by Windows come out as zeros, links as empty files. So the app reads the list of files on such a disk by itself, and for that macOS asks for a password.
The trash of the disk, earlier versions of documents, the owner of a file and permissions of single users (ACL), the time when a file was last opened and the mark of Windows “from the internet” are not carried over. A file that lies in several folders at once (hard links) becomes several files.
When a whole disk gets another format, a hidden partition of it is gone, and if a computer starts from this disk, it will not any more. The app says so before the work.

## The size of a partition

- **NTFS**: the files stay on the disk. Those that lie in the part to be cut off are copied to free places before it, each copy is read back from the disk and compared, and only then the file leads there. Everything is reckoned before the first change: if the files do not fit, nothing is touched. If a place of the disk cannot be read, the work stops, the size stays what it was, and the file is named. Then the volume gets the new size, and after it the partition table; larger, the other way round. If the power goes in the middle, connect the disk to a Mac with this app first: every file is there, and the size can be changed once more. A computer with Windows opens such a disk too and may offer to check it; if the disk was cut off while it was writing the record of a file in very many pieces, that file may be damaged there. So first copy what matters to another place.
- **exFAT and FAT32**: macOS cannot change them, so the files go to this Mac and back, as with another format, see above. The trash of the partition does not come back, and an old computer that starts from it will not any more.
- **APFS and Mac OS Extended**: macOS does it itself. Mac OS Extended only on disks with GPT.

The other partitions of the disk do not change by a byte. For NTFS they are disconnected until the work is done, for exFAT and FAT32 at the beginning and once more when the files are copied: do not open files on them meanwhile. A restore point of Windows is never moved: the partition can be made smaller only as far as it reaches. A disk that Windows has not closed, or on which it sleeps, is refused.

## Files on NTFS

“Open” at a partition with NTFS opens its files in the app; you can also drag files onto the page of the disk. macOS asks for the password of an administrator, and until you click “Done” Finder does not show this partition; the others stay.

- Folders with the same name become one. About every file with a name that is taken you are asked: replace, skip or keep both. A package, like an app or a photo library, is one file for this: it is skipped or kept beside.
- A file gets its name on the disk when it is whole. Until then it lies in a folder of the app, `.silidisk-files-…`, and if the disk is pulled out in the middle, the app clears it the next time. An old file goes only when the new one is in its place, so replacing needs room for both.
- After every piece of work the disk is marked as closed. Pulled out while nothing is copied, it needs no check in Windows. After sleep the disk is read anew: it may have been in another computer.
- Dates and the tags of Finder go with the files. Other additions of macOS and rights do not. Links, files that Windows has packed or encrypted and files that are only in a cloud are not copied; each of them is named, with the reason.
- If you drag files from another NTFS disk that is open in Finder, macOS reads them: links there look like empty files, and what has not come from the cloud yet is zeros.
- There is no trash there: what is deleted is gone.
- A disk Windows has not closed, or sleeps on, or one that is damaged, is opened only for reading, and the page says what to do. If it was pulled out of a computer without ejecting, the last files may not be seen: only Windows can finish what it has begun.

## Disks locked with BitLocker

macOS does not know such disks at all: the app says that the partition may be protected by BitLocker, as far as the partition table tells it, and shows the button “Unlock…”. Type the password or the 48 digits of the recovery key, and then, in a window of macOS, the password of an administrator of the Mac. If BitLocker is paused on the disk, or has no password yet, leave the field empty: it opens without one, as in Windows. Without the password of the Mac nobody is let to the disk, so the app cannot tell beforehand whether it is BitLocker. The exception is a flash drive with FAT32 that Windows has locked so that its older versions can read it: on a Mac it looks like a full one with a small program on it, and the app calls it what it is as soon as macOS has connected it.

- Finder gets the disk only for reading, whatever its format is, and only as long as the app is open. That is on purpose: macOS writes to the places where BitLocker keeps its keys as soon as they look free, and after that nobody could open the disk, with any password.
- Files are changed in the app, with “Open”, as on any NTFS disk, see above, whatever the format of the partition is. They are encrypted on the way. What would touch the places of BitLocker is refused, and the three copies of its records are compared before: if they differ, the disk is only read.
- exFAT and FAT32 have no log by which a disk could be put in order after it was pulled out. While files are changed, the app keeps one of its own there, a hidden file of 2 MB, and deletes it when you are done. If the disk was pulled out, opening its files puts it in order; with less than about 2 MB free there is no room for the log, and Windows may have to check the disk. A disk that was not ejected is checked as a whole before anything is written to it; if it is not in order, its files can only be copied from it. A disk that is marked as closed is taken at its word, as Windows and macOS do. Neither format has a place for the tags of Finder, and FAT32 takes no file of 4 GB or more. macOS keeps tags and icons there in hidden files beside yours, `._name`: when a file is renamed or deleted here, its own goes with it; a file that is replaced, or copied to the Mac, loses them.
- A disk that Windows has not finished locking or unlocking is refused: a part of it is encrypted and a part is not, and only Windows knows which. Connect it to that computer and wait for the end.
- While a partition is open, the sizes, formats and names of the partitions of that disk cannot be changed: lock it first.
- “Lock”, ejecting the disk in Finder or quitting the app locks it again. The password is not kept, the key is only in memory.
- While the disk is open, its files can be read by the programs of this Mac, like those of any connected disk. macOS takes them from the app over an address of this Mac only; other programs of yours that ask there are turned away. Those of another person who is signed in to this Mac at the same time are not: the system does not tell the app about them.

Windows has unlocked disks with files the app had written, in every way of encryption it offers, checked them with `chkdsk` and compared every file. The power was cut off in the checks at thousands of moments while files were written, and more than seven hundred of the disks left behind, with NTFS, and with exFAT, FAT16 and FAT32 without BitLocker, were checked by Windows itself: no file that had been there was lost.

## Install

1. Download the `.dmg` file from [Releases](../../releases/latest), open it and drag Silidisk into Applications.
2. Open Silidisk. macOS will refuse the first time, because the app is not notarized by Apple.
3. Go to System Settings → Privacy & Security, find the message about Silidisk at the bottom and click **Open Anyway**. You need to do this once for each version you download.

macOS asks for the password of an administrator for NTFS, for disks locked with BitLocker, to change the size of exFAT and FAT32, and for partitions on a disk with the old partition table, MBR, when it has free space. The window is its own, the app does not see the password. Before that the app says why.

To remove Silidisk, move it to the Trash. It keeps no settings. If files of a disk are still waiting on this Mac, return them first.

## Before you format

**Copy the files you need to another place first**, even if the app is going to keep them. Erased files cannot be recovered, and this is a new program.

It needs an Apple Silicon Mac with macOS 26 or later. So far it has been run only on a 14-inch MacBook Pro with M5 Max and macOS 27.3, with two USB flash drives and with disk images. Memory cards and Thunderbolt disks have not been tried. On macOS 26 the checks pass, with disk images on a virtual Mac, and the app opens; the password has not been tried there.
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

It downloads the engine for disks of Windows, builds it and puts the app into `build/Silidisk.app`. An app you build yourself opens without the Privacy & Security step.

| Path | What's inside |
|---|---|
| `Sources/Eraser.swift` | erasing a whole disk, the conditions for touching any disk, NTFS |
| `Sources/Job.swift`, `Changer.swift` | what the person asks for, how the disk will look afterwards, and how it is done with one partition |
| `Sources/Keeper.swift`, `Returner.swift`, `Files.swift`, `Kept.swift` | another format with the files kept: the order of the work, one file with everything that belongs to it, the copy on this Mac |
| `Sources/Carrier.swift`, `Places.swift`, `Shelf.swift`, `NTFS.swift` | files on NTFS, and on exFAT and FAT32 behind BitLocker: how they go there and back, the two sides, the partition taken from macOS and given back, the calls of the engine |
| `Sources/BitLocker.swift`, `Outlet.swift`, `Opened.swift`, `LockPage.swift` | disks locked with BitLocker: the password and the key, the address macOS reads from, what is open now, the pages |
| `Sources/Resizer.swift`, `SizePage.swift` | another size of a partition with the files on it |
| `Sources/Table.swift` | the partition tables: a new line in MBR, which macOS cannot add, and another size in MBR and GPT |
| `Sources/Reader.swift` | the disks as they are at this moment, and the events of the system |
| `Sources/System.swift` | `diskutil`, ejecting, the password window, who keeps a disk busy |
| `Sources/Watch.swift` | what happens when a disk is taken out in the middle: no other disk gets its number |
| `Sources/Disk.swift` | formats, purposes, rules for names |
| `Sources/Browser.swift`, `DiskPage.swift`, `Pages.swift`, `KeepPages.swift`, `FilesPage.swift`, `FilesTable.swift`, `OpenFiles.swift`, `Layout.swift`, `Sidebar.swift`, `Views.swift` | the window |
| `Checks/` | everything below |

`./build.sh check` tries every condition of erasing on invented disks, then really erases disk images of its own, pulling some of them out in the middle; macOS is the judge.
Partitions are checked the same way, and Windows opens the disks they are on: formats, files, `chkdsk`.
Keeping the files is checked on disks made by macOS and by Windows: the app is killed at every step, the disk is pulled out, formatting fails, bytes of the copy are changed, and all files have to be there in the end or be named.
Files on NTFS go there and back, names are taken, the room ends, the disk is pulled out in the middle of a file; macOS compares every file, and Windows checks the disk with `chkdsk`.
`./build.sh guards` takes 396 protections out of a copy of the code, one at a time, and makes sure the checks notice each. One of them is left out on your own Mac: without it macOS would erase whatever disk is connected in those seconds. On GitHub all of them run.

## Thanks

NTFS is created by [rust-fs-ntfs](https://github.com/antimatter-studios/rust-fs-ntfs), with [our changes](https://github.com/klasnyi/rust-fs-ntfs/tree/diski); files on exFAT and FAT32 behind BitLocker are changed by [rust-fs-exfat](https://github.com/antimatter-studios/rust-fs-exfat) and [rust-fs-fat](https://github.com/antimatter-studios/rust-fs-fat) of the same author. Licenses: [THIRD-PARTY.md](THIRD-PARTY.md).
