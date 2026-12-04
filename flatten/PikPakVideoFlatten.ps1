$ErrorActionPreference = "Stop"

function Invoke-PikPak {
    param([string[]]$CliArgs)
    $output = & pikpak @CliArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "PikPak command failed: pikpak $($CliArgs -join ' ')`n$output"
    }
    return $output
}

function Get-FolderContents {
    param([string]$FolderId)

    $all = @()
    $seenPageTokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pageToken = ""
    do {
        $cliArgs = @("ls", $FolderId, "--raw", "--limit", "100")
        if ($pageToken) { $cliArgs += @("--token", $pageToken) }

        $output = Invoke-PikPak -CliArgs $cliArgs
        $jsonText = ($output | ForEach-Object { "$_" }) -join "`n"
        $data = $jsonText | ConvertFrom-Json

        if ($data.files) { $all += @($data.files) }
        $pageToken = [string]$data.next_page_token
        if ($pageToken -and -not $seenPageTokens.Add([string]$pageToken)) { throw "PikPak repeated a paging token." }
    } while (-not [string]::IsNullOrWhiteSpace($pageToken))

    return ,$all
}

function Test-VideoFile {
    param($File)

    $extensions = @(
        "mp4", "mkv", "avi", "mov", "wmv", "flv",
        "webm", "m4v", "ts", "mpeg", "mpg", "3gp",
        "m2ts", "mts", "vob", "ogv", "hevc"
    )

    $ext = ([string]$File.file_extension).TrimStart(".").ToLowerInvariant()
    if ($ext -and $extensions -contains $ext) { return $true }
    if ([string]$File.mime_type -like "video/*") { return $true }

    # fallback: filename extension when metadata is missing
    $nameExt = [IO.Path]::GetExtension([string]$File.name).TrimStart(".").ToLowerInvariant()
    return ($nameExt -and $extensions -contains $nameExt)
}

Write-Host "This tool only scans the folder ID you enter." -ForegroundColor Cyan
$TargetFolderId = Read-Host "PikPak target folder ID"
if ([string]::IsNullOrWhiteSpace($TargetFolderId)) {
    Write-Host "Folder ID is required." -ForegroundColor Red
    exit
}

Write-Host "`nScanning the selected folder and its subfolders..." -ForegroundColor Cyan

# Scan only the user-selected root; recursively inspect descendants.
$folderQueue = @([PSCustomObject]@{Id=$TargetFolderId; Depth=0})
$visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$folders = @()
$videos = @()
$scanErrors = @()

while ($folderQueue.Count -gt 0) {
    $current = $folderQueue[0]
    if ($folderQueue.Count -gt 1) { $folderQueue = @($folderQueue[1..($folderQueue.Count-1)]) } else { $folderQueue = @() }

    if (-not $visited.Add([string]$current.Id)) { continue }
    try {
        $contents = Get-FolderContents -FolderId $current.Id
    } catch {
        $scanErrors += "Folder $($current.Id): $($_.Exception.Message)"
        continue
    }

    foreach ($item in $contents) {
        if ($item.kind -eq "drive#folder") {
            if ($item.id -cne $TargetFolderId) {
                $folders += [PSCustomObject]@{Id=[string]$item.id; Name=[string]$item.name; Depth=($current.Depth+1)}
            }
            $folderQueue += [PSCustomObject]@{Id=[string]$item.id; Depth=($current.Depth+1)}
        } elseif ($item.kind -eq "drive#file" -and (Test-VideoFile $item)) {
            if ([string]$item.parent_id -cne $TargetFolderId) {
                $videos += [PSCustomObject]@{
                    Id=[string]$item.id
                    Name=[string]$item.name
                    ParentId=[string]$item.parent_id
                }
            }
        }
    }
}

if ($scanErrors.Count -gt 0) {
    Write-Host "`nSome folders could not be scanned. To avoid unsafe cleanup, folder deletion will be disabled." -ForegroundColor Yellow
    $scanErrors | ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
    $allowFolderCleanup = $false
} else {
    $allowFolderCleanup = $true
}

# Read names already in the target root and detect collisions, conservatively.
try {
    $rootContents = Get-FolderContents -FolderId $TargetFolderId
} catch {
    Write-Host "Could not re-read target folder. Aborting." -ForegroundColor Red
    exit
}

$rootNames = @{}
foreach ($item in $rootContents) {
    if ($item.kind -eq "drive#file") {
        $rootNames[[string]$item.name] = $true
    }
}

$ready = @()
$seenTargets = @{}
$skipped = @()

Write-Host "`n========== Preview ==========" -ForegroundColor Cyan
foreach ($video in $videos) {
    Write-Host "`n[MOVE] $($video.Name)"
    if ($rootNames.ContainsKey($video.Name)) {
        Write-Host "[SKIP] A file with this name already exists in the target folder." -ForegroundColor Yellow
        $skipped += $video
        continue
    }
    if ($seenTargets.ContainsKey($video.Name)) {
        Write-Host "[SKIP] Duplicate target filename in scan." -ForegroundColor Yellow
        $skipped += $video
        continue
    }
    $seenTargets[$video.Name] = $true
    $ready += $video
}

