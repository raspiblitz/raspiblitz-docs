<#
.SYNOPSIS
Build on the PiKVM and collect the verified unsigned archive, or collect an existing run.
.EXAMPLE
./Get-Release.ps1 -List
.EXAMPLE
./Get-Release.ps1 -Check minimal
.EXAMPLE
./Get-Release.ps1 -Build fatpack
.EXAMPLE
./Get-Release.ps1 -Destination D:\Releases
.EXAMPLE
./Get-Release.ps1 -RunId 20261126T143254Z-01d2995d
#>
[CmdletBinding(DefaultParameterSetName = 'Pickup')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Check')]
    [ValidateSet('minimal', 'fatpack')]
    [string] $Check,

    [Parameter(Mandatory, ParameterSetName = 'Build')]
    [ValidateSet('minimal', 'fatpack')]
    [string] $Build,

    [Parameter(ParameterSetName = 'Pickup')]
    [ValidatePattern('(?-i)\A[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}\z')]
    [string] $RunId,

    [Parameter(Mandatory, ParameterSetName = 'List')]
    [switch] $List,

    [string] $Destination = (Join-Path (Join-Path $HOME 'Downloads') 'RaspiBlitz'),

    [ValidatePattern('\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z')]
    [string] $PiKvm = 'pikvm-release'
)

$ErrorActionPreference = 'Stop'
# Use the explicit exit-code checks below even when the caller opts into native exceptions.
$PSNativeCommandUseErrorActionPreference = $false
$sshOptions = @('-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
                '-o', 'ConnectTimeout=15', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3')
$stateDir = '/var/lib/kvmd/msd/raspiblitz-image-build'
$controller = "/usr/bin/python $stateDir/controller/tools/pikvm-minimal/build.py"
if ($Check) {
    ssh @sshOptions $PiKvm "$controller check --variant $($Check.ToLowerInvariant())" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Preflight failed on $PiKvm. No build was requested." }
    return
}
if ($List) {
    $lines = @(ssh @sshOptions $PiKvm "$controller list --details")
    if ($LASTEXITCODE -ne 0) { throw 'Cannot list export details. Check SSH and the installed controller version.' }
    if (-not $lines.Count) { Write-Host "No runs recorded on $PiKvm." }
    foreach ($line in $lines) { $line | ConvertFrom-Json }
    return
}
if ($Build) {
    $Build = $Build.ToLowerInvariant()
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ', [cultureinfo]::InvariantCulture)
    $RunId = "$stamp-" + [guid]::NewGuid().ToString('N').Substring(0, 8)
} else {
    $lines = @(ssh @sshOptions $PiKvm "$controller list")
    if ($LASTEXITCODE -ne 0) { throw "Could not list builds on $PiKvm. Check SSH connectivity and the controller path." }
    $runs = @(foreach ($line in $lines) {
        if ($line -cnotmatch '^([0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}) ([a-z-]+)$') {
            throw 'Unexpected controller response. Check the PiKVM run list.'
        }
        [pscustomobject]@{ RunId = $Matches[1]; Status = $Matches[2] }
    })
    if (-not $RunId) {
        $ready = @($runs | Where-Object Status -CEQ exported)
        if ($ready.Count -eq 0) { throw 'No completed export is waiting on the PiKVM. Check the status with -List.' }
        if ($ready.Count -gt 1) { throw "Select a completed export with -RunId. Available: $($ready.RunId -join ', ')" }
        $RunId = $ready[0].RunId
    }
    $run = @($runs | Where-Object RunId -CEQ $RunId)
    if ($run.Count -ne 1) { throw "Unknown or ambiguous run $RunId on $PiKvm. Check the run list with -List." }
    $state = $run[0].Status
    if ($state -cnotin @('exported', 'downloaded')) {
        throw "Run $RunId is $state. Only exported runs are available. Check: ssh $PiKvm journalctl -u rb-release-$RunId"
    }
}

$destinationDir = [IO.Directory]::CreateDirectory(
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)).FullName
$retry = "& '$($PSCommandPath.Replace("'", "''"))' -PiKvm $PiKvm -RunId $RunId -Destination '$($destinationDir.Replace("'", "''"))'"
if ($Build) {
    $unit = "rb-release-$RunId"
    Write-Host "PiKVM build $Build ($RunId). Log: ssh $PiKvm journalctl -fu $unit"
    Write-Host "After a workstation disconnect, collect this run when exported: $retry"
    # The controller and its journal belong to the PiKVM service manager, independent of this SSH client.
    ssh @sshOptions $PiKvm "$controller start --wait --variant $Build --run-id $RunId" | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw ("PiKVM build or connection failed. Check: ssh $PiKvm journalctl -u $unit. " +
               "Guest log: ssh $PiKvm tail -n 50 $stateDir/$RunId/guest.log")
    }
}

$remoteRun = "$stateDir/$RunId/export"
$releaseDir = Join-Path $destinationDir $RunId
$stagingDir = Join-Path $destinationDir ".download-$RunId"

