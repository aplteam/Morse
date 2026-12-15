<# : This file is both a batch file and a PowerShell script. cmd runs the part up to "exit /b"; PowerShell sees it as a comment.
@echo off
setlocal
set "NR_SCRIPT=%~f0"
set "NR_FOLDER=%~1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:NR_SCRIPT,[Text.Encoding]::UTF8); & ([ScriptBlock]::Create($s))"
if errorlevel 1 pause
exit /b
#>

# Creates notifications.html from the Tatin server's notification files (notifications-<period>.txt).
# Acts on the current folder, or on the folder given as the first argument.
# Shows the records of the three most recent days that have records, at most 300 of them, newest first.
# Crash records that share a storm signature are shown as one row with a tally.

$ErrorActionPreference = 'Stop'
$maxDays = 3
$maxRecords = 300
$outName = 'notifications.html'

function Get-HtmlText([object]$s) { [System.Net.WebUtility]::HtmlEncode([string]$s) }

function Get-CreatedText($value) {
    # Windows PowerShell keeps ISO timestamps as strings, PowerShell 7 makes them DateTime
    if ($value -is [datetime]) { $value.ToString('yyyy-MM-ddTHH:mm:ss') } else { [string]$value }
}

function Get-FileHtml([string]$path) {
    if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
        $full = (Resolve-Path -LiteralPath $path).Path
        $url = (New-Object System.Uri $full).AbsoluteUri
        '<a href="' + (Get-HtmlText $url) + '" target="_blank">' + (Get-HtmlText $full) + '</a>'
    } else {
        (Get-HtmlText $path) + ' <span class="gone">(file no longer exists)</span>'
    }
}

function Get-SummaryHtml($r) {
    switch ([string]$r.type) {
        'crash' {
            if (-not $r.body) { return (Get-HtmlText $r.subject) }
            $lines = @(([string]$r.body) -split "`r?`n")
            $parts = @(Get-HtmlText $lines[0].Trim())
            if ($lines.Count -gt 1 -and $lines[1].Trim()) { $parts += '<code>' + (Get-HtmlText (($lines[1].Trim() -split '\s+')[0])) + '</code>' }
            if ($r.maintenanceFile) { $parts += 'maintenance file ' + (Get-HtmlText (Split-Path ([string]$r.maintenanceFile) -Leaf)) }
            return ($parts -join ' &middot; ')
        }
        'published' { return (Get-HtmlText $r.packageID) }
        'deleted'   { return (Get-HtmlText (@($r.packageIDs) -join ', ')) }
        default     { return (Get-HtmlText $r.subject) }
    }
}

function Get-ValueHtml([string]$name, $value) {
    if ($name -eq 'attachments') {
        return (@($value | ForEach-Object { Get-FileHtml ([string]$_) }) -join '<br>')
    }
    if ($value -is [array]) {
        return (@($value | ForEach-Object { Get-HtmlText $_ }) -join '<br>')
    }
    if ($value -is [System.Management.Automation.PSCustomObject]) {
        return '<pre>' + (Get-HtmlText ($value | ConvertTo-Json -Depth 10)) + '</pre>'
    }
    $text = if ($name -eq 'created') { (Get-CreatedText $value) + ' UTC' } else { [string]$value }
    if ($text -match "`n") { return '<pre>' + (Get-HtmlText $text) + '</pre>' }
    return (Get-HtmlText $text)
}

