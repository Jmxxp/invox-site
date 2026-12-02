# Use o Godot do INVOX e um checkout do jogo com os recursos importados.
# Exemplo: .\scripts\render-catalog-previews.ps1 -GameRoot C:\INVOX -Godot C:\Godot\Godot_console.exe -Snapshot C:\Temp\catalogue.json
# O snapshot é um array JSON com id, slot e nativeId ou native_id. Sem snapshot,
# são usadas as definições locais. O render usa uma janela GPU minimizada.
param(
    [Parameter(Mandatory)] [string] $GameRoot,
    [Parameter(Mandatory)] [string] $Godot,
    [string] $Snapshot = '-',
    [string] $Output = (Join-Path $PSScriptRoot '../painel-admin/assets/catalog-previews'),
    [string] $Report = '',
    [string] $WorkDir = (Join-Path ([System.IO.Path]::GetTempPath()) ('invox-catalog-' + [Guid]::NewGuid().ToString('N')))
)

$ErrorActionPreference = 'Stop'
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$Godot = (Resolve-Path -LiteralPath $Godot).Path
if ($Snapshot -ne '-') { $Snapshot = (Resolve-Path -LiteralPath $Snapshot).Path }
$null = New-Item -ItemType Directory -Path $WorkDir -Force
$WorkDir = (Resolve-Path -LiteralPath $WorkDir).Path
$Project = Join-Path $WorkDir 'project'
if (Test-Path -LiteralPath $Project) { throw 'Use uma pasta de trabalho nova para cada geração.' }
if (!$Report) { $Report = Join-Path $WorkDir 'previews-report.json' }
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$Report = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Report)

$Cache = Join-Path $Project '.godot'
$null = New-Item -ItemType Directory -Path $Cache -Force
foreach ($Name in @('addons', 'assets', 'data', 'resources', 'runtime', 'scenes', 'scripts', 'shaders', 'third_party')) {
    $Source = Join-Path $GameRoot $Name
    if (Test-Path -LiteralPath $Source -PathType Container) {
        $null = New-Item -ItemType Junction -Path (Join-Path $Project $Name) -Target $Source
    }
}
foreach ($Name in @('uid_cache.bin', 'global_script_class_cache.cfg')) {
    $Source = Join-Path $GameRoot ".godot/$Name"
    if (Test-Path -LiteralPath $Source) { Copy-Item -LiteralPath $Source -Destination $Cache }
}
$Imports = Join-Path $GameRoot '.godot/imported'
if (Test-Path -LiteralPath $Imports -PathType Container) {
    $null = New-Item -ItemType Junction -Path (Join-Path $Cache 'imported') -Target $Imports
}
@'
config_version=5

[application]
config/name="INVOX Catalog Art Preview"
config/features=PackedStringArray("4.7", "GL Compatibility")

[display]
window/size/no_focus=true

[rendering]
renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
'@ | Set-Content -LiteralPath (Join-Path $Project 'project.godot') -Encoding UTF8

$Environment = @('APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP', 'INVOX_SETTINGS_PATH')
$Previous = @{}
try {
    foreach ($Name in $Environment) { $Previous[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process') }
    foreach ($Name in @('APPDATA', 'LOCALAPPDATA', 'TEMP', 'TMP')) {
        $Directory = Join-Path $WorkDir $Name
        $null = New-Item -ItemType Directory -Path $Directory -Force
        [Environment]::SetEnvironmentVariable($Name, $Directory, 'Process')
    }
    $env:INVOX_SETTINGS_PATH = Join-Path $WorkDir 'settings.cfg'
    $Renderer = Join-Path $PSScriptRoot 'render-catalog-previews.gd'
    & $Godot --path $Project --audio-driver Dummy --resolution 384x288 --position -1200,-1200 --script $Renderer -- $Snapshot $Output $Report
    if ($LASTEXITCODE -ne 0) { throw "Falha ao gerar parte do catálogo. Consulte $Report." }
    Write-Output "Relatório de miniaturas em $Report."
} finally {
    foreach ($Name in $Environment) { [Environment]::SetEnvironmentVariable($Name, $Previous[$Name], 'Process') }
}
