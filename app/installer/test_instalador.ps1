# Teste do instalador (spec 0005, A5), no CI Windows depois de compilar o setup:
#   powershell -NoProfile -ExecutionPolicy Bypass -File app\installer\test_instalador.ps1 -Setup <playvs-setup.exe>
# Instala em silêncio numa pasta com espaço que já tem um arquivo do usuário e uma versão "velha",
# confere os arquivos e o log, e desinstala. O [Run] abre o playvs: o teste fecha o que abrir.
param([Parameter(Mandatory = $true)] [string] $Setup)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("playvs instalador " + [Guid]::NewGuid().ToString('N'))
$dir = Join-Path $root 'Desktop\playvs'
$log = Join-Path $root 'instalar.log'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Set-Content -LiteralPath (Join-Path $dir 'playvs_bridge.dll') -Value 'velha'
Set-Content -LiteralPath (Join-Path $dir 'minhas-notas.txt') -Value 'do testador'
$failures = 0
# Start-Process -Wait espera também os filhos (o playvs que o [Run] abre e que não fecha sozinho),
# e o teste travava. Aqui só o próprio processo é esperado, com limite de tempo.
function Run-And-Wait([string] $exe, [string] $arguments, [int] $seconds) {
  $proc = [Diagnostics.Process]::Start($exe, $arguments)
  if (-not $proc.WaitForExit($seconds * 1000)) {
    Write-Host "FALHA $exe não terminou em $seconds s"
    $proc.Kill()
    return -1
  }
  return $proc.ExitCode
}
function Assert([bool] $cond, [string] $what) {
  if ($cond) { Write-Host "ok   $what" } else { Write-Host "FALHA $what"; $script:failures++ }
}

try {
  $code = Run-And-Wait (Resolve-Path $Setup).Path "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS `"/DIR=$dir`" `"/LOG=$log`"" 180
  Assert ($code -eq 0) "setup silencioso sai com 0 (saiu $code)"
  Start-Sleep -Seconds 3
  Get-Process playvs -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dir*" } | ForEach-Object {
    Write-Host "     o setup abriu o playvs (pid $($_.Id)); fechando"
    Stop-Process -Id $_.Id -Force
  }
  Assert (Test-Path (Join-Path $dir 'playvs.exe')) 'playvs.exe instalado na pasta pedida'
  Assert ((Get-Item (Join-Path $dir 'playvs_bridge.dll')).Length -gt 1000) 'a DLL velha foi trocada'
  Assert (Test-Path (Join-Path $dir 'data\flutter_assets')) 'data\flutter_assets instalado'
  Assert ((Get-Content (Join-Path $dir 'minhas-notas.txt')) -eq 'do testador') 'arquivo do testador continua'
  Assert (Test-Path (Join-Path $dir 'unins000.exe')) 'desinstalador presente'
  Assert ((Test-Path $log) -and ((Get-Content $log -Raw) -match 'Installation process succeeded')) 'log do Inno diz que deu certo'

  # O unins000.exe se copia para a pasta temporária e sai na hora; o 2 s abaixo dá tempo da cópia terminar.
  $ucode = Run-And-Wait (Join-Path $dir 'unins000.exe') '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' 120
  Assert ($ucode -eq 0) "desinstalação silenciosa sai com 0 (saiu $ucode)"
  for ($i = 0; $i -lt 30 -and (Test-Path (Join-Path $dir 'playvs.exe')); $i++) { Start-Sleep -Seconds 1 }
  Assert (-not (Test-Path (Join-Path $dir 'playvs.exe'))) 'desinstalar remove o playvs.exe'
  Assert (Test-Path (Join-Path $dir 'minhas-notas.txt')) 'desinstalar não apaga o arquivo do testador'
} finally {
  if (Test-Path $log) { Get-Content $log | Select-Object -Last 15 | ForEach-Object { Write-Host "     | $_" } }
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures -gt 0) { Write-Host "$failures falha(s)"; exit 1 }
Write-Host 'instalador ok'
