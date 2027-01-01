#!/bin/zsh
# Builds Silidisk. Xcode is not needed, only the Command Line Tools and Rust. No command shows a window on the screen.
#   ./build.sh             build/Silidisk.app
#   ./build.sh dmg         the same, and build/Silidisk-<version>.dmg
#   ./build.sh check [n] [parts]   every condition of erasing on invented disks, both languages, the disks of this Mac by reading, real erasing on
#                          own images; n parts at the same time, all of them if it is not given: with many images at work macOS itself fails now and then
#   ./build.sh guards [words]   proves that the checks notice when a protection is taken out of the code; with words, only some of them
#   ./build.sh names       the rules for names of disks against diskutil, on an own image
#   ./build.sh disks <dir> disks divided by the app, for Checks/windows.py
#   ./build.sh pictures    every page with invented disks, build/pictures/ru and build/pictures/en
#   ./build.sh real [dir]  the disks of this Mac against diskutil, only by reading; with a folder also pictures: they show real names
#   ./build.sh stick <serial number>   ERASES this external disk several times, by the buttons of the window
#   ./build.sh drag <there> <mine> <x> <y>   files between the window and Finder with the mouse, only on a Mac of GitHub
#   ./build.sh idle        memory and processor while nobody touches the window
# SILIDISK_ENGINE is a copy of the NTFS engine to use instead of the one named here.
set -euo pipefail
cd "${0:A:h}"
[[ "${1:-}" == (|dmg|check|guards|names|disks|pictures|real|stick|idle|drag) ]] || { echo "Unknown: $1"; exit 64; }
version="0.5"; id="io.github.klasnyi.silidisk"; app="build/Silidisk.app"
engine_page="https://github.com/klasnyi/rust-fs-ntfs"; engine_commit="175aac1d1956da8fa4c3da597f012878e814b967"
mkdir -p build

engine="${SILIDISK_ENGINE:-}"
if [[ -z "$engine" ]]; then
    engine="$PWD/build/engine"
    git init -q "$engine"
    # Only this version, without the history.
    [[ "$(git -C "$engine" rev-parse -q --verify HEAD)" == "$engine_commit" ]] || {
        git -C "$engine" fetch -q --depth 1 "$engine_page" "$engine_commit"
        git -C "$engine" checkout -q --detach FETCH_HEAD
    }
fi
export SILIDISK_LIBRARY="$PWD/build/libntfs_layer.a" SILIDISK_HEADER="$engine/layer/include/disks.h"
# Without this the messages of the engine have the folders of whoever has built it.
cargo_home="${CARGO_HOME:-$HOME/.cargo}"; target="${CARGO_TARGET_DIR:-$PWD/build/target}"
(cd "$engine/layer" && CARGO_TARGET_DIR="$target" RUSTFLAGS="--remap-path-prefix=${engine:A}=engine --remap-path-prefix=${cargo_home:A}=cargo" cargo build -q --release --locked --lib)
cp "$target/release/libntfs_layer.a" "$SILIDISK_LIBRARY"
compile() { swiftc -O -swift-version 5 -module-name Silidisk -target arm64-apple-macos26.0 -file-prefix-map "$PWD=." -import-objc-header "$SILIDISK_HEADER" "$@" "$SILIDISK_LIBRARY"; }

