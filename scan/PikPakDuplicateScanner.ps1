$ErrorActionPreference = "Stop"

function Get-PikPakFolderContents {
    param(
        [AllowEmptyString()]
        [string]$FolderId
    )

    $all = New-Object System.Collections.Generic.List[object]
    $seenPageTokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pageToken = ""

    do {
        if ([string]::IsNullOrWhiteSpace($FolderId)) {
            $cliArgs = @("ls", "--raw", "--limit", "100")
        } else {
            $cliArgs = @("ls", $FolderId, "--raw", "--limit", "100")
        }

        if (-not [string]::IsNullOrWhiteSpace($pageToken)) {
            $cliArgs += @("--token", $pageToken)
        }

        # Keep stdout (JSON) separate from stderr so diagnostics cannot corrupt JSON.
        $stdout = & pikpak @cliArgs
        $exitCode = $LASTEXITCODE

        if ($exitCode -ne 0) {
            throw "pikpak ls failed (exit code $exitCode) for folder ID '$FolderId'."
        }

        $jsonText = ($stdout | ForEach-Object { [string]$_ }) -join "`n"
        if ([string]::IsNullOrWhiteSpace($jsonText)) {
            throw "PikPak returned an empty response for folder ID '$FolderId'."
        }

        try {
            $data = $jsonText | ConvertFrom-Json
        } catch {
            throw "Could not parse PikPak JSON for folder ID '$FolderId'. Response may not be valid JSON. $($_.Exception.Message)"
        }

        if ($data.files) {
            foreach ($entry in $data.files) {
                [void]$all.Add($entry)
            }
        }

        $pageToken = [string]$data.next_page_token

        if ($pageToken -and -not $seenPageTokens.Add([string]$pageToken)) { throw "PikPak repeated a paging token." }
    } while (-not [string]::IsNullOrWhiteSpace($pageToken))

    return ,$all.ToArray()
}

