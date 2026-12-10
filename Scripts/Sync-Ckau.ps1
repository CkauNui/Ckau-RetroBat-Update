# Menu and incremental synchronization of GitHub folders (no Git needed).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$Base      = Split-Path -Parent $PSScriptRoot
$Root      = Split-Path -Parent (Split-Path -Parent $Base)
$EsDir     = Join-Path $Root 'emulationstation\.emulationstation'
$Themes    = Join-Path $EsDir 'themes'
$StateDir  = Join-Path $Base 'State'
$BackupDir = Join-Path $Base ('Backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$CustomDir = Join-Path $EsDir 'Custom-cfgs'
New-Item -ItemType Directory -Path $StateDir, $CustomDir -Force | Out-Null
# keep only the 5 newest backup folders
$old = Get-ChildItem -LiteralPath (Join-Path $Base 'Backup') -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -Skip 5
foreach ($d in $old) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }

# git blob hash, the same value GitHub reports for every file
function Get-BlobSha([string]$Path) {
    $sha = [Security.Cryptography.SHA1]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try {
        $head = [Text.Encoding]::ASCII.GetBytes("blob $($stream.Length)`0")
        $null = $sha.TransformBlock($head, 0, $head.Length, $head, 0)
        $buf = New-Object byte[] 1048576
        while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) { $null = $sha.TransformBlock($buf, 0, $n, $buf, 0) }
        $null = $sha.TransformFinalBlock($buf, 0, 0)
        return -join ($sha.Hash | ForEach-Object { $_.ToString('x2') })
    }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function New-Entry([string]$Path, [string]$Sha) {
    $i = Get-Item -LiteralPath $Path -Force
    return @{ sha = $Sha; size = $i.Length; time = $i.LastWriteTimeUtc.Ticks }
}

# hash of a local file; unchanged size and time mean the stored hash is still valid
function Get-LocalSha([string]$Path, $Entry) {
    $i = Get-Item -LiteralPath $Path -Force
    if ($Entry -and $i.Length -eq $Entry.size -and $i.LastWriteTimeUtc.Ticks -eq $Entry.time) { return $Entry.sha }
    return Get-BlobSha $Path
}

# backups exist only for es_systems_*.cfg (the user's own work); theme and addons are never backed up
function Backup-File([string]$Path, [string]$Name, [string]$Rel) {
    if ($Name -ne 'systems') { return }
    $to = Join-Path (Join-Path $BackupDir $Name) $Rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $to) -Force | Out-Null
    Copy-Item -LiteralPath $Path -Destination $to -Force
}

# a status line that is rewritten in place
$script:Inline = $false
function Write-Inline([string]$Text) {
    Write-Host ("`r" + $Text.PadRight(72)) -NoNewline
    $script:Inline = $true
}
function End-Inline {
    if ($script:Inline) { Write-Host; $script:Inline = $false }
    try { [Console]::CursorVisible = $true } catch { }
}