try {
    $folder = if ($env:NR_FOLDER) { $env:NR_FOLDER } else { (Get-Location).Path }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "Folder not found: $folder" }
    $folder = (Resolve-Path -LiteralPath $folder).Path

    # Read the period files newest first. Once more than $maxDays days are present, the newest $maxDays days are complete.
    $files = @(Get-ChildItem -LiteralPath $folder -Filter 'notifications-*.txt' -File | Sort-Object Name -Descending)
    $records = New-Object System.Collections.Generic.List[object]
    $filesRead = @()
    $skipped = 0
    for ($fi = 0; $fi -lt $files.Count; $fi++) {
        $filesRead += $files[$fi].Name
        $lines = [IO.File]::ReadAllLines($files[$fi].FullName, [Text.Encoding]::UTF8)
        for ($li = 0; $li -lt $lines.Count; $li++) {
            if (-not $lines[$li].Trim()) { continue }
            try { $r = $lines[$li] | ConvertFrom-Json } catch { $skipped++; continue }
            $created = Get-CreatedText $r.created
            if ($created.Length -lt 10) { $skipped++; continue }
            $records.Add([pscustomobject]@{ Rec = $r; Created = $created; Day = $created.Substring(0, 10); FileIdx = $fi; LineNo = $li })
        }
        if (@($records | ForEach-Object Day | Sort-Object -Unique).Count -gt $maxDays) { break }
    }

    $sorted = @($records | Sort-Object @{ e = 'Created'; Descending = $true }, @{ e = 'FileIdx'; Descending = $false }, @{ e = 'LineNo'; Descending = $true })
    $days = @($sorted | ForEach-Object Day | Select-Object -Unique | Select-Object -First $maxDays)
    $selected = @($sorted | Where-Object { $days -contains $_.Day } | Select-Object -First $maxRecords)

    # Group crash records by storm signature; every other record is a group of its own. Groups keep the order of their newest record.
    $groups = [ordered]@{}
    foreach ($s in $selected) {
        $sig = [string]$s.Rec.stormSignature
        $key = if ($s.Rec.type -eq 'crash' -and $sig) { "sig:$sig" } else { "rec:$($s.FileIdx):$($s.LineNo)" }
        if (-not $groups.Contains($key)) { $groups[$key] = New-Object System.Collections.Generic.List[object] }
        $groups[$key].Add($s)
    }

    $rows = New-Object System.Text.StringBuilder
    $templates = New-Object System.Text.StringBuilder
    $n = 0
    foreach ($key in $groups.Keys) {
        $n++
        $members = $groups[$key]
        $newest = $members[0]
        $r = $newest.Rec
        $type = [string]$r.type
        $typeClass = if ($type -match '^(crash|published|deleted)$') { $type } else { 'other' }
        [void]$rows.Append('<tr><td class="time">' + (Get-HtmlText ($newest.Created -replace 'T', ' ')) + '</td>')
        [void]$rows.Append('<td><span class="type ' + $typeClass + '">' + (Get-HtmlText $type) + '</span></td>')
        [void]$rows.Append('<td class="what">' + (Get-SummaryHtml $r) + '</td>')
        [void]$rows.Append('<td class="tally">' + $members.Count + '</td>')
        [void]$rows.Append('<td><button type="button" data-t="d' + $n + '">Details</button></td></tr>' + "`n")

        [void]$templates.Append('<template id="d' + $n + '"><h2>' + (Get-HtmlText $r.subject) + '</h2>')
        if ($members.Count -gt 1) { [void]$templates.Append('<p>Newest of ' + $members.Count + ' records with this storm signature:</p>') }
        [void]$templates.Append('<table class="fields">')
        foreach ($p in $r.PSObject.Properties) {
            [void]$templates.Append('<tr><th>' + (Get-HtmlText $p.Name) + '</th><td>' + (Get-ValueHtml $p.Name $p.Value) + '</td></tr>')
        }
        [void]$templates.Append('</table>')
        if ($members.Count -gt 1) {
            [void]$templates.Append('<h3>All ' + $members.Count + ' occurrences shown</h3><table class="occ"><tr><th>Created (UTC)</th><th>Storm count</th><th>Report</th></tr>')
            foreach ($m in $members) {
                $att = @($m.Rec.attachments) | Where-Object { $_ } | Select-Object -First 1
                $report = if ($att) { Get-FileHtml ([string]$att) } else { '' }
                [void]$templates.Append('<tr><td class="time">' + (Get-HtmlText ($m.Created -replace 'T', ' ')) + '</td><td class="tally">' + (Get-HtmlText $m.Rec.stormCount) + '</td><td>' + $report + '</td></tr>')
            }
            [void]$templates.Append('</table>')
        }
        [void]$templates.Append('</template>' + "`n")
    }

    $generated = [DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss')
    $info = if ($selected.Count) {
        "$($selected.Count) records in $($groups.Count) rows, from " + (($days | Sort-Object) -join ', ') + ' (UTC)'
    } else { 'No notifications found.' }
    $fileInfo = if ($filesRead.Count) { 'Files read: ' + ($filesRead -join ', ') } else { 'No notifications-*.txt files in this folder.' }
    if ($skipped) { $fileInfo += "; $skipped unreadable lines skipped" }

    $html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Tatin notifications</title>
<style>
  body { font-family: "Segoe UI", system-ui, sans-serif; font-size: 14px; margin: 1.5em; color: #222; background: #fafafa; }
  h1 { font-size: 1.4em; margin: 0 0 .3em; }
  .meta { color: #555; margin: .1em 0; }
  table.main { border-collapse: collapse; margin-top: 1em; width: 100%; background: #fff; }
  table.main th, table.main td { border-bottom: 1px solid #ddd; padding: .35em .6em; text-align: left; vertical-align: top; }
  table.main th { background: #eee; position: sticky; top: 0; }
  table.main tr:hover td { background: #f3f6fb; }
  .time { white-space: nowrap; font-family: Consolas, monospace; }
  .tally { text-align: right; font-family: Consolas, monospace; }
  .what code, pre { font-family: "APL385 Unicode", "APL386 Unicode", Consolas, monospace; }
  .type { display: inline-block; padding: .05em .5em; border-radius: .6em; font-size: .9em; color: #fff; }
  .type.crash { background: #c62828; }
  .type.published { background: #2e7d32; }
  .type.deleted { background: #ef6c00; }
  .type.other { background: #616161; }
  dialog { width: min(1100px, 92vw); max-height: 88vh; border: 1px solid #888; border-radius: 6px; padding: 1em 1.2em; }
  dialog::backdrop { background: rgba(0,0,0,.35); }
  dialog h2 { font-size: 1.15em; margin-top: 0; }
  dialog h3 { font-size: 1em; margin: 1.2em 0 .4em; }
  dialog table { border-collapse: collapse; width: 100%; }
  dialog th, dialog td { border-bottom: 1px solid #e3e3e3; padding: .3em .5em; text-align: left; vertical-align: top; }
  table.fields th { width: 9em; white-space: nowrap; color: #444; }
  pre { margin: 0; white-space: pre-wrap; word-break: break-word; font-size: 13px; }
  .gone { color: #999; }
  .close { float: right; }
</style>
</head>
<body>
<h1>Tatin notifications</h1>
<p class="meta">$(Get-HtmlText $folder)</p>
<p class="meta">$(Get-HtmlText $info)</p>
<p class="meta">$(Get-HtmlText $fileInfo); generated $generated UTC</p>
<table class="main">
<tr><th>Created (UTC)</th><th>Type</th><th>What</th><th>Tally</th><th></th></tr>
$($rows.ToString())</table>
$($templates.ToString())
<dialog id="dlg"><button type="button" class="close">Close</button><div class="content"></div></dialog>
<script>
  const dlg = document.getElementById('dlg');
  const content = dlg.querySelector('.content');
  document.querySelectorAll('button[data-t]').forEach(b => b.addEventListener('click', () => {
    content.replaceChildren(document.getElementById(b.dataset.t).content.cloneNode(true));
    dlg.showModal();
  }));
  dlg.querySelector('.close').addEventListener('click', () => dlg.close());
  dlg.addEventListener('click', e => { if (e.target === dlg) dlg.close(); });
</script>
</body>
</html>
"@

    $outFile = Join-Path $folder $outName
    [IO.File]::WriteAllText($outFile, $html, (New-Object System.Text.UTF8Encoding $false))
    Start-Process $outFile
}
catch {
    Write-Host "NotificationsReport failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
