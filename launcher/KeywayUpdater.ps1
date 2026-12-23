param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$NoLaunch,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$Repo     = 'CBASS-lab/keyway-releases'
$Root     = (Resolve-Path $Root).Path
$GameDir  = Join-Path $Root 'game'
$NewDir   = Join-Path $Root 'game.new'
$OldDir   = Join-Path $Root 'game.old'
$WorkDir  = Join-Path $Root 'launcher'
$VerFile  = Join-Path $GameDir 'keyway-version.txt'
$ListFile = Join-Path $GameDir 'keyway-files.txt'
$Exe      = Join-Path $GameDir 'Keyway.exe'
$Headers  = @{ 'User-Agent' = 'KeywayLauncher'; 'Accept' = 'application/vnd.github+json' }

function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

function Get-LocalVersion {
    if (Test-Path $VerFile) { return (Get-Content $VerFile -Raw).Trim() }
    return ''
}

function Get-Latest {
    try { return Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $Headers -TimeoutSec 20 }
    catch { return $null }
}

function Save-Download([string]$Url, [string]$OutFile) {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path $curl) {
        & $curl -L --fail --retry 3 --progress-bar -A 'KeywayLauncher' -o $OutFile $Url
        if ($LASTEXITCODE -ne 0) { throw "Download failed (curl exit $LASTEXITCODE)" }
    } else {
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $OutFile -Headers @{ 'User-Agent' = 'KeywayLauncher' }
    }
}

function Test-Deep([string]$Name) { return $Name -match '\.(dll|exe)$' }

function Save-FileList([string]$Dir) {
    $root = $Dir.TrimEnd('\')
    $lines = Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Name -notlike 'keyway-*.txt' } | ForEach-Object {
        $name = $_.FullName.Substring($root.Length + 1)
        $hash = if (Test-Deep $name) { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } else { '-' }
        "$($_.Length)|$hash|$name"
    }
    [IO.File]::WriteAllLines((Join-Path $root 'keyway-files.txt'), [string[]]$lines)
}

function Get-BadFiles {
    if (-not (Test-Path -LiteralPath $ListFile)) { return @() }
    $bad = @()
    foreach ($line in [IO.File]::ReadAllLines($ListFile)) {
        $size, $hash, $name = $line.Split('|', 3)
        if (-not $name) { continue }
        $file = Get-Item -LiteralPath (Join-Path $GameDir $name) -Force -ErrorAction SilentlyContinue
        if (-not $file -or $file.Length -ne [long]$size) { $bad += $name; continue }
        if ($hash -ne '-') {
            try { $now = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash } catch { $now = '' }
            if ($now -ne $hash) { $bad += $name }
        }
    }
    return $bad
}

function Test-Unpacked([string]$Zip, [string]$Dir) {
    $z = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($e in $z.Entries) {
            if ($e.FullName.EndsWith('/')) { continue }
            $file = Get-Item -LiteralPath (Join-Path $Dir $e.FullName.Replace('/', '\')) -Force -ErrorAction SilentlyContinue
            if (-not $file -or $file.Length -ne $e.Length) { throw "Windows didn't keep this file: $($e.FullName). Your antivirus may have removed it. Check its history, allow Keyway, then run the launcher again." }
        }
    } finally { $z.Dispose() }
}

function Wait-GameClosed {
    while (Get-Process -Name 'Keyway' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($GameDir, [StringComparison]::OrdinalIgnoreCase) }) {
        Say 'Keyway is still running. Close the game, then press Enter to continue the update.' Yellow
        [void](Read-Host)
    }
}