Write-Host "`nVideos found to move: $($videos.Count)"
Write-Host "Ready to move:        $($ready.Count)"
Write-Host "Skipped:              $($skipped.Count)"
Write-Host "Subfolders scanned:   $($folders.Count)"

if ($ready.Count -eq 0) {
    Write-Host "`nNo videos need to be moved." -ForegroundColor Green
    exit
}

$confirm = Read-Host "`nMove these videos into the selected folder root? (Y/N)"
if ($confirm -notmatch '^(Y|YES)$') {
    Write-Host "Cancelled."
    exit
}

$movedIds = @()
$failedMoves = @()

foreach ($video in $ready) {
    Write-Host "`nMoving: $($video.Name)"
    # pikpak mv takes file/folder ID and destination folder ID
    $moveOutput = & pikpak mv $video.Id $TargetFolderId 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[SUCCESS] $($video.Name)" -ForegroundColor Green
        $movedIds += $video.Id
    } else {
        Write-Host "[FAILED] $($video.Name)" -ForegroundColor Red
        $moveOutput | ForEach-Object { Write-Host $_ }
        $failedMoves += $video
    }
}

# Only attempt empty-folder cleanup if the scan was complete and user explicitly confirms.
if ($allowFolderCleanup -and $folders.Count -gt 0) {
    Write-Host "`nVideos moved. Empty-folder cleanup preview..." -ForegroundColor Cyan

    # deepest-first, then recheck contents before removal
    $deepestFirst = @($folders | Sort-Object Depth -Descending)
    $emptyCandidates = @()

    foreach ($folder in $deepestFirst) {
        try {
            $contents = Get-FolderContents -FolderId $folder.Id
            if ($contents.Count -eq 0) {
                $emptyCandidates += $folder
            }
        } catch {
            Write-Host "[KEEP] Unable to verify folder $($folder.Name)" -ForegroundColor Yellow
        }
    }

    Write-Host "Verified empty folders: $($emptyCandidates.Count)"
    if ($emptyCandidates.Count -gt 0) {
        $deleteConfirm = Read-Host "Delete only these verified empty subfolders? (Y/N)"
        if ($deleteConfirm -match '^(Y|YES)$') {
            foreach ($folder in $emptyCandidates) {
                try {
                    # Re-check immediately before removal.
                    $latest = Get-FolderContents -FolderId $folder.Id
                    if ($latest.Count -eq 0) {
                        $rmOutput = & pikpak rm $folder.Id 2>&1
                        if ($LASTEXITCODE -eq 0) {
                            Write-Host "[REMOVED EMPTY FOLDER] $($folder.Name)" -ForegroundColor Green
                        } else {
                            Write-Host "[FAILED TO REMOVE] $($folder.Name)" -ForegroundColor Yellow
                            $rmOutput | ForEach-Object { Write-Host $_ }
                        }
                    } else {
                        Write-Host "[KEEP] Folder is no longer empty: $($folder.Name)" -ForegroundColor Yellow
                    }
                } catch {
                    Write-Host "[KEEP] Could not verify/remove $($folder.Name): $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
        } else {
            Write-Host "Empty folders left in place."
        }
    }
} elseif ($folders.Count -gt 0) {
    Write-Host "Folder cleanup disabled because scan was incomplete." -ForegroundColor Yellow
}

# Write a local CSV audit log
$logPath = Join-Path $PSScriptRoot ("VideoFlatten_Log_{0}.csv" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
$logRows = @()
foreach ($video in $ready) {
    $status = if ($movedIds -ccontains $video.Id) { "Moved" } else { "Failed" }
    $logRows += [PSCustomObject]@{Time=(Get-Date); File=$video.Name; FileId=$video.Id; SourceFolderId=$video.ParentId; TargetFolderId=$TargetFolderId; Status=$status}
}
foreach ($video in $skipped) {
    $logRows += [PSCustomObject]@{Time=(Get-Date); File=$video.Name; FileId=$video.Id; SourceFolderId=$video.ParentId; TargetFolderId=$TargetFolderId; Status="Skipped"}
}
if ($logRows.Count -gt 0) {
    $logRows | Export-Csv -Path $logPath -NoTypeInformation -Encoding UTF8
    Write-Host "`nLog saved: $logPath" -ForegroundColor Cyan
}

Write-Host "`n====================================="
Write-Host "          Operation Completed"
Write-Host "====================================="
Write-Host "Moved:  $($movedIds.Count)"
Write-Host "Failed: $($failedMoves.Count)"
Write-Host "Skipped: $($skipped.Count)"
