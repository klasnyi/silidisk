# Changes

## 0.8

- **A new page of a disk.** Click a partition in the strip to choose it. One button opens it, everything else is in the menu “More”, and nothing that deletes files is beside what opens them. With six partitions there are three buttons on the page instead of 27
- “Open” shows the files where they can be changed: for NTFS and for disks locked with BitLocker in the app, for the others in Finder. Files can be dragged onto the page of such a disk
- **A format is chosen by its name**: exFAT, FAT32, APFS or NTFS, with the devices that open it below. Before, it was “for a TV or a car stereo”
- When the files stay, the format is changed from one page instead of two. A name that FAT32 does not take is changed for you, “КИНО” to “KINO”. If a file is too large for FAT32, another format can be chosen at once
- “Erase All Files…” is apart from “Change Format…”: the format and the name stay, only the files go. Before, one button did both, and said that it deletes files even when it would keep them
- “Divide Disk…” offers half of the disk, and when it is done, a partition can be created in the free space at once
- The name of a partition is changed where it stands. “Eject” is on the page of files and where a work ends
- A partition whose format macOS does not know is told apart by the partition table: one that may be locked by Windows, and one of Linux. A disk without a name is called by its model
- Every text has been written anew, in English and Russian: shorter, and with one word for one thing

## 0.7

- **Files on exFAT and FAT32 behind BitLocker can be changed.** “Change Files…” adds, replaces, renames and deletes them on every disk the app has unlocked, as on NTFS so far. If such a disk is pulled out in the middle, the files that were there are whole, and “Change Files…” puts the disk in order the next time; with less than about 2 MB free, Windows may have to check it
- When macOS itself holds a disk for a moment, “Eject” tries again for two seconds. Before, it failed at once, and had to be pressed once more
- Tags and icons of Finder, which macOS keeps on these formats in hidden files beside yours, go with a file that is renamed or deleted
- What is not kept there: tags of Finder, when a file is copied to such a disk or from it, or replaced there, and on FAT32 a file of 4 GB or more. Such a file is named, and the others are copied

## 0.6

- **Disks locked with BitLocker are opened.** The new button “Open with a Password…” takes the password or the recovery key. Finder reads the files, whatever the format is; on NTFS they are changed here with “Change Files…”. “Lock”, ejecting in Finder or quitting locks the disk again
- A flash drive with FAT32 that Windows has locked so that its older versions can read it looks like a full one on a Mac. The app calls it locked and opens it too
- What the app cannot do yet: change files on exFAT and FAT32 behind BitLocker, lock a disk, change its password
- A file or a folder is deleted from a folder of NTFS also in the rare case when the list of names had no room to be put in order. Before, the app refused, and nothing was changed

## 0.5

- **The size of a partition is changed, and its files stay.** The new button “Change Size…” makes a partition smaller or larger, as far as the free space right behind it goes. On NTFS the app moves the files that are in the way on the disk itself; files on exFAT and FAT32 go to this Mac and back, and every one of them is checked; APFS and Mac OS Extended are done by macOS
- To divide a flash drive in two, its only partition does not have to be deleted any more
- What the app cannot do yet: move the beginning of a partition, or add free space that lies before it
- A tag that the power cut off in the middle, on a disk whose files are being returned after an interrupted work, is written anew. A tag given to a file while its copy was waiting on this Mac does not make the disk another one
- **A disk Windows has locked with BitLocker is not taken for FAT32.** Windows can lock a flash drive so that a Mac sees a sound FAT32 disk with one small program on it. Before, if there was free space on such a disk, a change of its format with the files kept destroyed the locked files. Now the app says what the disk is and changes nothing
- If another program holds the disk when the app needs the password, the app waits for a moment and then says that the disk is in use. Before, it asked for the password in vain and said that there was no access without it

## 0.4