function Get-Url([string]$Url, [string]$OutFile, [switch]$Progress) {
    # raw.githubusercontent.com caches files for about 5 minutes; a unique query string skips that cache
    if ($Url -like 'https://raw.githubusercontent.com/*') { $Url += '?t=' + [DateTime]::UtcNow.Ticks }
    $opts = @('-s', '-S', '-f', '-L', '--retry', '3')
    if ($env:CURL_OPTS) { $opts += @($env:CURL_OPTS -split '\s+' | Where-Object { $_ }) }
    $opts += '-o', $OutFile, $Url
    if (-not $Progress) {
        & curl.exe @opts
        if ($LASTEXITCODE -ne 0) { throw "ошибка загрузки: $Url" }
        return
    }
    # big archive: show downloaded size and speed (the total size is unknown, GitHub builds the zip on the fly)
    $argLine = ($opts | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $p = Start-Process -FilePath 'curl.exe' -ArgumentList $argLine -NoNewWindow -PassThru
    $null = $p.Handle
    $start = Get-Date; $lastT = $start; $lastSize = 0; $speed = 0; $size = 0
    try { [Console]::CursorVisible = $false } catch { }
    while (-not $p.HasExited) {
        Start-Sleep -Milliseconds 500
        $size = 0
        if (Test-Path -LiteralPath $OutFile) { $size = (Get-Item -LiteralPath $OutFile).Length }
        $now = Get-Date
        $dt = ($now - $lastT).TotalSeconds
        if ($dt -ge 1) { $speed = ($size - $lastSize) / $dt; $lastT = $now; $lastSize = $size }
        Write-Inline ('  Скачивание: {0:N0} МБ    {1:N1} МБ/с    {2:mm\:ss}' -f ($size / 1MB), ($speed / 1MB), ($now - $start))
    }
    $p.WaitForExit()
    End-Inline
    if ($p.ExitCode -ne 0) { throw "ошибка загрузки: $Url (код $($p.ExitCode))" }
    if (Test-Path -LiteralPath $OutFile) { $size = (Get-Item -LiteralPath $OutFile).Length }
    Write-Host ('  Скачано: {0:N0} МБ за {1:mm\:ss}' -f ($size / 1MB), ((Get-Date) - $start)) -ForegroundColor Gray
}

# runs a program and shows that something is happening
function Invoke-Tracked([string]$File, [string]$ArgLine, [string]$Text) {
    $p = Start-Process -FilePath $File -ArgumentList $ArgLine -NoNewWindow -PassThru
    $null = $p.Handle
    $start = Get-Date; $spin = '|', '/', '-', '\'; $i = 0
    try { [Console]::CursorVisible = $false } catch { }
    while (-not $p.HasExited) {
        Write-Inline ('  {0}... {1}  {2:mm\:ss}' -f $Text, $spin[$i % 4], ((Get-Date) - $start))
        $i++; Start-Sleep -Milliseconds 250
    }
    $p.WaitForExit()
    End-Inline
    if ($p.ExitCode -ne 0) { throw "ошибка: $Text (код $($p.ExitCode))" }
}

# es_settings.cfg: set values, add the line when it is missing (UTF-8 with or without BOM is kept)
# $Settings: @{ Type = 'bool'|'string'|'int'; Name = '...'; Value = '...' }
function Set-EsSettings($Settings) {
    $file = Join-Path $EsDir 'es_settings.cfg'
    if (-not (Test-Path -LiteralPath $file)) { return 'нет файла es_settings.cfg' }
    $bytes  = [IO.File]::ReadAllBytes($file)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $utf8   = New-Object System.Text.UTF8Encoding($false, $true)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text   = $utf8.GetString($bytes, $offset, $bytes.Length - $offset)
    $new    = $text
    $nl     = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $indent = if ($text -match '(?m)^\t<') { "`t" } else { '    ' }
    foreach ($s in $Settings) {
        $pattern = '(<(?:bool|string|int)\s+name="' + [regex]::Escape($s.Name) + '"\s+value=")[^"]*(")'
        if ([regex]::IsMatch($new, $pattern)) {
            $new = [regex]::Replace($new, $pattern, { param($m) $m.Groups[1].Value + $s.Value + $m.Groups[2].Value })
        }
        else {
            $line = $indent + '<' + $s.Type + ' name="' + $s.Name + '" value="' + $s.Value + '" />' + $nl
            $end  = $new.LastIndexOf('</config>')
            # the settings file is <config>...</config>: the line must stay inside
            if ($end -ge 0) { $new = $new.Insert($end, $line) }
            else { $new = $new.TrimEnd() + $nl + $line }
        }
    }
    if ($new -ceq $text) { return 'ok' }
    Copy-Item -LiteralPath $file -Destination "$file.ckau.bak" -Force
    $out = $utf8.GetBytes($new)
    if ($hasBom) { $out = [byte[]](@(0xEF, 0xBB, 0xBF) + $out) }
    [IO.File]::WriteAllBytes($file, $out)
    return 'ok'
}

function Sync-Folder {
    param($Title, $Name, $Repo, $Branch, $Prefix, $Filter, $Dest, [switch]$CheckXml, [string]$Step, [switch]$Optional, [switch]$Quiet)

    # an optional folder that does not exist in the repository is silently skipped
    if (-not $Optional -and -not $Quiet) { Show-Step $Step $Title }
    $tree = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/git/trees/${Branch}?recursive=1" -Headers @{ 'User-Agent' = 'Ckau-Update' }
    if ($tree.truncated) { throw 'GitHub вернул неполный список файлов' }

    $remote = @{}
    foreach ($item in $tree.tree) {
        if ($item.type -ne 'blob' -or -not $item.path.StartsWith($Prefix)) { continue }
        $rel = $item.path.Substring($Prefix.Length)
        if ($rel -like '.git*') { continue }
        if ($Filter -and ($rel -notlike $Filter -or $rel.Contains('/'))) { continue }
        $remote[$rel] = $item.sha
    }
    # never delete everything because of a wrong repository or folder
    if ($remote.Count -eq 0 -and $Optional) { return }
    if ($Optional -and -not $Quiet) { Show-Step $Step $Title }
    if ($remote.Count -eq 0) { throw "в репозитории $Repo нет файлов для синхронизации" }

    $stateFile = Join-Path $StateDir "$Name.json"
    $state = @{}
    if (Test-Path -LiteralPath $stateFile) {
        $json = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) { $state[$p.Name] = $p.Value }
    }

    $need = @(); $kept = @(); $done = 0; $removed = 0; $skipped = 0
    $tmp = Join-Path $Base ('Temp-' + $Name)
    try {
        foreach ($rel in $remote.Keys) {
            $path = Join-Path $Dest $rel
            if (-not (Test-Path -LiteralPath $path)) { $need += $rel; continue }
            $old = $state[$rel]
            $local = Get-LocalSha $path $old
            if ($local -eq $remote[$rel]) { $state[$rel] = New-Entry $path $local }
            elseif ($old -and $local -ne $old.sha) { $kept += $rel }          # edited by the user
            else { $need += $rel }
        }

        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $unpacked = $null
        if ($need.Count -gt 150) {
            Write-Host "  Файлов к загрузке: $($need.Count). Скачиваю архив целиком..." -ForegroundColor Gray
            $zip = Join-Path $tmp 'repo.zip'
            Get-Url "https://github.com/$Repo/archive/refs/heads/$Branch.zip" $zip -Progress
            Invoke-Tracked "$env:SystemRoot\System32\tar.exe" ('-xf "{0}" -C "{1}"' -f $zip, $tmp) 'Распаковка архива'
            Remove-Item -LiteralPath $zip -Force
            $top = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
            if ($top) { $unpacked = $top.FullName }
        }

        $idx = 0
        foreach ($rel in $need) {
            $idx++
            if ($need.Count -ge 20 -and ($idx % 20 -eq 0 -or $idx -eq $need.Count)) { Write-Inline "  Установка файлов: $idx из $($need.Count)" }
            $source = $null
            if ($unpacked) {
                $c = Join-Path $unpacked ($Prefix + $rel)
                if ((Test-Path -LiteralPath $c) -and (Get-BlobSha $c) -eq $remote[$rel]) { $source = $c }
            }
            if (-not $source) {
                $source = Join-Path $tmp 'one.file'
                $url = (($Prefix + $rel).Split('/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
                Get-Url "https://raw.githubusercontent.com/$Repo/$Branch/$url" $source
                if ((Get-BlobSha $source) -ne $remote[$rel]) { End-Inline; Write-Host "  Пропущен (не совпала сумма): $rel" -ForegroundColor Yellow; $skipped++; continue }
            }
            if ($CheckXml) {
                try { $null = [xml](Get-Content -LiteralPath $source -Raw -Encoding UTF8) }
                catch { End-Inline; Write-Host "  Пропущен (ошибка XML): $rel" -ForegroundColor Yellow; $skipped++; continue }
            }
            $path = Join-Path $Dest $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            # a file we installed earlier and the user did not touch is replaced without a backup
            if ((Test-Path -LiteralPath $path) -and -not $state.ContainsKey($rel) -and -not (Test-Path -LiteralPath (Join-Path $CustomDir $rel))) { Backup-File $path $Name $rel }
            Move-Item -LiteralPath $source -Destination $path -Force
            $state[$rel] = New-Entry $path $remote[$rel]
            $done++
        }

        End-Inline
        # files removed from the repository: delete only what we installed
        foreach ($rel in @($state.Keys)) {
            if ($remote.ContainsKey($rel)) { continue }
            $path = Join-Path $Dest $rel
            if (Test-Path -LiteralPath $path) {
                if ((Get-LocalSha $path $state[$rel]) -ne $state[$rel].sha) { Backup-File $path $Name $rel }
                Remove-Item -LiteralPath $path -Force
                $removed++
            }
            $state.Remove($rel)
        }
    }
    finally {
        $state | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $stateFile -Encoding UTF8
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
    # a quiet folder (the .info files of the cores) shows nothing and is not counted in the summary
    if ($Quiet) { return }
    if ($done -or $removed) { Write-Host "  Обновлено: $done, удалено: $removed" -ForegroundColor Green }
    else { Write-Host '  Без изменений, всё актуально' -ForegroundColor Gray }
    if ($kept.Count) { Write-Host "  Оставлены ваши изменённые файлы: $($kept.Count)" -ForegroundColor Yellow }
    $script:Report += , @{ Title = $Title; Done = $done; Removed = $removed; Kept = $kept.Count; Skipped = $skipped; Error = $null }
}

# Google Drive file id from a link or a bare id
function Get-DriveId([string]$Src) {
    if ($Src -match '/d/([A-Za-z0-9_-]+)') { return $Matches[1] }
    if ($Src -match '[?&]id=([A-Za-z0-9_-]+)') { return $Matches[1] }
    if ($Src -match '^[A-Za-z0-9_-]{20,}$') { return $Src }
    return $null
}

# Version of the archive without downloading it: size and date from the response headers (empty when Google gives none)
function Get-PackSignature([string]$Url) {
    $opts = @('-s', '-L', '-r', '0-0', '--max-filesize', '1024', '-m', '30', '-D', '-', '-o', 'NUL')
    if ($env:CURL_OPTS) { $opts += @($env:CURL_OPTS -split '\s+' | Where-Object { $_ }) }
    $opts += $Url
    try { $lines = @(& curl.exe @opts 2>$null) } catch { return '' }
    $total = ''; $mod = ''; $etag = ''
    foreach ($l in $lines) {
        $s = [string]$l
        if ($s -match '(?i)^content-range:\s*bytes\s+\d+-\d+/(\d+)') { $total = $Matches[1] }
        elseif ($s -match '(?i)^content-length:\s*(\d+)') { if (-not $total -or [long]$Matches[1] -gt 1) { $total = $Matches[1] } }
        elseif ($s -match '(?i)^last-modified:\s*(.+?)\s*$') { $mod = $Matches[1] }
        elseif ($s -match '(?i)^etag:\s*(.+?)\s*$') { $etag = $Matches[1] }
    }
    if (-not $total -or [long]$total -lt 1024) { return '' }
    return "$total|$mod|$etag"
}

# Extra files from a zip on Google Drive: top folders bios, emulators, roms are merged into RetroBat.
# Nothing is ever deleted. Only files that are in the archive are touched, and a file the user has changed is kept.
# Settings (in Ckau-RetroBat-Update-Service.cmd): CKAU_PACK_URL, CKAU_PACK_EXCLUDE (patterns separated by ;), CKAU_PACK_OVERWRITE=1
function Install-Pack([string]$Step) {
    Show-Step $Step 'Биосы'
    $id = Get-DriveId $env:CKAU_PACK_URL
    if (-not $id) { throw 'неверная ссылка на Google Диск (CKAU_PACK_URL)' }

    $stateFile = Join-Path $StateDir 'pack.json'
    $state = @{}
    if (Test-Path -LiteralPath $stateFile) {
        $json = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) { $state[$p.Name] = $p.Value }
    }
    $url = "https://drive.usercontent.google.com/download?id=$id&export=download&confirm=t"
    $metaFile = Join-Path $StateDir 'pack-meta.json'
    $sig = Get-PackSignature $url
    if ($sig -and (Test-Path -LiteralPath $metaFile)) {
        $meta = Get-Content -LiteralPath $metaFile -Raw -Encoding UTF8 | ConvertFrom-Json
        # files installed earlier must still exist, otherwise the archive is needed again
        $missing = 0
        foreach ($rel in @($state.Keys)) { if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) { $missing++ } }
        if ($meta.sig -eq $sig -and $missing -gt 0) { Write-Host "  Не хватает файлов: $missing. Скачиваю архив заново" -ForegroundColor Yellow }
        if ($meta.sig -eq $sig -and $missing -eq 0) {
            Write-Host '  Без изменений, всё актуально' -ForegroundColor Gray
            $script:Report += , @{ Title = 'Биосы'; Done = 0; Removed = 0; Kept = 0; Skipped = 0; Error = $null }
            return
        }
    }
    if (-not $sig) { Write-Host '  Не удалось проверить версию архива, скачиваю' -ForegroundColor Gray }
    $exclude = @($env:CKAU_PACK_EXCLUDE -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $done = 0; $kept = 0; $same = 0; $skipped = 0
    $tmp = Join-Path $Base 'Temp-pack'
    try {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $zip = Join-Path $tmp 'pack.zip'
        Get-Url $url $zip -Progress

        $head = New-Object byte[] 2
        $fs = [IO.File]::OpenRead($zip)
        try { $null = $fs.Read($head, 0, 2) } finally { $fs.Dispose() }
        if ($head[0] -ne 0x50 -or $head[1] -ne 0x4B) { throw 'Google Диск вернул не архив: проверьте доступ по ссылке или повторите позже (возможен лимит скачиваний)' }

        $out = Join-Path $tmp 'x'
        New-Item -ItemType Directory -Path $out | Out-Null
        Invoke-Tracked "$env:SystemRoot\System32\tar.exe" ('-xf "{0}" -C "{1}"' -f $zip, $out) 'Распаковка архива'
        Remove-Item -LiteralPath $zip -Force

        # the archive may have one extra top folder
        $tops = 'bios', 'emulators', 'roms'
        $rootDir = $out
        $hasTop = $tops | Where-Object { Test-Path -LiteralPath (Join-Path $out $_) }
        if (-not $hasTop) {
            $sub = Get-ChildItem -LiteralPath $out -Directory | Where-Object { $d = $_.FullName; $tops | Where-Object { Test-Path -LiteralPath (Join-Path $d $_) } } | Select-Object -First 1
            if ($sub) { $rootDir = $sub.FullName }
        }

        $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
        foreach ($top in $tops) {
            $src = Join-Path $rootDir $top
            if (-not (Test-Path -LiteralPath $src)) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $src -Recurse -File -Force) {
                $rel = $top + '\' + $f.FullName.Substring($src.Length).TrimStart('\')
                $skip = $false
                foreach ($pat in $exclude) { if ($f.Name -like $pat -or $rel -like $pat) { $skip = $true; break } }
                if ($skip) { $skipped++; continue }
                $dest = Join-Path $Root $rel
                if (-not ([IO.Path]::GetFullPath($dest)).StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) { $skipped++; continue }

                $sha = Get-BlobSha $f.FullName
                if (Test-Path -LiteralPath $dest) {
                    $cur = Get-BlobSha $dest
                    if ($cur -eq $sha) { $state[$rel] = New-Entry $dest $sha; $same++; continue }
                    $old = $state[$rel]
                    $mine = $old -and $old.sha -eq $cur                 # installed by this script and not changed since
                    if (-not $mine -and $env:CKAU_PACK_OVERWRITE -ne '1') { $kept++; continue }
                }
                New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
                Move-Item -LiteralPath $f.FullName -Destination $dest -Force
                $state[$rel] = New-Entry $dest $sha
                $done++
                if ($done % 50 -eq 0) { Write-Inline "  Установка файлов: $done" }
            }
        }
        End-Inline
        if ($sig) { @{ sig = $sig } | ConvertTo-Json | Set-Content -LiteralPath $metaFile -Encoding UTF8 }
    }
    finally {
        $state | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $stateFile -Encoding UTF8
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
    if ($done) { Write-Host "  Установлено: $done" -ForegroundColor Green }
    else { Write-Host '  Без изменений, всё актуально' -ForegroundColor Gray }
    if ($kept) { Write-Host "  Оставлены ваши файлы, отличающиеся от архива: $kept" -ForegroundColor Yellow }
    $script:Report += , @{ Title = 'Биосы'; Done = $done; Removed = 0; Kept = $kept; Skipped = $skipped; Error = $null }
}

# the user's own files from Custom-cfgs always win
function Install-CustomCfgs {
    $stateFile = Join-Path $StateDir 'systems.json'
    $state = @{}
    if (Test-Path -LiteralPath $stateFile) {
        $json = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) { $state[$p.Name] = $p.Value }
    }
    foreach ($f in Get-ChildItem -LiteralPath $CustomDir -Filter 'es_systems_*.cfg' -File) {
        $target = Join-Path $EsDir $f.Name
        $sha = Get-BlobSha $f.FullName
        if (Test-Path -LiteralPath $target) {
            $cur = Get-BlobSha $target
            # backup only a file the script did not install (the user's own edit)
            if ($cur -ne $sha -and (-not $state.ContainsKey($f.Name) -or $state[$f.Name].sha -ne $cur)) { Backup-File $target 'systems' $f.Name }
        }
        Copy-Item -LiteralPath $f.FullName -Destination $target -Force
        # remembered, so removing the file from Custom-cfgs brings the repository version back
        if ($state.ContainsKey($f.Name)) { $state[$f.Name] = New-Entry $target $sha }
        Write-Host "  Ваш конфиг применён: $($f.Name)" -ForegroundColor Green
        $script:CustomApplied++
    }
    $state | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $stateFile -Encoding UTF8
}

# Gamepad without any setup: XInput (Xbox) and winmm (any other DirectInput/HID pad, PlayStation etc.).
# D-pad or left stick up/down - choose, any button - confirm, D-pad left - back/exit.
$script:PadPrev = 0
$script:PadOk = $false
$script:PadError = ''
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CkauPad {
    [StructLayout(LayoutKind.Sequential)]
    public struct XState { public uint Packet; public ushort Buttons; public byte LT; public byte RT; public short LX; public short LY; public short RX; public short RY; }
    [StructLayout(LayoutKind.Sequential)]
    public struct JoyInfo { public uint Size, Flags, X, Y, Z, R, U, V, Buttons, ButtonNumber, POV, Res1, Res2; }
    [DllImport("xinput1_4.dll")] static extern int XInputGetState(int i, out XState s);
    [DllImport("winmm.dll")] static extern uint joyGetPosEx(uint id, ref JoyInfo info);
    public static int Devices;
    // bits: 1 up, 2 down, 4 left, 8 right, 16 any button
    public static int Poll() {
        int r = 0, n = 0;
        try {
            for (int i = 0; i < 4; i++) {
                XState s;
                if (XInputGetState(i, out s) != 0) continue;
                n++;
                if ((s.Buttons & 0x1) != 0 || s.LY > 16000) r |= 1;
                if ((s.Buttons & 0x2) != 0 || s.LY < -16000) r |= 2;
                if ((s.Buttons & 0x4) != 0 || s.LX < -16000) r |= 4;
                if ((s.Buttons & 0x8) != 0 || s.LX > 16000) r |= 8;
                if ((s.Buttons & 0xF3F0) != 0) r |= 16;
            }
        } catch { }
        try {
            for (uint i = 0; i < 16; i++) {
                JoyInfo j = new JoyInfo(); j.Size = 52; j.Flags = 255;
                if (joyGetPosEx(i, ref j) != 0) continue;
                n++;
                if (j.POV != 0xFFFF && j.POV <= 35999) {
                    if (j.POV >= 31500 || j.POV <= 4500) r |= 1;
                    if (j.POV >= 4500 && j.POV <= 13500) r |= 8;
                    if (j.POV >= 13500 && j.POV <= 22500) r |= 2;
                    if (j.POV >= 22500 && j.POV <= 31500) r |= 4;
                }
                if (j.Y < 16384) r |= 1;
                if (j.Y > 49152) r |= 2;
                if (j.X < 16384) r |= 4;
                if (j.X > 49152) r |= 8;
                if (j.Buttons != 0) r |= 16;
            }
        } catch { }
        Devices = n;
        return r;
    }
}
'@
    $script:PadOk = $true
    $script:PadPrev = [CkauPad]::Poll()
}
catch { $script:PadError = $_.Exception.Message }

