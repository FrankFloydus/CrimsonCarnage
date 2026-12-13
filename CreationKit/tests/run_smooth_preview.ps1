# Run from a MinGW/Qt shell. Uses the regular Kit build directory and the installed engine.
param(
    [string]$Qt = 'C:\Qt\6.11.1\mingw_64',
    [string]$Level = 'res://scenes/levels/frontiera.tscn',
    [double]$X = -63, [double]$Z = -63, [int]$CellSize = 125,
    [double]$FrameBudgetMs = 16.67,
    [switch]$CellBorders
)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path "$PSScriptRoot/../..").Path
$engine = (Resolve-Path "$project/../DreadEngine.exe").Path
$build = (Resolve-Path "$project/CreationKit/build").Path
$session = Join-Path $build ("smooth-" + [guid]::NewGuid().ToString('N'))
$hostExe = Join-Path $build 'smooth_preview_host.exe'
$env:PATH = "$Qt\bin;$env:PATH"
$env:QT_PLUGIN_PATH = "$Qt/plugins"
& g++ -std=c++17 -DQT_WIDGETS_LIB -DQT_GUI_LIB -DQT_NO_DEBUG -I"$Qt/include" -I"$Qt/include/QtCore" -I"$Qt/include/QtWidgets" -I"$Qt/include/QtGui" "$PSScriptRoot/smooth_preview_host.cpp" -L"$Qt/lib" -lQt6Widgets -lQt6Gui -lQt6Core -o $hostExe
if ($LASTEXITCODE) {throw "Cannot build the hidden preview host."}
New-Item $session -ItemType Directory | Out-Null
Write-Output "Session $session"
$config = @{cell_borders=$CellBorders.IsPresent;brush_overlay="compact";cell=@{cell_size=$CellSize;world_x=$X;world_z=$Z}; time_default=$false; time_minutes=679; weather="res://addons/dynamic_sky/presets/clear.tres"}
[IO.File]::WriteAllText("$session/preview_environment.json", ($config | ConvertTo-Json -Compress))
& $hostExe $engine $project $session $Level
if ($LASTEXITCODE -or (Select-String -Path "$session/probe.log" -Pattern '^(SCRIPT ERROR|ERROR):' -Quiet)) {
    Get-Content "$session/probe.log" -Tail 15
    throw "Preview failed. Inspect probe.log."
}
$rows = Import-Csv "$session/frames.csv"
$frames = @($rows | Where-Object {$_.phase -notin @('startup','settle','paint_settle')})
$downs = @($frames | Where-Object {$_.phase -eq 'stress' -and $_.action -eq 'down'} | ForEach-Object {[int]$_.us} | Sort-Object)
if ($downs.Count -ne 200) {throw "Expected 200 Smooth presses."}
$slow = @($frames | Where-Object {[int]$_.us -gt $FrameBudgetMs * 1000})
$p95 = $downs[189] / 1000
$peak = ($frames | Measure-Object -Property us -Maximum).Maximum / 1000
Write-Output "Smooth P95 $p95 ms, session peak $peak ms, frames over $FrameBudgetMs ms $($slow.Count)/$($frames.Count)"
# Isolated scheduling jitter is reported separately from sustained regressions.
if ($FrameBudgetMs -gt 0 -and ($p95 -gt $FrameBudgetMs -or $peak -gt 100)) {throw "Frame time regression."}
