param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false, $true)
# A UTF-8 continuation byte rendered as a Windows-1252 or Latin-1 character.
$continuations = [Text.Encoding]::GetEncoding(1252).GetString([byte[]](128..191))
$tail = '[\u0080-\u00bf' + [regex]::Escape($continuations) + ']'
# Reject replacement characters, C1 controls and common double-decoding signatures.
# Keep real accented names, degree signs, multiplication and typographic punctuation.
$invalid = [regex]::new('[\ufffd\u0080-\u009f]|\u00ef\u00bb\u00bf|\u00ef\u00bf\u00bd|[\u00c2\u00c3]' +
    $tail + '|[\u00e2\u00e3]' + $tail + '{2}|\u00f0' + $tail + '{3}')
$failed = $false
$count = 0
foreach ($folder in 'src','bridge','defaults','assets') {
    $directory = Join-Path $Root $folder
    if (!(Test-Path -LiteralPath $directory)) { continue }
    foreach ($file in Get-ChildItem -LiteralPath $directory -File -Recurse) {
        if ($file.Extension -notin '.cpp','.cxx','.cc','.h','.hpp','.in','.gd','.ui','.qss','.ts','.json','.tres','.tscn','.rc','.qml','.inc','.svg','.txt','.csv') { continue }
        ++$count
        try {
            $text = $utf8.GetString([IO.File]::ReadAllBytes($file.FullName))
        } catch {
            Write-Output "$($file.FullName) is unreadable or is not valid UTF-8."
            $failed = $true
            continue
        }
        if (!$invalid.IsMatch($text)) { continue }
        $line = 0
        foreach ($value in $text.Split([char]10)) {
            ++$line
            if ($invalid.IsMatch($value)) {
                Write-Output "$($file.FullName)($line) possible double-decoded UI text"
                $failed = $true
            }
        }
    }
}
if ($failed -or !$count) { throw 'Check UI source encoding. Save the original text as UTF-8.' }
Write-Output "Checked $count Creation Kit text sources."