function Test-ByteCount($Value) {
    return ($Value -is [int] -or $Value -is [long]) -and $Value -gt 0
}

function Test-SetupProbe($Probe) {
    return $Probe.setup_state -is [string] -and $Probe.setup_phase -is [string] -and
        $Probe.setup_message -is [string] -and
        "$($Probe.setup_state)/$($Probe.setup_phase)/$($Probe.setup_message)" -cin @(
            'noHDD/boot/>=1TB', 'waitsetup/setup/Please start Setup')
}

function Read-Manifest([string] $Directory) {
    $report = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $Directory 'build.json') | ConvertFrom-Json
    # PowerShell can coerce a JSON string or array into a successful comparison.
    # Require scalar values before building SFTP commands or issuing a receipt.
    if ($report.run -isnot [string] -or $report.run -cne $RunId -or
        $report.archive -isnot [string] -or
        $report.archive -cnotmatch '\Araspiblitz-(min|fat)-v[0-9][a-zA-Z0-9.-]+\.img\.gz\z' -or
        $report.archive_sha256 -isnot [string] -or $report.archive_sha256 -cnotmatch '\A[a-f0-9]{64}\z' -or
        $report.raw_sha256 -isnot [string] -or $report.raw_sha256 -cnotmatch '\A[a-f0-9]{64}\z' -or
        -not (Test-ByteCount $report.archive_bytes) -or -not (Test-ByteCount $report.raw_bytes) -or
        -not (Test-ByteCount $report.target_bytes) -or $report.raw_bytes -gt $report.target_bytes -or
        $report.test_boot_nvme_isolated -isnot [bool] -or -not $report.test_boot_nvme_isolated) {
        throw 'Unexpected release manifest.'
    }
    $variant = if ($report.archive.StartsWith('raspiblitz-fat-')) { 'fatpack' } else { 'minimal' }
    # Minimal exports created before variant support did not record the variant.
    $legacy = $variant -eq 'minimal' -and -not $report.PSObject.Properties['variant']
    if ((-not $legacy -and ($report.variant -isnot [string] -or $report.variant -cne $variant)) -or
        ($Build -and $Build -ne $variant)) {
        throw 'Requested variant, manifest and archive name disagree.'
    }
    if ($variant -eq 'fatpack') {
        $minimum = $report.fatpack_root_free_bytes
        $web = $report.fatpack_web_probe
        if (-not (Test-ByteCount $minimum) -or
            -not (Test-ByteCount $report.fatpack_root_cold_available_bytes) -or
            -not (Test-ByteCount $report.fatpack_root_boot_available_bytes) -or
            $report.fatpack_root_cold_available_bytes -lt $minimum -or $report.fatpack_root_boot_available_bytes -lt $minimum -or
            $web.index_sha256 -isnot [string] -or $web.index_sha256 -cnotmatch '\A[a-f0-9]{64}\z' -or
            -not (Test-SetupProbe $web)) {
            throw 'Fatpack has no passing root-space and setup-API evidence. It cannot be collected for signing.'
        }
    } elseif ($report.PSObject.Properties['minimal_setup_probe']) {
        if (-not (Test-SetupProbe $report.minimal_setup_probe)) {
            throw 'Minimal setup status does not show the expected first boot.'
        }
    } else {
        Write-Warning 'Legacy Minimal manifest. No separate first-boot setup status was recorded.'
    }
    return $report
}

function Receive-Files([string[]] $Commands) {
    Push-Location -LiteralPath $stagingDir
    try {
        $Commands | sftp @sshOptions -b - $PiKvm | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Transfer interrupted. Resume with: $retry" }
    } finally {
        Pop-Location
    }
}

function Assert-PlainPath([string] $Path, [switch] $Folder) {
    $item = Get-Item -Force -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($item -and ($item.LinkType -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $item.PSIsContainer -ne $Folder.IsPresent)) {
        throw "Expected an ordinary local path. Inspect before retrying: $Path"
    }
}

function Confirm-Sidecars([string] $Directory, $Report) {
    $rawName = [IO.Path]::GetFileNameWithoutExtension($Report.archive)
    foreach ($entry in @(@($Report.archive, $Report.archive_sha256), @($rawName, $Report.raw_sha256))) {
        $sidecar = Join-Path $Directory ($entry[0] + '.sha256')
        if ((Get-Content -Raw -LiteralPath $sidecar).TrimEnd() -cne "$($entry[1])  $($entry[0])") {
            throw "Checksum file disagrees with build.json: $sidecar"
        }
    }
}

function Stop-BadArchive([string] $Archive) {
    if ([IO.Path]::GetDirectoryName($Archive) -ceq $stagingDir) {
        # A bad prefix cannot be repaired by reget. Preserve it outside the next download.
        $rejected = Join-Path $destinationDir ".rejected-$RunId-$([guid]::NewGuid()).img.gz"
        [IO.File]::Move($Archive, $rejected)
        throw "Archive verification failed. Suspect copy saved at $rejected. Start a fresh download with: $retry"
    }
    throw "Existing archive failed verification. Left untouched: $Archive"
}

