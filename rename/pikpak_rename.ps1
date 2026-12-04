$ErrorActionPreference = "Stop"

Write-Host "====================================="
Write-Host "       PikPak Batch Rename"
Write-Host "====================================="

# 輸入雲端資料夾 ID
$FolderId = Read-Host "PikPak Folder ID"

if ([string]::IsNullOrWhiteSpace($FolderId)) {
    Write-Host "[ERROR] Folder ID is required" -ForegroundColor Red
    exit
}

# 輸入保留關鍵字
$Keyword = Read-Host "Keyword (e.g. SYKH)"

if ([string]::IsNullOrWhiteSpace($Keyword)) {
    Write-Host "[ERROR] Keyword is required" -ForegroundColor Red
    exit
}

# 支援的影片副檔名
$VideoExtensions = @(
    "mp4", "mkv", "avi", "mov", "wmv",
    "flv", "webm", "m4v", "ts", "mpeg",
    "mpg", "3gp"
)

Write-Host ""
Write-Host "[INFO] Reading PikPak files..."

# 讀取所有分頁
$AllFiles = @()
$seenPageTokens = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$PageToken = ""

do {
    $Args = @("ls", $FolderId, "--raw", "--limit", "100")

    if ($PageToken) {
        $Args += @("--token", $PageToken)
    }

    $Output = & pikpak @Args

    if ($LASTEXITCODE -ne 0) {
        throw "PikPak ls command failed"
    }

    $Json = ($Output -join "`n") | ConvertFrom-Json

    if ($Json.files) {
        $AllFiles += @($Json.files)
    }

    $PageToken = $Json.next_page_token

    if ($pageToken -and -not $seenPageTokens.Add([string]$pageToken)) { throw "PikPak repeated a paging token." }

} while ($PageToken)

# 建立原始檔名索引
$NameMap = @{}

foreach ($File in $AllFiles) {
    if ($File.kind -ne "drive#file") {
        continue
    }

    $NameMap[$File.name] = $File.id
}

# 篩選及產生重新命名清單
$RenameList = @()

foreach ($File in $AllFiles) {

    if ($File.kind -ne "drive#file") {
        continue
    }

    $Ext = ([string]$File.file_extension).TrimStart(".")

    $IsVideo = (
        $File.mime_type -like "video/*" -or
        $VideoExtensions -contains $Ext.ToLowerInvariant()
    )

    if (-not $IsVideo) {
        continue
    }

    $OldName = $File.name

    # 分離副檔名
    $BaseName = $OldName

    if ($Ext -and $OldName.EndsWith(
        ".$Ext",
        [StringComparison]::OrdinalIgnoreCase
    )) {
        $BaseName = $OldName.Substring(
            0, $OldName.Length - $Ext.Length - 1
        )
    }

    # 不區分大小寫搜尋關鍵字
    $Index = $BaseName.IndexOf(
        $Keyword,
        [StringComparison]::OrdinalIgnoreCase
    )

    if ($Index -lt 0) {
        continue
    }

    # 保留關鍵字及後續文字
    $NewBaseName = $BaseName.Substring($Index)

    $NewName = if ($Ext) {
        "$NewBaseName.$Ext"
    } else {
        $NewBaseName
    }

    if ($OldName -eq $NewName) {
        continue
    }

    $RenameList += [PSCustomObject]@{
        Id      = $File.id
        OldName = $OldName
        NewName = $NewName
    }
}

# 顯示預覽
Write-Host ""
Write-Host "====================================="
Write-Host "           Rename Preview"
Write-Host "====================================="

if ($RenameList.Count -eq 0) {
    Write-Host "No files need renaming."
    exit
}

$ValidList = @()
$TargetNames = @{}

foreach ($Item in $RenameList) {

    Write-Host ""
    Write-Host "[OLD] $($Item.OldName)"
    Write-Host "[NEW] $($Item.NewName)" -ForegroundColor Green

    # 檢查目標名稱是否已存在
    if ($NameMap.ContainsKey($Item.NewName)) {
        Write-Host "[CONFLICT] Target already exists" -ForegroundColor Red
        continue
    }

    if ($TargetNames.ContainsKey($Item.NewName)) {
        Write-Host "[CONFLICT] Duplicate target name" -ForegroundColor Red
        continue
    }

    $TargetNames[$Item.NewName] = $true
    $ValidList += $Item
}

Write-Host ""
Write-Host "====================================="
Write-Host "Matched: $($RenameList.Count)"
Write-Host "Ready:   $($ValidList.Count)"
Write-Host "====================================="

if ($ValidList.Count -eq 0) {
    Write-Host "Nothing to rename."
    exit
}

$Confirm = Read-Host "Execute cloud rename? (Y/N)"

if ($Confirm -notmatch '^(Y|YES)$') {
    Write-Host "Cancelled."
    exit
}

# 執行雲端改名
foreach ($Item in $ValidList) {

    Write-Host ""
    Write-Host "[RENAME] $($Item.OldName)"

    & pikpak rename $Item.Id $Item.NewName

    if ($LASTEXITCODE -eq 0) {
        Write-Host "[SUCCESS] $($Item.NewName)" -ForegroundColor Green
    } else {
        Write-Host "[FAILED] $($Item.OldName)" -ForegroundColor Red
    }
}

Write-Host ""
Write-Host "====================================="
Write-Host "         Rename Completed"
Write-Host "====================================="
