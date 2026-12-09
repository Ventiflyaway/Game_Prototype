param(
    [string]$Godot = $env:GODOT,
    [string]$ServerUrl = 'ws://127.0.0.1:8765/ws',
    [ValidateSet('lake','wall','stonehenge','alley','castle','dragon','starry')]
    [string]$Scene = 'lake'
)
$ErrorActionPreference = 'Stop'
if (-not $Godot) {
    $command = Get-Command godot4,godot -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $command) { throw 'Pass -Godot C:\path\Godot_v4.6.1-stable_win64.exe, or set GODOT to your Godot 4 executable.' }
    $Godot = $command.Source
}
$project = Join-Path (Split-Path $PSScriptRoot -Parent) 'godot'
& $Godot --path $project -- "--server=$ServerUrl" "--scene=$Scene"
exit $LASTEXITCODE