function Confirm-Archive([string] $Directory, $Report) {
    $archive = Join-Path $Directory $Report.archive
    Write-Host "Checking compressed and uncompressed bytes for $($Report.archive)."
    if ((Get-Item -LiteralPath $archive).Length -ne $Report.archive_bytes -or
        (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -cne $Report.archive_sha256) {
        Stop-BadArchive $archive
    }

    # Verify the RAW sidecar without writing a second multi-gigabyte file.
    $stream = [IO.File]::OpenRead($archive)
    $gzip = [IO.Compression.GZipStream]::new($stream, [IO.Compression.CompressionMode]::Decompress)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $buffer = [byte[]]::new(1MB)
        $size = 0L
        while (($count = $gzip.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $size += $count
            if ($size -gt $Report.raw_bytes) { throw 'Decompressed image exceeds the declared RAW size.' }
            $null = $sha.TransformBlock($buffer, 0, $count, $buffer, 0)
        }
        $null = $sha.TransformFinalBlock($buffer, 0, 0)
        $rawHash = [BitConverter]::ToString($sha.Hash).Replace('-', '').ToLowerInvariant()
        if ($size -ne $Report.raw_bytes -or $rawHash -cne $Report.raw_sha256) {
            throw 'Decompressed image disagrees with the RAW size or SHA-256. No receipt sent. Inspect the PiKVM export.'
        }
    } finally {
        $sha.Dispose()
        $gzip.Dispose()
        $stream.Dispose()
    }
}

# Two calls from the same workstation must never append to the same partial archive.
$lockPath = Join-Path $destinationDir ".pickup-$RunId.lock"
try {
    $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::CreateNew,
                            [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
} catch [IO.IOException] {
    throw "Unable to lock the download. Check for another pickup before inspecting $lockPath. $_"
}
try {
    Assert-PlainPath $releaseDir -Folder
    if ([IO.Directory]::Exists($releaseDir)) {
        Assert-PlainPath (Join-Path $releaseDir 'build.json')
        $report = Read-Manifest $releaseDir
        $name = $report.archive
        $rawName = [IO.Path]::GetFileNameWithoutExtension($name)
        foreach ($file in @($name, "$name.sha256", "$rawName.sha256")) {
            Assert-PlainPath (Join-Path $releaseDir $file)
        }
        Confirm-Sidecars $releaseDir $report
        Confirm-Archive $releaseDir $report
    } else {
        if (-not $Build -and $state -eq 'downloaded') {
            throw "Run $RunId was already collected. Use the original local destination or copy its verified archive."
        }
        Assert-PlainPath $stagingDir -Folder
        $null = [IO.Directory]::CreateDirectory($stagingDir)
        Assert-PlainPath (Join-Path $stagingDir 'build.json')
        Receive-Files @("get $remoteRun/build.json build.json")
        $report = Read-Manifest $stagingDir
        $name = $report.archive
        $rawName = [IO.Path]::GetFileNameWithoutExtension($name)
        foreach ($item in (Get-ChildItem -LiteralPath $stagingDir -Force)) {
            if ($item.Name -cnotin @('build.json', $name, "$name.sha256", "$rawName.sha256")) {
                throw "Unexpected local file in download directory. Inspect before retrying: $($item.FullName)"
            }
            Assert-PlainPath $item.FullName
        }
        $partial = Join-Path $stagingDir $name
        $received = if ([IO.File]::Exists($partial)) { (Get-Item -LiteralPath $partial).Length } else { 0 }
        if ($received -gt $report.archive_bytes) { Stop-BadArchive $partial }
        $drive = (Get-Item -LiteralPath $stagingDir).PSDrive
        $remaining = [long]$report.archive_bytes - $received
        if ($null -ne $drive.Free -and $drive.Free -lt $remaining) {
            throw "Destination needs $remaining more bytes for the archive. Available: $($drive.Free)."
        }
        Receive-Files @("get $remoteRun/$name.sha256 $name.sha256", "get $remoteRun/$rawName.sha256 $rawName.sha256")
        Confirm-Sidecars $stagingDir $report
        if ($remaining -gt 0) {
            Write-Host "Downloading $name ($remaining bytes remaining) to $destinationDir"
            $action = if ($received -gt 0) { 'reget' } else { 'get' }
            Receive-Files @("$action $remoteRun/$name $name")
        }
        Confirm-Archive $stagingDir $report
        [IO.Directory]::Move($stagingDir, $releaseDir)
    }

    ssh @sshOptions $PiKvm "$controller ack $RunId $($report.archive_sha256)" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Local archive verified at $releaseDir. Retry the acknowledgement with: $retry" }
    $localArchive = Join-Path $releaseDir $report.archive
    Write-Host "Verified archive for manual signing: $localArchive"
    Write-Host "Archive SHA-256 $($report.archive_sha256)"
    Write-Host "RAW SHA-256 $($report.raw_sha256) ($($report.raw_bytes) of $($report.target_bytes) target bytes)"
    Get-Item -LiteralPath $localArchive
} finally {
    $lock.Dispose()
}