function Format-ByteSize {
    param([object]$Value)
    [double]$bytes = 0
    if (-not [double]::TryParse([string]$Value, [ref]$bytes)) { return [string]$Value }
    if ($bytes -ge 1GB) { return ("{0:N2} GB" -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ("{0:N2} MB" -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ("{0:N2} KB" -f ($bytes / 1KB)) }
    return ("{0:N0} B" -f $bytes)
}

Write-Host "PikPak Duplicate Scanner" -ForegroundColor Cyan
Write-Host "Scope: ALL folders reachable from PikPak root"
Write-Host "Mode: filename duplicates + exact hash duplicates"
Write-Host "Safety: read-only scan; no cloud changes"
Write-Host ""

# Check CLI availability and login state indirectly with a root listing.
Write-Host "[1/4] Scanning folder tree..." -ForegroundColor Cyan

$folderQueue = New-Object System.Collections.Generic.Queue[object]
$folderQueue.Enqueue([PSCustomObject]@{ Id = ""; Path = "/" })

$visitedFolderIds = New-Object 'System.Collections.Generic.HashSet[string]'
$allFiles = New-Object System.Collections.Generic.List[object]
$scanErrors = New-Object System.Collections.Generic.List[string]
$folderCount = 0
$fileCount = 0

while ($folderQueue.Count -gt 0) {
    $current = $folderQueue.Dequeue()

    if (-not [string]::IsNullOrWhiteSpace($current.Id)) {
        if (-not $visitedFolderIds.Add([string]$current.Id)) {
            continue
        }
    }

    try {
        $contents = Get-PikPakFolderContents -FolderId ([string]$current.Id)
        $folderCount++
        Write-Progress -Activity "Scanning PikPak folders" `
            -Status ("Folders scanned: {0} | Files found: {1}" -f $folderCount, $fileCount) `
            -PercentComplete 0

        foreach ($item in $contents) {
            if ($item.trashed -eq $true) { continue }

            if ($item.kind -eq "drive#folder") {
                $folderName = [string]$item.name
                $childPath = if ($current.Path -eq "/") { "/$folderName" } else { "$($current.Path)/$folderName" }
                if (-not [string]::IsNullOrWhiteSpace([string]$item.id)) {
                    $folderQueue.Enqueue([PSCustomObject]@{
                        Id = [string]$item.id
                        Path = $childPath
                    })
                }
            }
            elseif ($item.kind -eq "drive#file") {
                $fileName = [string]$item.name
                $filePath = if ($current.Path -eq "/") { "/$fileName" } else { "$($current.Path)/$fileName" }

                [void]$allFiles.Add([PSCustomObject]@{
                    Id = [string]$item.id
                    Name = $fileName
                    Path = $filePath
                    ParentId = [string]$item.parent_id
                    Size = [string]$item.size
                    Hash = [string]$item.hash
                    MimeType = [string]$item.mime_type
                    Extension = [string]$item.file_extension
                })
                $fileCount++
            }
        }
    }
    catch {
        $message = "Folder ID '$($current.Id)' at '$($current.Path)': $($_.Exception.Message)"
        [void]$scanErrors.Add($message)
        Write-Host "[SCAN ERROR] $message" -ForegroundColor Yellow
    }
}

Write-Progress -Activity "Scanning PikPak folders" -Completed

if ($scanErrors.Count -gt 0) {
    Write-Host ""
    Write-Host "WARNING: Some folders could not be scanned. Results may be incomplete." -ForegroundColor Yellow
}

Write-Host ""
Write-Host "[2/4] Finding duplicate groups..." -ForegroundColor Cyan

# Filename duplicate groups: case-insensitive name match, regardless of content.
$nameGroups = @(
    $allFiles |
    Where-Object { -not [string]::IsNullOrWhiteSpace($_.Name) } |
    Group-Object -Property { $_.Name.ToLowerInvariant() } |
    Where-Object { $_.Count -gt 1 }
)

# Hash duplicate groups: only compare non-empty hashes.
$hashGroups = @(
    $allFiles |
    Where-Object { -not [string]::IsNullOrWhiteSpace($_.Hash) } |
    Group-Object -Property { $_.Hash.ToLowerInvariant() } |
    Where-Object { $_.Count -gt 1 }
)

# Build a single CSV with explicit group types; files may appear in both types.
$reportRows = New-Object System.Collections.Generic.List[object]
$nameDuplicateFileCount = 0
$nameDuplicateBytes = [double]0
$hashDuplicateFileCount = 0
$hashDuplicateBytes = [double]0

foreach ($group in $nameGroups) {
    foreach ($file in $group.Group) {
        [double]$sizeBytes = 0
        [void][double]::TryParse([string]$file.Size, [ref]$sizeBytes)
        $nameDuplicateBytes += $sizeBytes
        $nameDuplicateFileCount++

        [void]$reportRows.Add([PSCustomObject]@{
            DuplicateType = "Same filename"
            GroupKey = $group.Name
            FileName = $file.Name
            SizeBytes = $file.Size
            SizeReadable = (Format-ByteSize $file.Size)
            Hash = $file.Hash
            Path = $file.Path
            FileId = $file.Id
            ParentFolderId = $file.ParentId
        })
    }
}

foreach ($group in $hashGroups) {
    foreach ($file in $group.Group) {
        [double]$sizeBytes = 0
        [void][double]::TryParse([string]$file.Size, [ref]$sizeBytes)
        $hashDuplicateBytes += $sizeBytes
        $hashDuplicateFileCount++

        [void]$reportRows.Add([PSCustomObject]@{
            DuplicateType = "Same hash"
            GroupKey = $group.Name
            FileName = $file.Name
            SizeBytes = $file.Size
            SizeReadable = (Format-ByteSize $file.Size)
            Hash = $file.Hash
            Path = $file.Path
            FileId = $file.Id
            ParentFolderId = $file.ParentId
        })
    }
}

Write-Host ""
Write-Host "[3/4] Scan summary" -ForegroundColor Cyan
Write-Host "-------------------------------------"
Write-Host ("Folders scanned:                 {0}" -f $folderCount)
Write-Host ("Files scanned:                   {0}" -f $allFiles.Count)
Write-Host ("Same-filename duplicate groups:  {0}" -f $nameGroups.Count)
Write-Host ("Files in same-name groups:       {0}" -f $nameDuplicateFileCount)
Write-Host ("Same-hash duplicate groups:      {0}" -f $hashGroups.Count)
Write-Host ("Files in same-hash groups:       {0}" -f $hashDuplicateFileCount)
Write-Host "-------------------------------------"

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$csvPath = Join-Path $PSScriptRoot "PikPak_Duplicate_Report_$timestamp.csv"
$errorPath = Join-Path $PSScriptRoot "PikPak_Scan_Errors_$timestamp.txt"

if ($reportRows.Count -gt 0) {
    $reportRows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
    Write-Host "CSV report saved: $csvPath" -ForegroundColor Green
} else {
    Write-Host "No duplicate groups found." -ForegroundColor Green
}

if ($scanErrors.Count -gt 0) {
    $scanErrors | Set-Content -Path $errorPath -Encoding UTF8
    Write-Host "Scan error log saved: $errorPath" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "[4/4] Completed" -ForegroundColor Cyan
Write-Host "This version is read-only. No files were changed or deleted."
Write-Host ""
Write-Host "Note: Hash matching is only possible when PikPak returns a non-empty hash field."
Write-Host "Filename matching ignores letter case."