- **Files on NTFS can be changed.** The new button “Change Files…” opens the files of an NTFS partition: add, replace, rename and delete them, make folders, copy to this Mac and back, also by dragging to and from Finder. It asks for the password of an administrator. macOS itself only reads such disks
- What the app cannot do yet: save to such a disk from other programs
- Folders and files that OneDrive keeps in step are not taken for links when the format of a disk changes with its files kept, as long as they are on the disk
- **An NTFS disk pulled out of Windows without ejecting does not get another format with its files kept.** Its last files may be only in the log of Windows, and nobody else sees them. Before, such files were lost without a word. Eject the disk in Windows first
- Such a disk is not renamed either, and the app says why
- An NTFS disk that ntfs-3g or a program built on it has written to stays healthy for Windows after the app has renamed it. Before, Windows asked for a full repair
- Files on their way back after an interrupted change of format do not lose tags given to them in between
- When the format of a disk changes with the files kept, the disk is known by its own record all the way. Before, if somebody connected it again for writing while its copy was checked, and another disk with the same name took its place in Finder, a file written to it at that moment was lost; and if only its volume was disconnected while the files went back, the other disk could lose tags and files with names like “._name”

## 0.3.3

- **A disk connected instead of another one is not erased.** If a disk was taken out while it was formatted and another one was connected within about five seconds, macOS gave it the same number and went on with it: the second disk was formatted. Now the app takes that number itself the moment the disk is gone, and the next one gets another. Files that go back to a disk are not written to another one either
- If the disk was taken out and connected again within a few seconds, the app could wait for ever
- On an NTFS disk with a damaged list of files the app does not change the format: some files could be missing from that list without a word
- A size like “nan” typed for a partition closed the app
- The page before the format changes is agreed to only with a click, not with the Return key
- When the format has not been changed, the disk can be written to again, also if another program was looking at it at that moment. If that is not possible, the app says so
- If the disk is taken out while its files are copied, the app says so and does not call the disk failing. If it is taken out right after all files are back, the app says that they are back
- When the files cannot be returned because another program holds the disk or macOS does not let the app read it, the app says that
- FAT32 and APFS are not offered for disks under 36 MB: they do not fit there

## 0.3.2

- When the copy of the files is whole and the disk is taken out before it is formatted, the copy stays on this Mac. It goes only when every file has been seen on the disk again. Before, it was deleted, though the files were still on the disk that had been taken out
- If a partition or a volume is made on the disk while its files are copied, the disk is not formatted. Before, what was in it was erased without a word

## 0.3.1

- Before a whole disk gets another format with its files kept, the app says that a computer will not start from it any more and that a hidden partition is not carried over. In 0.3 it said so only for disks with the partition table MBR and a hidden partition, and a loader on a disk with GPT was gone without a word. The files that you see on the disk are not affected
- The app also says that earlier versions of documents, which macOS keeps on the disk, are not carried over
- Right after a disk was connected or formatted macOS itself may hold it for a moment. When a whole disk is formatted, the app now waits and tries again, up to ten times, as long as nobody has connected it anew. Before, it said at once that the disk is in use
- Windows now checks the files on disks that have got another format

## 0.3

Another format, and the files stay.

- A disk or one partition with NTFS, exFAT, FAT32, APFS or Mac OS Extended can become exFAT, FAT32 or APFS without losing its files. They are copied to this Mac, the copy is checked, the disk is formatted, the files are returned, and every one of them is read from the disk and compared
- If even one file cannot be carried over, the disk is not touched, and the file is named together with the reason
- Tags, colours, icons, dates and rights are kept as far as the new format can keep them
- If the work is interrupted, the files wait on this Mac, and the app returns them later
- The name of a disk can be left empty, the app gives it one
- On NTFS the app reads the list of files itself: macOS shows some of them wrong and says nothing

Not yet: the same with NTFS as the new format, changing the size of a partition with files on it.

## 0.2

Partitions, as in Disk Management of Windows. One partition is changed, the files on the others stay.

- Create a partition of any size in the free space of a disk: for Windows or a TV, and for a Mac if the disk has the partition table GPT
- Delete one partition, or give it another format
- Rename a partition, NTFS included
- Free space is shown, and every page has “now” and “after” for the whole disk
- A partition with open files is not touched, and the app that holds them is named. macOS itself would delete it without a word
- A disk with something hidden that macOS does not show is left alone, only the whole disk can be formatted
- If another program keeps the whole disk open, the app says that the disk is in use, and connects it again. Before, it said that the files may be gone

Not yet: changing the size of a partition with files on it, keeping the files while the format changes.

## 0.1

The first version.

- All disks in one window, with partitions, formats and the space used
- Formatting in exFAT, FAT32, APFS and NTFS, by the purpose of the disk
- Ejecting, with the name of the app that keeps the disk busy
- English and Russian