# Give the focus back to EmulationStation before this window closes (otherwise Windows may leave ES inactive)
$script:FocusOk = $false
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CkauFocus {
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    public static bool Activate(IntPtr h) {
        if (h == IntPtr.Zero) return false;
        if (IsIconic(h)) ShowWindow(h, 9);
        keybd_event(0x12, 0, 0, UIntPtr.Zero);      // a tap on Alt lets SetForegroundWindow through
        keybd_event(0x12, 0, 2, UIntPtr.Zero);
        return SetForegroundWindow(h);
    }
}
'@
    $script:FocusOk = $true
}
catch { }
function Focus-Es {
    if (-not $script:FocusOk) { return }
    try {
        $es = Get-Process -Name emulationstation -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($es) { $null = [CkauFocus]::Activate($es.MainWindowHandle) }
    }
    catch { }
}

# returns up / down / enter / zero on a new press, otherwise nothing
function Get-PadAction {
    if (-not $script:PadOk) { return $null }
    try { $now = [CkauPad]::Poll() } catch { $script:PadOk = $false; return $null }
    $new = $now -band (-bnot $script:PadPrev)
    $script:PadPrev = $now
    if ($new -band 1)  { return 'up' }
    if ($new -band 2)  { return 'down' }
    if ($new -band 4)  { return 'zero' }
    if ($new -band 24) { return 'enter' }                 # D-pad right or any button
    return $null
}