if [[ "${1:-}" == (|dmg) ]]; then
    rm -rf "$app"; mkdir -p "$app/Contents/MacOS"; cp -R Resources "$app/Contents/Resources"; cp LICENSE THIRD-PARTY.md "$app/Contents/Resources/"
    compile Sources/*.swift -o "$app/Contents/MacOS/Silidisk"
    strip -x "$app/Contents/MacOS/Silidisk"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Silidisk</string>
<key>CFBundleExecutable</key><string>Silidisk</string>
<key>CFBundleIconFile</key><string>Silidisk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
<key>NSRemovableVolumesUsageDescription</key><string>To keep the files of a disk when its format changes, the app has to read them.</string>
</dict></plist>
PLIST
    plutil -lint -s "$app/Contents/Info.plist"; codesign --force --sign - "$app"
    if [[ "${1:-}" == dmg ]]; then
        rm -rf build/dmg; mkdir build/dmg; cp -R "$app" build/dmg/; ln -s /Applications build/dmg/Applications
        hdiutil create -quiet -volname Silidisk -srcfolder build/dmg -format UDZO -ov "build/Silidisk-$version.dmg"; rm -rf build/dmg
        echo "build/Silidisk-$version.dmg"
    fi
    exit
fi

[[ "$1" == guards ]] && exec python3 -B Checks/mutations.py "${@:2}"
t=$(mktemp -d)
# A check that has crashed leaves its images connected. Only those from its own folder are taken away.
clean() { hdiutil info 2>/dev/null | awk -v t="$t" '/^image-path/ { mine = index($0, t) } mine && /^\/dev\/disk[0-9]+[ \t]/ { print $1 }' | while read d; do hdiutil detach "$d" -force >/dev/null 2>&1 || true; done; rm -rf "$t"; }
trap clean EXIT
cp -R Resources/. "$t"; compile -D CHECKS -emit-localized-strings -emit-localized-strings-path "$t" ${${(f)"$(ls Sources/*.swift)"}:#*/main.swift} Checks/*.swift -o "$t/checks"
ru=(-AppleLanguages "(ru)" -AppleLocale ru_RU); en=(-AppleLanguages "(en)" -AppleLocale en_US)
case "$1" in
    pictures) rm -rf build/pictures; for l in ru en; do mkdir -p "build/pictures/$l"; "$t/checks" snapshots "build/pictures/$l" ${(P)l}; done ;;
    check)
        python3 -B Checks/texts.py "$t"; bad=0; pids=(); at_once="${2:-0}"
        part() { while (( at_once > 0 && ${#jobstates} >= at_once )); do sleep 0.2; done; local out="$t/$1.txt"; shift; "$t/checks" "$@" > "$out" 2>&1 & pids+=($!); }
        # The disks from Windows are made by Checks/ntfs.py; their folder is named in SILIDISK_NTFS.
        [[ -n "${SILIDISK_NTFS:-}" ]] && ntfs=(ntfs) || { ntfs=(); echo "SILIDISK_NTFS is not set: disks from Windows are not checked"; }
        # Disks locked by Windows are made by Checks/locked.ps1; their folder is named in SILIDISK_LOCKED.
        [[ -n "${SILIDISK_LOCKED:-}" ]] && ntfs+=(locked) || echo "SILIDISK_LOCKED is not set: disks locked with BitLocker are not checked"
        all=(guards-ru guards-en real formats trouble replaced window mbr gpt partitions keep refused broken returns single writing pulled carrying page sizes-mbr sizes-gpt sizes-copy sizes-mac sizes-table $ntfs)
        parts=("${@:3}"); (( ${#parts} )) || parts=($all)
        for n in $parts; do (( ${all[(Ie)$n]} )) || { echo "Unknown part: $n"; exit 64; }; done
        for n in $parts; do
            case $n in
                guards-ru) part $n guards "" $ru ;;
                guards-en) part $n guards "" $en ;;
                real) part $n real "" $ru ;;
                *) mkdir "$t/$n"; part $n images "$t/$n" $n $ru ;;
            esac
        done
        for p in $pids; do wait $p || bad=1; done
        for n in $parts; do echo "== $n"; cat "$t/$n.txt"; done; exit $bad ;;
    names) "$t/checks" names "$t" $ru ;;
    disks) mkdir -p "${2:?a folder for the disks}"; "$t/checks" disks "$2" $ru ;;
    real) "$t/checks" real "${2:-}" $ru ;;
    stick) "$t/checks" stick "${2:?the serial number of the disk to erase}" $ru; "$t/checks" stick-partitions "$2" $ru; "$t/checks" stick-keeping "$2" $ru ;;
    drag) mkdir -p build/drag; "$t/checks" drag "$PWD/build/drag" "${@:2}" $en ;;
    idle) "$t/checks" idle 60 $ru ;;
esac
