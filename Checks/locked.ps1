# Disks locked with BitLocker in every way Windows offers, for the checks on a Mac; and the verdict of Windows about those the app has written to.
#   pwsh Checks/locked.ps1 make <folder>
#   pwsh Checks/locked.ps1 judge <folder>
# The passwords are only for disks made and thrown away here. Elevated Windows only.
param([string]$what, [string]$folder)
$ErrorActionPreference = 'Stop'
Start-Service BDESVC
New-Item -ItemType Directory -Force $folder | Out-Null
$folder = (Resolve-Path $folder).Path
$password = 'Пароль й-1'
$secret = ConvertTo-SecureString $password -AsPlainText -Force
function Disk([string[]]$lines) {
    $said = $lines -join "`n" | diskpart
    # It may end with an error after all of them are done (seen twice on 01.01.2027), so it is asked about every one.
    if ($LASTEXITCODE -and [regex]::Matches("$said", 'DiskPart succe').Count -lt $lines.Count) { throw "diskpart $LASTEXITCODE`n" + ($said -join "`n") }
}

if ($what -eq 'make') {
    $told = foreach ($one in @(
            @('ntfs-xts128', 'ntfs', 'XtsAes128', $true, ''), @('ntfs-xts256', 'ntfs', 'XtsAes256', $false, ''), @('ntfs-cbc128', 'ntfs', 'Aes128', $true, ''),
            @('ntfs-cbc256', 'ntfs', 'Aes256', $true, ''), @('exfat-xts128', 'exfat', 'XtsAes128', $true, ''), @('fat32-cbc128', 'fat32', 'Aes128', $true, ''),
            @('ntfs-paused', 'ntfs', 'XtsAes128', $true, ''),
            @('disguised-fat32', 'fat32', 'aes128', $true, 'FAT32'), @('disguised-exfat', 'exfat', 'aes128', $true, 'FAT32'))) {
        $name, $fs, $method, $used, $seen = $one
        $file = "$folder\$name.vhd"; $size = $seen ? 200 : 100
        # The letter of the disk before is not free at once.
        for ($n = 0; $n -lt 60 -and (Get-Volume -DriveLetter X -ErrorAction SilentlyContinue); $n++) { Start-Sleep 1 }
        Disk "create vdisk file=`"$file`" maximum=$size type=fixed", "select vdisk file=`"$file`"", 'attach vdisk', 'create partition primary', "format fs=$fs quick label=LOCKED", 'assign letter=X'
        Set-Content X:\one.txt 'one'
        New-Item -ItemType Directory X:\Folder | Out-Null
        $bytes = [byte[]]::new(3000000); [Random]::new(7).NextBytes($bytes); [IO.File]::WriteAllBytes('X:\Folder\three.bin', $bytes)
        if ($seen) {
            manage-bde -on X: -RecoveryPassword -DiscoveryVolumeType $seen -UsedSpaceOnly -EncryptionMethod $method | Out-Null
            if ($LASTEXITCODE) { throw "manage-bde: $LASTEXITCODE" }
            $null = Add-BitLockerKeyProtector -MountPoint X: -PasswordProtector -Password $secret -WarningAction SilentlyContinue
        } else {
            $null = Enable-BitLocker -MountPoint X: -EncryptionMethod $method -UsedSpaceOnly:$used -SkipHardwareTest -PasswordProtector -Password $secret -WarningAction SilentlyContinue
            $null = Add-BitLockerKeyProtector -MountPoint X: -RecoveryPasswordProtector -WarningAction SilentlyContinue
        }
        for ($n = 0; $n -lt 300 -and (Get-BitLockerVolume X:).VolumeStatus -ne 'FullyEncrypted'; $n++) { Start-Sleep 1 }
        $v = Get-BitLockerVolume X:
        if ($v.VolumeStatus -ne 'FullyEncrypted') { throw "${name}: $($v.VolumeStatus)" }
        if ($name -like '*paused') { manage-bde -protectors -disable X: | Out-Null; if ($LASTEXITCODE) { throw "pause: $LASTEXITCODE" } }
        [ordered]@{ name = $name; fs = $fs; method = "$($v.EncryptionMethod)"; password = $password; disguised = [bool]$seen; paused = $name -like '*paused'
            recovery = ($v.KeyProtector | Where-Object KeyProtectorType -eq RecoveryPassword).RecoveryPassword; sha256 = (Get-FileHash X:\Folder\three.bin).Hash }
        # One with a paused lock cannot be locked.
        if ($name -notlike '*paused') { manage-bde -lock X: -ForceDismount | Out-Null } else { mountvol X: /p | Out-Null }
        Disk "select vdisk file=`"$file`"", 'detach vdisk'
        Write-Host "$name $($v.EncryptionMethod)"
    }
    ConvertTo-Json @($told) | Set-Content "$folder\keys.json" -Encoding utf8NoBOM
    exit 0
}

$bad = 0
$disks = @(Get-ChildItem "$folder\*.vhd")
if ($disks.Count -lt 4) { throw "only $($disks.Count) disks to judge" }
foreach ($d in $disks) {
    $want = Get-Content ($d.FullName -replace 'vhd$', 'json') -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
    Disk "select vdisk file=`"$($d.FullName)`"", 'attach vdisk'
    Start-Sleep 2
    $p = Get-Disk | Where-Object Location -eq $d.FullName | Get-Partition | Select-Object -First 1
    if (-not $p.DriveLetter) { $p | Set-Partition -NewDriveLetter X; $x = 'X:' } else { $x = "$($p.DriveLetter):" }
    # One with a paused lock is open already.
    $state = (Get-BitLockerVolume $x).LockStatus
    if ($state -ne 'Unlocked') { $state = (Unlock-BitLocker -MountPoint $x -Password $secret).LockStatus }
    chkdsk $x | Out-Host; $sound = $LASTEXITCODE -eq 0
    $got = @{}
    # Nobody is let into the folders of Windows itself.
    Get-ChildItem "$x\" -Force | Where-Object Name -notin 'System Volume Information', '$RECYCLE.BIN' |
        ForEach-Object { $_.PSIsContainer ? (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force) : $_ } |
        ForEach-Object { $got[$_.FullName.Substring(3).Replace('\', '/')] = (Get-FileHash -LiteralPath $_.FullName).Hash }
    $wrong = @($want.Keys | Where-Object { $got[$_] -ne $want[$_] }) + @($got.Keys | Where-Object { -not $want.ContainsKey($_) })
    $good = $state -eq 'Unlocked' -and $sound -and -not $wrong -and $want.Count -gt 40
    Write-Host ('{0} {1}: {2}, chkdsk {3}, files {4} of {5}, wrong: {6}' -f ($good ? '  ok    ' : '  ERROR '), $d.Name, $state, ($sound ? 'clean' : 'NOT CLEAN'), ($want.Count - $wrong.Count), $want.Count, ($wrong[0..3] -join ', '))
    $bad += -not $good
    Disk "select vdisk file=`"$($d.FullName)`"", 'detach vdisk'
}
exit $bad