$script:Report = @()
$script:CustomApplied = 0
$script:ThemeSelected = $false

# which blocks "update all" runs (State\settings.json)
$script:SettingsFile = Join-Path $StateDir 'settings.json'
$script:Enabled = @{ systems = $true; theme = $true; '4k' = $true; video = $true; pack = $true }
try {
    if (Test-Path -LiteralPath $script:SettingsFile) {
        $saved = Get-Content -LiteralPath $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($script:Enabled.Keys)) { if ($null -ne $saved.$k) { $script:Enabled[$k] = [bool]$saved.$k } }
    }
}
catch { }
function Save-UpdateSettings {
    try { $script:Enabled | ConvertTo-Json | Set-Content -LiteralPath $script:SettingsFile -Encoding UTF8 } catch { }
}

# section header: [2/4] Title and a thin line
function Show-Step([string]$Step, [string]$Title) {
    Write-Host
    $label = if ($Step) { "  [$Step] $Title" } else { "  $Title" }
    Write-Host $label -ForegroundColor Cyan
    Write-Host ('  ' + ([string][char]0x2500 * 60)) -ForegroundColor DarkGray
}

# Space-invader banner, one pixel is two block characters
function Show-Banner {
    $rows = '00100000100', '00010001000', '00111111100', '01101110110', '11111111111', '10111111101', '10100000101', '00011011000'
    Write-Host
    foreach ($r in $rows) {
        $line = ($r.ToCharArray() | ForEach-Object { if ($_ -eq '1') { [string][char]0x2588 * 2 } else { '  ' } }) -join ''
        Write-Host ('    ' + $line) -ForegroundColor Green
    }
}

