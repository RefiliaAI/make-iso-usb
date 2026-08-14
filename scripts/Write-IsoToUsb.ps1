<#
.SYNOPSIS
    Writes an ISO image raw (dd-style) onto a USB physical disk to make it bootable.

.DESCRIPTION
    Opens the target physical drive directly and copies the ISO's bytes onto it
    sector-by-sector, the same way Rufus/balenaEtcher "DD image" mode works.
    This destroys ALL existing data and partitions on the target disk.

    Must be run elevated (Administrator). Refuses to touch any disk that isn't
    reported as a USB bus device.

.PARAMETER IsoPath
    Path to the .iso file to write.

.PARAMETER DiskNumber
    Windows disk number of the target USB drive (see `Get-Disk`).

.EXAMPLE
    .\Write-IsoToUsb.ps1 -IsoPath C:\isos\ubuntu.iso -DiskNumber 2
#>
param(
    [Parameter(Mandatory = $true)][string]$IsoPath,
    [Parameter(Mandatory = $true)][int]$DiskNumber
)

$ErrorActionPreference = 'Stop'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "This script must be run as Administrator."
}

if (-not (Test-Path -LiteralPath $IsoPath)) {
    throw "ISO not found: $IsoPath"
}

$disk = Get-Disk -Number $DiskNumber
if ($disk.BusType -ne 'USB') {
    throw "Disk $DiskNumber has BusType '$($disk.BusType)', not USB. Refusing to write for safety."
}

Write-Host "Target: Disk $DiskNumber - $($disk.FriendlyName) ($([math]::Round($disk.Size / 1GB, 1)) GB)"

Write-Host "Clearing existing partitions/volumes on disk $DiskNumber (releases file-system locks)..."
$diskpartScript = New-TemporaryFile
Set-Content -LiteralPath $diskpartScript -Value @("select disk $DiskNumber", "clean") -Encoding ASCII
$diskpartOutput = & diskpart.exe /s $diskpartScript.FullName
Remove-Item -LiteralPath $diskpartScript -Force
if ($LASTEXITCODE -ne 0) {
    throw "diskpart failed to clean disk $DiskNumber (exit $LASTEXITCODE):`n$diskpartOutput"
}
Start-Sleep -Seconds 1

$physicalPath = "\\.\PhysicalDrive$DiskNumber"
$bufferSize = 4MB

$isoStream = [System.IO.File]::OpenRead($IsoPath)
$diskHandle = [System.IO.File]::Open($physicalPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)

try {
    $isoLength = $isoStream.Length
    $buffer = New-Object byte[] $bufferSize
    $totalWritten = 0L

    while ($true) {
        $read = $isoStream.Read($buffer, 0, $bufferSize)
        if ($read -le 0) { break }
        $diskHandle.Write($buffer, 0, $read)
        $totalWritten += $read
        $pct = [math]::Round(($totalWritten / $isoLength) * 100, 1)
        Write-Progress -Activity "Writing ISO to Disk $DiskNumber" -Status "$pct% ($totalWritten / $isoLength bytes)" -PercentComplete $pct
    }
    $diskHandle.Flush()
    Write-Progress -Activity "Writing ISO to Disk $DiskNumber" -Completed
    Write-Host "Done: wrote $totalWritten bytes to $physicalPath."
}
finally {
    $diskHandle.Dispose()
    $isoStream.Dispose()
}

Write-Host "Rescanning disk..."
Update-Disk -Number $DiskNumber
Start-Sleep -Seconds 2
Get-Disk -Number $DiskNumber | Format-Table -AutoSize
Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Format-Table -AutoSize
