# Tether click helper for DaVinci Resolve (by vizion1y - coded with Claude).
# Alt+click a node: selects its linked group. Ctrl/Shift+click: lets Combine switch off when the group is left.
# Resolve starts this (Fusion\Scripts\tether-click.scriptlib) with its own process id; it ends with that Resolve.
# The work is in TetherClick.cs next to this file.
param([int]$ResolvePid = 0, [string]$Log = '')
$ErrorActionPreference = 'Stop'
if (-not $ResolvePid) { exit }
$mutex = New-Object System.Threading.Mutex($false, 'Local\TetherClick')
if (-not $mutex.WaitOne(0)) { exit }       # already running
Add-Type -Path (Join-Path $PSScriptRoot 'TetherClick.cs') -ReferencedAssemblies System.Windows.Forms
if ($Log) { [Tether.Click]::LogPath = $Log }      # troubleshooting: -Log <file> writes each click it sees
[Tether.Click]::Run($ResolvePid)