# Final countdown: any key or gamepad button closes the window at once
function Wait-Exit([int]$Seconds) {
    while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) }
    if ($script:PadOk) { try { $script:PadPrev = [CkauPad]::Poll() } catch { } }
    try { [Console]::CursorVisible = $false } catch { }
    $end = (Get-Date).AddSeconds($Seconds)
    Write-Host
    while ($true) {
        $left = [int][Math]::Ceiling(($end - (Get-Date)).TotalSeconds)
        if ($left -le 0) { break }
        Write-Host ("`r  Выход через $left сек. или нажмите любую кнопку".PadRight(72)) -NoNewline
        if ((Get-PadAction) -or [Console]::KeyAvailable) { break }
        Start-Sleep -Milliseconds 100
    }
    Write-Host
}

# Menu: arrows move, Enter confirms, digits pick directly (a gamepad can send the same keys via PadToKey)
function Select-Item([string]$Title, $Items, [int]$Default, [int]$Seconds, [string]$Note = '') {
    while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) }
    $sel = $Default
    $end = (Get-Date).AddSeconds($Seconds)
    $shown = -1; $first = $true; $top = 0
    Clear-Host                                               # every menu on a clean screen
    Show-Banner
    Write-Host; Write-Host "  $Title" -ForegroundColor Cyan
    if ($Note) { Write-Host "  $Note" -ForegroundColor Yellow }
    $back = if (@($Items | Where-Object { $_.Id -eq 'exit' }).Count) { 'выход' } else { 'назад' }
    Write-Host "  Клавиатура: Вверх/Вниз - выбор, 1/2/3/4… - быстрый выбор, Enter - подтвердить, 0 - $back" -ForegroundColor DarkGray
    if (-not $script:PadOk) { Write-Host "  Геймпад недоступен: $($script:PadError)" -ForegroundColor DarkGray }
    elseif ([CkauPad]::Devices -eq 0) { Write-Host '  Геймпад не найден' -ForegroundColor DarkGray }
    else { Write-Host "  Геймпад (найдено: $([CkauPad]::Devices)): Крестовина Вверх/Вниз - выбор, Вправо или A/B/X/Y - подтвердить, Влево - $back" -ForegroundColor DarkGray }
    try { [Console]::CursorVisible = $false } catch { }      # no blinking text cursor while the menu redraws
    try {
    while ($true) {
        $left = 0
        if ($Seconds -gt 0) { $left = [int][Math]::Ceiling(($end - (Get-Date)).TotalSeconds); if ($left -le 0) { return $Items[$Default].Id } }
        $shown = $left
        if (-not $first) { [Console]::SetCursorPosition(0, $top) }
        for ($i = 0; $i -lt $Items.Count; $i++) {
            $mark = [string]$Items[$i].Mark
            $text = ('  {0} {1} - {2}' -f $(if ($i -eq $sel) { '>' } else { ' ' }), $Items[$i].Key, $Items[$i].Text)
            if ($mark) { $text = $text.PadRight(58) }
            if ($i -eq $sel) { Write-Host ($text + $mark).PadRight(72) -ForegroundColor Black -BackgroundColor Gray }
            elseif ($mark) {
                Write-Host $text -NoNewline
                Write-Host $mark.PadRight(72 - $text.Length) -ForegroundColor $(if ($Items[$i].On) { 'Green' } else { 'Red' })
            }
            else { Write-Host $text.PadRight(72) }
        }
        Write-Host ''.PadRight(72)
        $status = if ($left -gt 0) { "  При бездействии через $left сек. будет выбрано: $($Items[$Default].Text)" } else { '' }
        Write-Host $status.PadRight(72)
        if ($first) { $top = [Console]::CursorTop - ($Items.Count + 2); $first = $false }
        $redraw = $false
        while (-not $redraw) {
            $pad = Get-PadAction
            if ($pad) {
                $Seconds = 0
                if ($pad -eq 'up') { $sel = ($sel + $Items.Count - 1) % $Items.Count }
                elseif ($pad -eq 'down') { $sel = ($sel + 1) % $Items.Count }
                elseif ($pad -eq 'enter') { return $Items[$sel].Id }
                elseif ($pad -eq 'zero') { foreach ($it in $Items) { if ($it.Key -eq '0') { return $it.Id } } }
                $redraw = $true
            }
            elseif ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                $Seconds = 0                                   # any key stops the countdown
                if ($key.Key -eq 'UpArrow') { $sel = ($sel + $Items.Count - 1) % $Items.Count }
                elseif ($key.Key -eq 'DownArrow') { $sel = ($sel + 1) % $Items.Count }
                elseif ($key.Key -eq 'Enter') { return $Items[$sel].Id }
                else {
                    $c = [string]$key.KeyChar
                    foreach ($it in $Items) { if ($c -and $it.Key -eq $c) { return $it.Id } }
                }
                $redraw = $true
            }
            elseif ($Seconds -gt 0) {
                $now = [int][Math]::Ceiling(($end - (Get-Date)).TotalSeconds)
                if ($now -ne $shown) { $redraw = $true } else { Start-Sleep -Milliseconds 100 }
            }
            else { Start-Sleep -Milliseconds 100 }
        }
    }
    }
    finally { try { [Console]::CursorVisible = $true } catch { } }
}

