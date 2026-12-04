param([string]$ReportPath)
$ErrorActionPreference = 'Stop'
if (-not $ReportPath) { $ReportPath = Read-Host 'Full path to the scanner CSV' }
if ([string]::IsNullOrWhiteSpace($ReportPath)) { throw 'Please provide a report path.' }
$ReportPath = $ReportPath.Trim().Trim('"')
$records = @(Import-Csv -LiteralPath $ReportPath -Encoding UTF8)
if (-not $records.Count) { throw 'The CSV has no data rows.' }
foreach ($col in @('DuplicateType','FileId','FileName','Hash','SizeBytes','Path','ParentFolderId')) {
    if ($null -eq $records[0].PSObject.Properties[$col]) { throw "Missing scanner CSV column: $col" }
}
$rows = @($records | Where-Object { $_.DuplicateType -eq 'Same hash' -and $_.Hash.Trim() })
$seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$planned = @(foreach ($group in ($rows | Group-Object -Property { $_.Hash.Trim().ToLowerInvariant() })) {
    $items = @($group.Group)
    [long]$bytes = 0
    if ($items.Count -lt 2 -or -not [long]::TryParse([string]$items[0].SizeBytes,[ref]$bytes) -or $bytes -lt 0) { continue }
    $invalid = $false
    $groupIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($item in $items) {
        [long]$actual = 0
        if (-not $item.FileId -or -not $item.Path -or -not $item.FileName -or
            -not [long]::TryParse([string]$item.SizeBytes,[ref]$actual) -or $actual -ne $bytes -or
            $seen.Contains([string]$item.FileId) -or -not $groupIds.Add([string]$item.FileId)) {
            $invalid = $true
            break
        }
    }
    if ($invalid) { Write-Warning 'Skipped a group with ambiguous IDs, metadata, or sizes.'; continue }
    for ($i = 0; $i -lt $items.Count; $i++) {
        $item = $items[$i]
        [void]$seen.Add([string]$item.FileId)
        [PSCustomObject]@{
            Action = if ($i -eq 0) { 'KEEP' } else { 'REVIEW' }
            FileName = $item.FileName
            Path = $item.Path
            SizeBytes = $bytes
            Hash = $group.Name
            FileId = $item.FileId
            ParentFolderId = $item.ParentFolderId
        }
    }
})
if (-not $planned.Count) { Write-Host 'No groups qualified for a preview.'; exit 0 }
$out = Join-Path $PSScriptRoot ('Duplicate_Preview_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '.csv')
$planned | Export-Csv -LiteralPath $out -Encoding UTF8 -NoTypeInformation -NoClobber
Write-Host "Preview saved: $out"
Write-Host 'No cloud files were changed.'
