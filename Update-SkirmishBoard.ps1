<#
.SYNOPSIS
    Auto-updater for SkirmishBoard (World of Warcraft addon).

.DESCRIPTION
    Checks GitHub Releases (propst-design/SkirmishBoard) for a newer version of
    SkirmishBoard, verifies the download, and updates the addon folder in place.
    SavedVariables live in WTF\Account\...\SavedVariables\ and are never touched.

.PARAMETER Auto
    Run silently (for Windows sign-in startup). Logs updates/errors to updater.log.
.PARAMETER Check
    Only check whether a newer version is available; do not download or install.
.PARAMETER Force
    Download and reinstall the latest release even if already up to date.
.PARAMETER EnableAuto
    Add a Windows Startup shortcut to check for updates automatically on sign-in.
.PARAMETER DisableAuto
    Remove the Windows Startup shortcut.
.PARAMETER AddonPath
    Optional path to the SkirmishBoard addon directory (auto-detected by default).
#>
[CmdletBinding()]
param(
    [switch]$Auto,
    [switch]$Check,
    [switch]$Force,
    [switch]$EnableAuto,
    [switch]$DisableAuto,
    [string]$AddonPath
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo         = "propst-design/SkirmishBoard"
$ApiUrl       = "https://api.github.com/repos/$Repo/releases/latest"
$ShortcutName = "SkirmishBoard Auto-Update.lnk"
$Headers      = @{
    "User-Agent" = "SkirmishBoard-Updater"
    "Accept"     = "application/vnd.github+json"
}

function Write-Info($msg, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    if (-not $Auto) { Write-Host $msg -ForegroundColor $Color }
}

function Write-Log($addonDir, $msg) {
    try {
        $logPath = Join-Path $addonDir "updater.log"
        $stamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        $lines = @()
        if (Test-Path $logPath) {
            $lines = @(Get-Content -Path $logPath -ErrorAction SilentlyContinue)
        }
        $lines += "[$stamp] $msg"
        if ($lines.Count -gt 50) {
            $lines = $lines[($lines.Count - 50)..($lines.Count - 1)]
        }
        Set-Content -Path $logPath -Value $lines -Encoding UTF8
    } catch { }
}

function Resolve-AddonDir {
    if ($AddonPath) {
        if (Test-Path (Join-Path $AddonPath "SkirmishBoard.toc")) {
            return (Resolve-Path $AddonPath).Path
        }
        throw "SkirmishBoard.toc not found in '$AddonPath'."
    }
    $here = $PSScriptRoot
    if (Test-Path (Join-Path $here "SkirmishBoard.toc")) {
        return $here
    }
    $sub = Join-Path $here "SkirmishBoard"
    if (Test-Path (Join-Path $sub "SkirmishBoard.toc")) {
        return $sub
    }
    throw "Could not find SkirmishBoard.toc. Place this script inside Interface\AddOns\SkirmishBoard\ (or Interface\AddOns\)."
}

function Get-TocInfo($tocPath) {
    $raw = Get-Content -Path $tocPath -Raw -Encoding UTF8
    $ver = $null
    if ($raw -match "(?m)^##\s*Version:\s*v?(\S+)") {
        $ver = $Matches[1].Trim()
    }
    $files = @()
    foreach ($line in ($raw -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -and -not $t.StartsWith("#")) {
            $files += ($t -replace "\\", "/")
        }
    }
    return @{ Version = $ver; Files = $files }
}

function Compare-SemVer($localVer, $remoteVer) {
    try {
        $a = [version]($localVer -replace "^v", "")
        $b = [version]($remoteVer -replace "^v", "")
        return $a.CompareTo($b)
    } catch {
        return [string]::Compare($localVer, $remoteVer, $true)
    }
}

function Get-StartupShortcutPath {
    $startupDir = [Environment]::GetFolderPath("Startup")
    return Join-Path $startupDir $ShortcutName
}

function Test-AutoUpdateEnabled {
    return (Test-Path (Get-StartupShortcutPath))
}

function Set-AutoUpdateEnabled([bool]$Enable, $addonDir) {
    $lnkPath = Get-StartupShortcutPath
    if ($Enable) {
        $scriptPath = Join-Path $addonDir "Update-SkirmishBoard.ps1"
        $shell = New-Object -ComObject WScript.Shell
        $sc = $shell.CreateShortcut($lnkPath)
        $sc.TargetPath = "powershell.exe"
        $sc.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptPath`" -Auto"
        $sc.WorkingDirectory = $addonDir
        $sc.WindowStyle = 7
        $sc.Description = "Automatically checks for SkirmishBoard WoW addon updates on sign-in"
        $sc.Save()
        Write-Info "Auto-update on Windows sign-in: ENABLED" ([ConsoleColor]::Green)
        Write-Info "  Shortcut: $lnkPath" ([ConsoleColor]::DarkGray)
        Write-Log $addonDir "Enabled auto-update on sign-in."
    } else {
        if (Test-Path $lnkPath) {
            Remove-Item -Path $lnkPath -Force
        }
        Write-Info "Auto-update on Windows sign-in: DISABLED" ([ConsoleColor]::Yellow)
        Write-Log $addonDir "Disabled auto-update on sign-in."
    }
}

function Invoke-Update($addonDir) {
    # Guard against accidentally overwriting a local git working copy
    if (-not $Force -and (Test-Path (Join-Path $addonDir ".git"))) {
        Write-Info "Git working copy detected in '$addonDir'." ([ConsoleColor]::Yellow)
        Write-Info "Skipping update to avoid overwriting local repo changes (use 'git pull' or pass -Force)." ([ConsoleColor]::Yellow)
        return
    }

    $tocPath = Join-Path $addonDir "SkirmishBoard.toc"
    $localInfo = Get-TocInfo $tocPath
    $localVer = if ($localInfo.Version) { $localInfo.Version } else { "0.0.0" }

    Write-Info ""
    Write-Info "=== SkirmishBoard Updater ===" ([ConsoleColor]::Yellow)
    Write-Info "Addon folder:      $addonDir" ([ConsoleColor]::DarkGray)
    Write-Info "Installed version: v$localVer" ([ConsoleColor]::White)
    Write-Info "Checking GitHub Releases ($Repo)..." ([ConsoleColor]::DarkGray)

    $release = Invoke-RestMethod -Uri $ApiUrl -Headers $Headers -TimeoutSec 20
    $remoteTag = [string]$release.tag_name
    $remoteVer = $remoteTag -replace "^v", ""
    if (-not $remoteVer) {
        throw "Could not read release version from GitHub API."
    }

    Write-Info "Latest release:    v$remoteVer" ([ConsoleColor]::White)

    $cmp = Compare-SemVer $localVer $remoteVer
    if ($cmp -ge 0 -and -not $Force) {
        Write-Info ""
        Write-Info "SkirmishBoard is already up to date (v$localVer)." ([ConsoleColor]::Green)
        return
    }

    if ($Check) {
        Write-Info ""
        Write-Info "Update available: v$localVer -> v$remoteVer" ([ConsoleColor]::Cyan)
        Write-Info "Run Update-SkirmishBoard.cmd to install it." ([ConsoleColor]::White)
        return
    }

    $asset = $release.assets | Where-Object { $_.name -like "*.zip" } | Select-Object -First 1
    if (-not $asset -or -not $asset.browser_download_url) {
        throw "Release $remoteTag does not have a .zip asset attached yet. Try again in a minute."
    }

    $tempRoot = Join-Path $env:TEMP ("SkirmishBoard-update-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    try {
        $zipPath = Join-Path $tempRoot $asset.name
        Write-Info ""
        Write-Info "Downloading $($asset.name)..." ([ConsoleColor]::Cyan)
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -Headers $Headers -UseBasicParsing -TimeoutSec 60

        # Verify SHA-256 digest when provided by GitHub Releases API (pure .NET, no module deps)
        if ($asset.digest -and $asset.digest -match "^sha256:([0-9a-fA-F]{64})$") {
            $expectedHash = $Matches[1].ToLowerInvariant()
            $sha256 = [System.Security.Cryptography.SHA256]::Create()
            $stream = [System.IO.File]::OpenRead($zipPath)
            try {
                $hashBytes = $sha256.ComputeHash($stream)
            } finally {
                $stream.Dispose()
                $sha256.Dispose()
            }
            $actualHash = ([BitConverter]::ToString($hashBytes) -replace "-", "").ToLowerInvariant()
            if ($actualHash -ne $expectedHash) {
                throw "Download checksum mismatch (expected $expectedHash, got $actualHash). Aborting."
            }
        }

        $extractDir = Join-Path $tempRoot "extracted"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)

        $sourceDir = Join-Path $extractDir "SkirmishBoard"
        if (-not (Test-Path (Join-Path $sourceDir "SkirmishBoard.toc"))) {
            if (Test-Path (Join-Path $extractDir "SkirmishBoard.toc")) {
                $sourceDir = $extractDir
            } else {
                throw "Downloaded archive does not contain SkirmishBoard.toc. Aborting."
            }
        }

        $newInfo = Get-TocInfo (Join-Path $sourceDir "SkirmishBoard.toc")

        # Sync extracted files into the addon folder without holding a lock on it
        Push-Location $env:TEMP
        try {
            $newFiles = @{}
            Get-ChildItem -Path $sourceDir -Recurse -File | ForEach-Object {
                $rel = $_.FullName.Substring($sourceDir.Length).TrimStart("\", "/")
                $newFiles[$rel.ToLowerInvariant()] = $true
                $dest = Join-Path $addonDir $rel
                $destParent = Split-Path -Path $dest -Parent
                if (-not (Test-Path $destParent)) {
                    New-Item -ItemType Directory -Path $destParent -Force | Out-Null
                }
                Copy-Item -Path $_.FullName -Destination $dest -Force
            }

            # Remove stale addon code/docs that no longer exist in the new release (keep updater.log)
            Get-ChildItem -Path $addonDir -Recurse -File | ForEach-Object {
                $rel = $_.FullName.Substring($addonDir.Length).TrimStart("\", "/")
                $key = $rel.ToLowerInvariant()
                if ($key -eq "updater.log") { return }
                if (-not $newFiles.ContainsKey($key) -and $key -match "\.(lua|xml|toc|md|txt)$") {
                    Remove-Item -Path $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
        } finally {
            Pop-Location
        }

        Write-Log $addonDir "Updated SkirmishBoard: v$localVer -> v$remoteVer"
        Write-Info ""
        Write-Info "Updated SkirmishBoard: v$localVer -> v$remoteVer" ([ConsoleColor]::Green)

        # Show brief release notes if available
        if ($release.body -and -not $Auto) {
            $noteLines = @($release.body -split "`r?`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 8)
            if ($noteLines.Count -gt 0) {
                Write-Info ""
                Write-Info "What's new:" ([ConsoleColor]::Yellow)
                foreach ($nl in $noteLines) {
                    Write-Info "  $nl" ([ConsoleColor]::Gray)
                }
            }
        }

        # Advise whether /reload or full restart is needed if WoW is running
        $wowRunning = @(Get-Process -Name "Wow*","WoW*" -ErrorAction SilentlyContinue).Count -gt 0
        if ($wowRunning) {
            $oldSet = @{}
            foreach ($f in $localInfo.Files) { $oldSet[$f.ToLowerInvariant()] = $true }
            $addedFiles = @($newInfo.Files | Where-Object { -not $oldSet.ContainsKey($_.ToLowerInvariant()) })
            Write-Info ""
            if ($addedFiles.Count -gt 0) {
                Write-Info "WoW is running and new addon files were added - restart WoW to finish updating." ([ConsoleColor]::Yellow)
            } else {
                Write-Info "WoW is running - type /reload in game to apply the update." ([ConsoleColor]::Cyan)
            }
        }
    } finally {
        if (Test-Path $tempRoot) {
            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

$exitCode = 0
$addonDir = $null
try {
    $addonDir = Resolve-AddonDir

    if ($EnableAuto) {
        Set-AutoUpdateEnabled $true $addonDir
    } elseif ($DisableAuto) {
        Set-AutoUpdateEnabled $false $addonDir
    } else {
        Invoke-Update $addonDir
    }

    if (-not $Auto -and -not $Check -and -not $EnableAuto -and -not $DisableAuto) {
        $enabled = Test-AutoUpdateEnabled
        $stateText = if ($enabled) { "ON" } else { "OFF" }
        $actionText = if ($enabled) { "disable" } else { "enable" }
        Write-Info ""
        Write-Info ("Auto-update on Windows sign-in: " + $stateText) ([ConsoleColor]::DarkGray)
        $choice = Read-Host "Press [A] to $actionText auto-update on sign-in, or Enter to close"
        if ($choice -match "^[aA]$") {
            Set-AutoUpdateEnabled (-not $enabled) $addonDir
            Write-Host ""
            Read-Host "Press Enter to close" | Out-Null
        }
    }
} catch {
    $exitCode = 1
    $errMsg = $_.Exception.Message
    if ($addonDir) { Write-Log $addonDir "Update failed: $errMsg" }
    Write-Info ""
    Write-Info "Update failed: $errMsg" ([ConsoleColor]::Red)
    if (-not $Auto -and -not $Check) {
        Write-Host ""
        Read-Host "Press Enter to close" | Out-Null
    }
}

exit $exitCode