$selected = $null
while (-not $selected) {
    # numbers follow the order; "update all" is always the last numbered item
    $mainItems = @(
        @{ Id = 'systems'; Text = 'Скачать/Обновить кастомные системы' }
        @{ Id = 'theme';   Text = 'Скачать/Обновить тему "Ckau-Book"' }
        @{ Id = 'addons';  Text = 'Скачать/Обновить аддоны для темы' }
    )
    if ($env:CKAU_PACK_URL) { $mainItems += @{ Id = 'pack'; Text = 'Скачать/Обновить биосы' } }
    $mainItems += @{ Id = 'settings'; Text = 'Настройка обновлений' }
    $mainItems += @{ Id = 'all'; Text = 'Обновить всё' }
    for ($k = 0; $k -lt $mainItems.Count; $k++) { $mainItems[$k].Key = [string]($k + 1) }
    $defaultIndex = $mainItems.Count - 1
    $mainItems += @{ Key = '0'; Id = 'exit'; Text = 'Выход' }
    switch (Select-Item 'CKAU UPDATE' $mainItems $defaultIndex 30) {
        'all' {
            $plan = @('systems', 'theme', '4k', 'video')
            if ($env:CKAU_PACK_URL) { $plan += 'pack' }
            $plan = @($plan | Where-Object { $script:Enabled[$_] })
            if ($plan.Count -eq 0) { Write-Host; Write-Host '  Всё отключено в настройке обновлений, включите нужные пункты.' -ForegroundColor Yellow; Start-Sleep -Seconds 3 }
            else { $selected = $plan }
        }
        'settings' {
            $def = 0
            while ($true) {
                $names = [ordered]@{ systems = 'Кастомные системы'; theme = 'Тема "Ckau-Book"'; '4k' = 'Аддон 4K-изображений'; video = 'Аддон HD-видео' }
                if ($env:CKAU_PACK_URL) { $names['pack'] = 'Биосы' }
                $setItems = @(); $n2 = 0
                foreach ($key in $names.Keys) {
                    $n2++
                    $on = [bool]$script:Enabled[$key]
                    $setItems += @{ Key = [string]$n2; Id = $key; Text = 'Обновление: ' + $names[$key]; Mark = $(if ($on) { '[ Вкл ]' } else { '[ Выкл ]' }); On = $on }
                }
                $setItems += @{ Key = '0'; Id = 'back'; Text = 'Назад' }
                $r = Select-Item 'НАСТРОЙКА ОБНОВЛЕНИЙ' $setItems $def 0 'Настройки применяются к пункту «Обновить всё». Выбор пункта включает или выключает его.'
                if ($r -eq 'back') { break }
                $script:Enabled[$r] = -not $script:Enabled[$r]
                Save-UpdateSettings
                $def = [array]::IndexOf(@($names.Keys), $r)
            }
        }
        'pack'    { $selected = @('pack') }
        'systems' { $selected = @('systems') }
        'theme'   { $selected = @('theme') }
        'exit'    { Focus-Es; exit 0 }
        'addons' {
            $addonItems = @(
                @{ Key = '1'; Id = '4k';    Text = '4K-изображения систем (около 860 МБ)' }
                @{ Key = '2'; Id = 'video'; Text = 'HD-видео (около 2,6 ГБ)' }
                @{ Key = '3'; Id = 'both';  Text = 'Оба аддона' }
                @{ Key = '0'; Id = 'back';  Text = 'Назад' }
            )
            switch (Select-Item 'АДДОНЫ' $addonItems 2 0) {
                '4k'    { $selected = @('4k') }
                'video' { $selected = @('video') }
                'both'  { $selected = '4k', 'video' }
            }
        }
    }
}

