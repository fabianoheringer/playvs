# Teste do instalador da atualização (spec 0005, A5), no CI Windows com o Windows PowerShell 5.1:
#   powershell -NoProfile -ExecutionPolicy Bypass -File app\tools\test_instalar.ps1
# Monta uma pasta de app falsa com "exe" de mentira (compilados aqui com Add-Type) e confere:
#  1. a troca, a cópia de segurança e que um arquivo que não é do pacote fica;
#  2. a volta para a versão anterior quando a nova morre com erro antes do prazo.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '..\playvs\assets\instalar.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ("playvs-instalar-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$failures = 0

function Assert([bool] $cond, [string] $what) {
  if ($cond) { Write-Host "ok   $what" } else { Write-Host "FALHA $what"; $script:failures++ }
}

# Exe que sai com o código dado (e grava um marcador para sabermos que abriu).
function New-FakeExe([string] $path, [int] $code) {
  $src = "public static class P { public static int Main() { System.IO.File.AppendAllText(System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory, ""abriu.txt""), ""$code\n""); return $code; } }"
  Add-Type -TypeDefinition $src -OutputAssembly $path -OutputType ConsoleApplication
}

$exeOk = Join-Path $root 'ok.exe'
$exeBad = Join-Path $root 'ruim.exe'
New-FakeExe $exeOk 0
New-FakeExe $exeBad 3

function New-Case([string] $name, [string] $newExe) {
  $app = Join-Path $root "$name\app"
  $new = Join-Path $root "$name\nova"
  New-Item -ItemType Directory -Force -Path $app, $new, (Join-Path $new 'data') | Out-Null
  Copy-Item $exeOk (Join-Path $app 'playvs.exe')
  Set-Content -LiteralPath (Join-Path $app 'playvs_bridge.dll') -Value 'velha'
  Set-Content -LiteralPath (Join-Path $app 'minhas-notas.txt') -Value 'do testador'
  Copy-Item $newExe (Join-Path $new 'playvs.exe')
  Set-Content -LiteralPath (Join-Path $new 'playvs_bridge.dll') -Value 'nova'
  Set-Content -LiteralPath (Join-Path $new 'data\app.so') -Value 'nova'
  # Script com BOM, como o app grava.
  $s = Join-Path $root "$name\instalar.ps1"
  $text = [IO.File]::ReadAllText($script)
  [IO.File]::WriteAllText($s, $text, (New-Object System.Text.UTF8Encoding($true)))
  # "App aberto": um processo que fecha em 2 s.
  $fake = Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 2' -PassThru -WindowStyle Hidden
  return @{ App = $app; New = $new; Backup = (Join-Path $root "$name\anterior"); Script = $s; Pid = $fake.Id; Log = (Join-Path $root "$name\instalar.log") }
}

function Invoke-Installer($c) {
  $p = Start-Process powershell -Wait -PassThru -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $c.Script,
    '-AppPid', $c.Pid, '-NewDir', $c.New, '-AppDir', $c.App, '-BackupDir', $c.Backup,
    '-WaitSeconds', 4, '-LogFile', $c.Log)
  if (Test-Path $c.Log) { Get-Content $c.Log | ForEach-Object { Write-Host "     | $_" } }
  return $p.ExitCode
}

try {
  # 1. Troca boa.
  $c = New-Case 'boa' $exeOk
  $code = Invoke-Installer $c
  Assert ($code -eq 0) "troca boa sai com 0 (saiu $code)"
  Assert ((Get-Content (Join-Path $c.App 'playvs_bridge.dll')) -eq 'nova') 'a DLL nova está na pasta do app'
  Assert (Test-Path (Join-Path $c.App 'data\app.so')) 'subpasta nova copiada'
  Assert ((Get-Content (Join-Path $c.App 'minhas-notas.txt')) -eq 'do testador') 'arquivo do testador continua'
  Assert ((Get-Content (Join-Path $c.Backup 'playvs_bridge.dll')) -eq 'velha') 'cópia de segurança tem a DLL velha'
  Assert (-not (Test-Path (Join-Path $c.Backup 'minhas-notas.txt'))) 'a cópia de segurança só leva o que foi trocado'
  Assert (Test-Path (Join-Path $c.App 'abriu.txt')) 'a versão nova abriu'
  Assert ((Get-Content $c.Log -Raw) -match 'ok: versão nova aberta') 'log com acentos legível (BOM)'

  # 2. Versão nova morre com erro: volta a anterior.
  $c = New-Case 'ruim' $exeBad
  $code = Invoke-Installer $c
  Start-Sleep -Seconds 2
  Assert ($code -eq 4) "versão ruim sai com 4 (saiu $code)"
  Assert ((Get-Content (Join-Path $c.App 'playvs_bridge.dll')) -eq 'velha') 'a DLL velha voltou'
  $opened = @(Get-Content (Join-Path $c.App 'abriu.txt'))
  Assert ($opened -contains '3' -and $opened -contains '0') "abriu a nova (3) e depois a anterior (0): $($opened -join ',')"
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures -gt 0) { Write-Host "$failures falha(s)"; exit 1 }
Write-Host 'instalador ok'