function Install-Release($Release) {
    $tag = $Release.tag_name
    $asset = $Release.assets | Where-Object { $_.name -like 'Keyway-v*.zip' } | Select-Object -First 1
    if (-not $asset) { throw "Release $tag has no game download attached." }

    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $zip = Join-Path $WorkDir 'download.zip'
    if (Test-Path $zip) { Remove-Item $zip -Force }

    $mb = [math]::Round($asset.size / 1MB)
    Say "Downloading Keyway $tag ($mb MB)..." Cyan
    Save-Download $asset.browser_download_url $zip

    $len = (Get-Item $zip).Length
    if ($len -ne $asset.size) { throw "Download was incomplete ($len of $($asset.size) bytes). Run the launcher again." }
    if ($asset.digest -and $asset.digest -like 'sha256:*') {
        $want = $asset.digest.Substring(7).ToLowerInvariant()
        $got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($want -ne $got) { throw 'Download failed its checksum. Run the launcher again.' }
    }

    Say 'Unpacking...' Cyan
    if (Test-Path $NewDir) { Remove-Item $NewDir -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $NewDir)
    Test-Unpacked $zip $NewDir

    if (-not (Test-Path (Join-Path $NewDir 'Keyway.exe'))) {
        $inner = Get-ChildItem $NewDir -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'Keyway.exe') } | Select-Object -First 1
        if (-not $inner) { throw 'The download does not contain Keyway.exe.' }
        $tmp = "$NewDir.tmp"
        Move-Item $inner.FullName $tmp
        Remove-Item $NewDir -Recurse -Force
        Move-Item $tmp $NewDir
    }
    Set-Content -Path (Join-Path $NewDir 'keyway-version.txt') -Value $tag -Encoding ASCII
    Save-FileList $NewDir

    Wait-GameClosed
    if (Test-Path $OldDir) { Remove-Item $OldDir -Recurse -Force }
    if (Test-Path $GameDir) { Rename-Item $GameDir 'game.old' }
    try { Rename-Item $NewDir 'game' }
    catch { if (Test-Path $OldDir) { Rename-Item $OldDir 'game' }; throw }
    if (Test-Path $OldDir) { Remove-Item $OldDir -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item $zip -Force -ErrorAction SilentlyContinue

    Say "Keyway $tag installed." Green
    if ($Release.body) {
        Say ''
        Say "What's new in ${tag}:" Yellow
        ($Release.body -split "`r?`n") | ForEach-Object { Say "  $_" }
        Say ''
    }
}

try {
    Say '=== Keyway Launcher ===' Yellow
    $local = Get-LocalVersion
    $hasGame = Test-Path $Exe
    if ($hasGame -and $local) { Say "Installed: $local" }

    $broken = @()
    if ($hasGame) {
        Say 'Checking the game files...'
        $broken = @(Get-BadFiles)
        if ($broken.Count) {
            Say "$($broken.Count) game file(s) are missing or damaged:" Yellow
            $broken | Select-Object -First 5 | ForEach-Object { Say "  $_" Yellow }
        }
    }

    Say 'Checking for updates...'
    $latest = Get-Latest
    if (-not $latest) {
        if ($hasGame) {
            Say 'Could not reach GitHub, starting the version you have.' Yellow
            if ($broken.Count) { Say 'It may not work until the launcher can download those files again.' Yellow }
        }
        else { throw 'Could not reach GitHub to download Keyway. Check your internet connection and try again.' }
    } elseif ($Force -or -not $hasGame -or $broken.Count -or $latest.tag_name -ne $local) {
        if ($hasGame -and $latest.tag_name -eq $local) { Say "Downloading $local again to repair it." Green }
        elseif ($hasGame) { Say "Update available: $local -> $($latest.tag_name)" Green }
        Install-Release $latest
    } else {
        Say "You have the latest version ($local)." Green
    }

    if (-not $NoLaunch) {
        if (-not (Test-Path $Exe)) { throw 'Keyway.exe is missing. Run the launcher again to reinstall.' }
        Say 'Starting Keyway...' Cyan
        Start-Process -FilePath $Exe -WorkingDirectory $GameDir
    }
    exit 0
} catch {
    Say ''
    Say "Something went wrong: $($_.Exception.Message)" Red
    if (Test-Path $NewDir) { Remove-Item $NewDir -Recurse -Force -ErrorAction SilentlyContinue }
    exit 1
}