$jobs = @{
    systems = @{ Title = 'Кастомные системы'; Name = 'systems'; Repo = $env:CKAU_SYSTEMS_REPO; Branch = $env:CKAU_SYSTEMS_BRANCH
                 Prefix = '.emulationstation/'; Filter = 'es_systems_*.cfg'; Dest = $EsDir; CheckXml = $true }
    theme   = @{ Title = 'Тема Ckau-Book'; Name = 'theme'; Repo = $env:CKAU_THEME_REPO; Branch = $env:CKAU_THEME_BRANCH
                 Prefix = ''; Dest = (Join-Path $Themes 'ckau-book') }
    cores   = @{ Title = 'Ядра для систем'; Name = 'cores'; Repo = $env:CKAU_SYSTEMS_REPO; Branch = $env:CKAU_SYSTEMS_BRANCH
                 Prefix = 'cores/'; Filter = '*.dll'; Dest = (Join-Path $Root 'emulators\retroarch\cores'); Optional = $true }
    # .info files lie next to the .dll in the repository and go to the RetroArch info folder
    coresinfo = @{ Title = 'Описания ядер (.info)'; Name = 'cores-info'; Repo = $env:CKAU_SYSTEMS_REPO; Branch = $env:CKAU_SYSTEMS_BRANCH
                 Prefix = 'cores/'; Filter = '*.info'; Dest = (Join-Path $Root 'emulators\retroarch\info'); Optional = $true; Quiet = $true }
    '4k'    = @{ Title = '4K-изображения'; Name = 'addon-4k'; Repo = $env:CKAU_4K_REPO; Branch = $env:CKAU_4K_BRANCH
                 Prefix = 'ckau-book-addons/'; Dest = (Join-Path $Themes 'ckau-book-addons') }
    video   = @{ Title = 'HD-видео'; Name = 'addon-video'; Repo = $env:CKAU_VIDEO_REPO; Branch = $env:CKAU_VIDEO_BRANCH
                 Prefix = 'ckau-book-addons/'; Dest = (Join-Path $Themes 'ckau-book-addons') }
}

