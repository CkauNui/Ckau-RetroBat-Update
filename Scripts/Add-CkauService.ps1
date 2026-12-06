# Restores the .menu file, the picture and the gamelist.xml entry in system\es_menu
$ErrorActionPreference = 'Stop'
try {
    $base   = Split-Path -Parent $PSScriptRoot                      # emulators\ckau
    $root   = Split-Path -Parent (Split-Path -Parent $base)         # RetroBat
    $esMenu = Join-Path $root 'system\es_menu'
    $media  = Join-Path $esMenu 'media'
    $list   = Join-Path $esMenu 'gamelist.xml'
    if (-not (Test-Path -LiteralPath $list)) { throw "не найден $list" }
    New-Item -ItemType Directory -Path $media -Force | Out-Null

    Copy-Item -LiteralPath (Join-Path $base 'ckau-retrobat-update.menu') -Destination $esMenu -Force
    Copy-Item -LiteralPath (Join-Path $base 'ckau-retrobat-update-logo.png') -Destination $media -Force
    Copy-Item -LiteralPath (Join-Path $base 'ckau-retrobat-update-fanart.jpg') -Destination $media -Force

    # gamepad profile for PadToKey (optional)
    $keys = Join-Path $base 'ckau-retrobat-update.keys'
    if (Test-Path -LiteralPath $keys) { Copy-Item -LiteralPath $keys -Destination $esMenu -Force }

    $entry = @'
	<game>
		<path>./ckau-retrobat-update.menu</path>
		<name>.Ckau Update Service.</name>
		<desc>Скрипт обновления контента: темы Ckau-Book, аддонов, кастомных систем, биосов</desc>
		<image>./media/ckau-retrobat-update-logo.png</image>
		<marquee>./media/ckau-retrobat-update-logo.png</marquee>
		<fanart>./media/ckau-retrobat-update-fanart.jpg</fanart>
		<rating>0</rating>
		<releasedate />
		<developer>Ckau</developer>
		<publisher>Скай</publisher>
		<genre>Script</genre>
		<playcount />
		<lastplayed />
		<gametime />
		<lang>ru</lang>
		<region>ru</region>
	</game>
'@

    # UTF-8 with or without BOM; invalid bytes stop the script instead of being damaged
    $bytes  = [IO.File]::ReadAllBytes($list)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $utf8   = New-Object System.Text.UTF8Encoding($false, $true)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text   = $utf8.GetString($bytes, $offset, $bytes.Length - $offset)

    # remove an old copy of our block (playcount etc. are reset)
    $pattern = '(?s)[ \t]*<game\b(?:(?!</game>).)*?<path>\./ckau-retrobat-update\.menu</path>(?:(?!</game>).)*?</game>[ \t]*(\r?\n)?'
    $text = [regex]::Replace($text, $pattern, '')
    $at = $text.LastIndexOf('</gameList>')
    if ($at -lt 0) { throw 'в gamelist.xml нет </gameList>' }
    $text = $text.Insert($at, $entry.TrimEnd() + "`r`n")
    $null = [xml]$text                                              # must stay valid XML
    Copy-Item -LiteralPath $list -Destination "$list.ckau.bak" -Force

    $output = $utf8.GetBytes($text)
    # the BOM is written explicitly: GetPreamble() is empty for UTF8Encoding($false)
    if ($hasBom) { $output = [byte[]](@(0xEF, 0xBB, 0xBF) + $output) }
    [IO.File]::WriteAllBytes($list, $output)
    Write-Host 'Пункт меню проверен.'
}
catch {
    Write-Host "Не удалось добавить пункт меню: $($_.Exception.Message)" -ForegroundColor Yellow
}