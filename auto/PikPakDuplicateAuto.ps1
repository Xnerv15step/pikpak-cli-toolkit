$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
function Read-Folder([string]$id) {
 $token = ''; $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal); $items = @()
 do {
  $cli = @('ls'); if ($id) { $cli += $id }; $cli += @('--raw','--limit','100'); if ($token) { $cli += @('--token',$token) }
  $out = & pikpak @cli; if ($LASTEXITCODE -ne 0) { throw 'Listing failed' }
  $data = ($out -join "`n") | ConvertFrom-Json
  if ($null -eq $data -or $null -eq $data.PSObject.Properties['files'] -or $null -eq $data.PSObject.Properties['next_page_token']) { throw 'Invalid listing' }
  $items += @($data.files | Where-Object { $_ })
  $token = [string]$data.next_page_token
  if ($token) { if (-not $seen.Add($token)) { throw 'Repeated page token' } }
 } while ($token)
 return $items
}
function Test-Row($r, $items) {
 $match = @($items | Where-Object { $_.id -ceq $r.FileId -and $_.kind -eq 'drive#file' -and $_.trashed -eq $false -and $_.hash -eq $r.Hash -and [string]$_.size -eq $r.SizeBytes -and $_.name -ceq $r.FileName -and [string]$_.parent_id -ceq [string]$r.ParentFolderId })
 return ($match.Count -eq 1)
}