$errors = 0
$count = @($selected).Count
$n = 0
foreach ($id in $selected) {
    $n++
    $job = if ($id -eq 'pack') { @{ Title = 'Биосы' } } else { $jobs[$id] }
    try { if ($id -eq 'pack') { Install-Pack "$n/$count" } else { Sync-Folder @job -Step "$n/$count" } }
    catch {
        $errors++
        $script:Report += , @{ Title = $job.Title; Done = 0; Removed = 0; Kept = 0; Skipped = 0; Error = $_.Exception.Message }
        Write-Host "  Ошибка: $($_.Exception.Message)" -ForegroundColor Red
    }
    if ($id -eq 'theme') {
        $last = $script:Report[-1]
        if ($last -and -not $last.Error -and $last.Done -gt 0) {
            try {
                $res = Set-EsSettings @(
                    @{ Type = 'string'; Name = 'ThemeSet'; Value = 'ckau-book' }
                    @{ Type = 'bool'; Name = 'EnableSounds'; Value = 'true' }
                    @{ Type = 'bool'; Name = 'IgnoreLeadingArticles'; Value = 'true' }
                )
                if ($res -eq 'ok') {
                    $script:ThemeSelected = $true
                    Write-Host '  В настройках EmulationStation: тема ckau-book, звуки и игнор артиклей включены' -ForegroundColor Green
                }
                else { Write-Host "  Тему в настройках выбрать не удалось: $res" -ForegroundColor Yellow }
            }
            catch { Write-Host "  Тему в настройках выбрать не удалось: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
    }
    if ($id -eq 'systems') {
        # cores for the custom systems come from the cores folder of the same repository
        foreach ($cid in 'cores', 'coresinfo') {
            try { $coreJob = $jobs[$cid]; Sync-Folder @coreJob -Step '' }
            catch {
                $errors++
                $script:Report += , @{ Title = $jobs[$cid].Title; Done = 0; Removed = 0; Kept = 0; Skipped = 0; Error = $_.Exception.Message }
                Write-Host "  Ошибка: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        try { Install-CustomCfgs }
        catch { $errors++; Write-Host "  Ошибка: $($_.Exception.Message)" -ForegroundColor Red }
    }
}

# summary
Show-Step '' 'ИТОГ'
$sumDone = 0; $sumRemoved = 0; $sumKept = 0; $sumSkipped = 0
foreach ($r in $script:Report) {
    if ($r.Error) { Write-Host ("  ОШИБКА  {0}: {1}" -f $r.Title, $r.Error) -ForegroundColor Red; continue }
    $sumDone += $r.Done; $sumRemoved += $r.Removed; $sumKept += $r.Kept; $sumSkipped += $r.Skipped
    if ($r.Done -or $r.Removed) { Write-Host ("  OK      {0}: обновлено {1}, удалено {2}" -f $r.Title, $r.Done, $r.Removed) -ForegroundColor Green }
    else { Write-Host ("  OK      {0}: без изменений" -f $r.Title) -ForegroundColor Gray }
}
Write-Host
Write-Host "  Всего обновлено: $sumDone, удалено: $sumRemoved" -ForegroundColor White
if ($script:CustomApplied) { Write-Host "  Ваших конфигов применено: $($script:CustomApplied)" -ForegroundColor White }
if ($sumKept) { Write-Host "  Оставлено ваших изменённых файлов: $sumKept" -ForegroundColor Yellow }
if ($sumSkipped) { Write-Host "  Пропущено файлов: $sumSkipped" -ForegroundColor Yellow }
Write-Host
if ($errors) { Write-Host "  Завершено с ошибками: $errors. Запустите обновление позже." -ForegroundColor Yellow }
else { Write-Host '  Готово.' -ForegroundColor Green }
if ($script:ThemeSelected) { Write-Host '  Тема в настройках: ckau-book' -ForegroundColor White }
if ($sumDone -or $sumRemoved -or $script:CustomApplied) { Write-Host '  Перезапустите RetroBat, чтобы изменения вступили в силу.' -ForegroundColor Yellow }
Wait-Exit 15
Focus-Es
