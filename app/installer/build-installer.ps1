# Compila o playvs-setup-X.Y.Z.exe com o Inno Setup 6 (spec 0005, ADR-007).
#   powershell -ExecutionPolicy Bypass -File app\installer\build-installer.ps1 -Version 0.3.1 `
#     -SourceDir app\playvs\build\windows\x64\runner\Release -OutDir .
# Instala o Inno Setup pelo Chocolatey se ele não estiver na máquina.
param(
  [Parameter(Mandatory = $true)] [string] $Version,
  [Parameter(Mandatory = $true)] [string] $SourceDir,
  [string] $OutDir = '.'
)
$ErrorActionPreference = 'Stop'
$iscc = (Get-Command iscc.exe -ErrorAction SilentlyContinue).Source
if (-not $iscc) {
  foreach ($c in "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") {
    if (Test-Path $c) { $iscc = $c; break }
  }
}
if (-not $iscc) {
  choco install innosetup -y --no-progress | Out-Host
  $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
}
if (-not (Test-Path $iscc)) { throw "não achei o ISCC.exe do Inno Setup 6" }
$src = (Resolve-Path $SourceDir).ProviderPath
if (-not (Test-Path (Join-Path $src 'playvs.exe'))) { throw "não há playvs.exe em $src" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$out = (Resolve-Path $OutDir).ProviderPath
& $iscc "/DAppVersion=$Version" "/DSourceDir=$src" "/O$out" (Join-Path $PSScriptRoot 'playvs.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC falhou ($LASTEXITCODE)" }
$setup = Join-Path $out "playvs-setup-$Version.exe"
if (-not (Test-Path $setup)) { throw "o ISCC não gerou $setup" }
Write-Host "Pronto: $setup"