$queue = New-Object 'System.Collections.Generic.Queue[object]'
$ids = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
$files = New-Object 'System.Collections.Generic.List[object]'
$queue.Enqueue([pscustomobject]@{Id='';Path=''})
$folders=0
while ($queue.Count -gt 0) {
 $f=$queue.Dequeue()
 $items=@(Read-Folder $f.Id)
 $folders++
 foreach ($i in $items) {
  if ($null -eq $i.PSObject.Properties['trashed']) { throw 'Missing trash status; no changes made' }
  if ($i.trashed -eq $true) { continue }
  if ($i.id -cnotmatch '^[A-Za-z0-9_-]+$' -or [string]$i.parent_id -cne $f.Id) { throw 'Invalid listing metadata; no changes made' }
  if (-not $ids.Add([string]$i.id)) { throw 'Repeated ID; no changes made' }
  $path=$f.Path+'/'+$i.name
  if ($i.kind -eq 'drive#folder') { $queue.Enqueue([pscustomobject]@{Id=[string]$i.id;Path=$path}) }
  elseif ($i.kind -eq 'drive#file') {
   $files.Add([pscustomobject]@{FileId=[string]$i.id;ParentFolderId=$f.Id;FileName=[string]$i.name;Path=$path;Hash=[string]$i.hash;SizeBytes=[string]$i.size})
  } else { throw 'Unknown item type; no changes made' }
 }
 Write-Host "Folders: $folders | Files: $($files.Count) | Pending folders: $($queue.Count)"
}
$nameGroups=@($files | Where-Object { -not [string]::IsNullOrWhiteSpace($_.FileName) } | Group-Object FileName | Where-Object Count -gt 1)
$hashGroups=@($files | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Hash) } | Group-Object Hash | Where-Object Count -gt 1)
$groups=@($hashGroups | Where-Object { $_.Name -match '^[0-9a-f]{40}$' })
$plan=New-Object 'System.Collections.Generic.List[object]'
$n=0; [decimal]$bytes=0
foreach ($g in $groups) {
 if (@($g.Group | Where-Object { $_.SizeBytes -notmatch '^\d+$' }).Count -gt 0 -or @($g.Group | Group-Object SizeBytes).Count -ne 1) { Write-Warning 'Hash group with invalid or inconsistent sizes skipped'; continue }
 $n++; $j=0
 foreach ($r in $g.Group) {
  $j++; $action=if ($j -eq 1) {'KEEP'} else {'TRASH'}
  if ($j -gt 1) {$bytes += [decimal]$r.SizeBytes}
  $plan.Add([pscustomobject]@{Group=$n;Number=$j;Action=$action;FileId=$r.FileId;ParentFolderId=$r.ParentFolderId;FileName=$r.FileName;Path=$r.Path;Hash=$r.Hash;SizeBytes=$r.SizeBytes})
 }
}
$stamp=Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$report=Join-Path $PSScriptRoot "CleanupPlan_$stamp.csv"
$preview=Join-Path $PSScriptRoot "CleanupPreview_$stamp.txt"
$log=Join-Path $PSScriptRoot "CleanupLog_$stamp.csv"
# Keep both kinds of duplicates in one read-only report.
$duplicateReport = Join-Path $PSScriptRoot "PikPak_Duplicate_Report_$stamp.csv"
$reportRows = @(foreach ($category in @('Same filename','Same hash')) {
 $selectedGroups = if ($category -eq 'Same filename') { $nameGroups } else { $hashGroups }
 foreach ($group in $selectedGroups) {
  foreach ($file in $group.Group) {
   [pscustomobject]@{
    DuplicateType=$category; GroupKey=$group.Name; FileName=$file.FileName
    SizeBytes=$file.SizeBytes; Hash=$file.Hash; Path=$file.Path
    FileId=$file.FileId; ParentFolderId=$file.ParentFolderId
   }
  }
 }
})
if ($reportRows.Count -gt 0) {
 $reportRows | Export-Csv -LiteralPath $duplicateReport -NoTypeInformation -Encoding UTF8
 Write-Host "Duplicate report: $duplicateReport"
}
Write-Host "Folders scanned: $folders | Files scanned: $($files.Count)"
Write-Host "Same-name groups: $($nameGroups.Count) | Same-hash groups: $($hashGroups.Count) | Eligible hash groups: $n"
if ($plan.Count -eq 0) { Write-Host 'Nothing to clean'; exit }
$plan | Export-Csv -LiteralPath $report -NoTypeInformation -Encoding UTF8
$plan | ForEach-Object { 'Group {0} [{1}] {2} {3}' -f $_.Group,$_.Number,$_.Action,$_.Path } | Set-Content -LiteralPath $preview -Encoding UTF8
Write-Host "KEEP: $n | TRASH: $($plan.Count-$n) | Logical GB: $([math]::Round($bytes/1000000000,2))"
Write-Host "Review: $preview"
Write-Host 'Reports and preview saved. Choose whether to continue.'
$mode = Read-Host 'Press ENTER to finish scan only, or type 2 to continue to cleanup'
if (([string]$mode).Trim() -ne '2') {
 Write-Host 'Scan only. No cloud files were changed.'
 exit
}
$helpText=(& pikpak rm --help | Out-String)
if ($LASTEXITCODE -ne 0 -or $helpText -notmatch '(?i)Move files or folders to the recycle bin') {throw 'Trash support not verified; no changes made'}
Write-Host $helpText
Write-Host 'Verify default rm moves files to trash, not permanent deletion. Close other cloud editing tools.'
$confirmation = Read-Host 'After reviewing preview and rm help, type YES to clean'
if ([string]::IsNullOrWhiteSpace($confirmation) -or $confirmation.Trim() -ne 'YES') {
 Write-Host 'Cancelled. No cloud files were changed.'
 exit
}
function Log-Row($r,$status) {
 [pscustomobject]@{Time=(Get-Date -Format o);Group=$r.Group;FileId=$r.FileId;Path=$r.Path;Status=$status} | Export-Csv -LiteralPath $log -Append -NoTypeInformation -Encoding UTF8
 Write-Host "$status : $($r.Path)"
}
$removed=0; $skipped=0
foreach ($g in @($plan | Group-Object Group)) {
 $keep=@($g.Group | Where-Object Action -eq 'KEEP')
 if ($keep.Count -ne 1) { throw 'Invalid keeper count; stopping for review' }
 $keep=$keep[0]
 foreach ($r in @($g.Group | Where-Object Action -eq 'TRASH')) {
  try {
   $a=@(Read-Folder $keep.ParentFolderId)
   if (-not (Test-Row $keep $a)) {Log-Row $r 'Skipped: keeper not verified'; $skipped++; continue}
   $b=if ($r.ParentFolderId -ceq $keep.ParentFolderId) {$a} else {@(Read-Folder $r.ParentFolderId)}
   if (-not (Test-Row $r $b)) {Log-Row $r 'Skipped: target not verified'; $skipped++; continue}
   Log-Row $r 'Attempting'
   & pikpak rm $r.FileId
   if ($LASTEXITCODE -ne 0) {throw 'rm failed; stopping for review'}
   $after=@(Read-Folder $r.ParentFolderId)
   if (@($after | Where-Object { $_.id -ceq $r.FileId -and $_.trashed -ne $true }).Count -ne 0) {throw 'Removal not verified'}
   Log-Row $r 'Removed from active folder'; $removed++
   $keeperAfter=@(Read-Folder $keep.ParentFolderId)
   if (-not (Test-Row $keep $keeperAfter)) {throw 'Keeper no longer verified; stopping for review'}
  } catch {Log-Row $r ('Error: '+$_.Exception.Message); throw}
 }
}
Write-Host "Finished. Removed: $removed | Skipped: $skipped | Log: $log"
