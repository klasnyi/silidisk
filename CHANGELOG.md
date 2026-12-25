# Changes

## 0.3.2

- When the copy of the files is whole and the disk is taken out before it is formatted, the copy stays on this Mac, as the window says. In 0.3.1 it was deleted if that happened while the app waited for macOS to let the disk go, and in 0.3 while it waited for the screen to be unlocked. Nothing had been written to the disk by then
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
