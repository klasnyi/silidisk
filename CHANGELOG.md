# Changes

## 0.2

Partitions, as in Disk Management of Windows. One partition is changed, the files on the others stay.

- Create a partition of any size in the free space of a disk: for Windows or a TV, and for a Mac if the disk has the partition table GPT
- Delete one partition, or give it another format
- Rename a partition, NTFS included
- Free space is shown, and every page has “now” and “after” for the whole disk
- A partition with open files is not touched, and the app that holds them is named. macOS itself would delete it without a word
- A disk with something hidden that macOS does not show is left alone, only the whole disk can be formatted
- If macOS could not even begin to format a disk, the app says that nothing has changed and connects the disk again. Before, it said that the files may be gone

Not yet: changing the size of a partition with files on it, keeping the files while the format changes.

## 0.1

The first version.

- All disks in one window, with partitions, formats and the space used
- Formatting in exFAT, FAT32, APFS and NTFS, by the purpose of the disk
- Ejecting, with the name of the app that keeps the disk busy
- English and Russian
