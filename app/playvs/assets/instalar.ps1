# Troca os arquivos do playvs pela versão nova (spec 0005, R8, R9 e R14). O app grava este
# script em %LOCALAPPDATA%\playvs\atualizacoes, abre com o PowerShell e sai. O script não mexe em
# %APPDATA%\playvs (setlists, músicas e mix): ele nem recebe esse caminho.
#
# 1. Espera o app fechar (até 60 s).
# 2. Guarda em -BackupDir os arquivos da pasta do app que o pacote novo vai trocar.
# 3. Copia o pacote novo por cima da pasta do app, sem apagar o que não é do pacote.
# 4. Abre o app novo e espera -WaitSeconds; se ele morreu com erro, volta a anterior e a abre.
param(
  [Parameter(Mandatory = $true)] [int] $AppPid,
  [Parameter(Mandatory = $true)] [string] $NewDir,
  [Parameter(Mandatory = $true)] [string] $AppDir,
  [Parameter(Mandatory = $true)] [string] $BackupDir,
  [string] $Exe = 'playvs.exe',
  [int] $WaitSeconds = 20,
  [string] $LogFile = ''
)
$ErrorActionPreference = 'Stop'

function Log([string] $msg) {
  $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg"
  Write-Host $line
  if ($LogFile) { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 }
}

# Copia um arquivo com novas tentativas (antivírus ou o Windows ainda segurando o arquivo).
function Copy-WithRetry([string] $from, [string] $to) {
  $parent = Split-Path -Parent $to
  if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  for ($i = 1; ; $i++) {
    try { Copy-Item -LiteralPath $from -Destination $to -Force; return }
    catch {
      if ($i -ge 20) { throw }
      Start-Sleep -Milliseconds 500
    }
  }
}

# Caminhos relativos dos arquivos de uma pasta.
function Get-RelativeFiles([string] $root) {
  $full = (Resolve-Path -LiteralPath $root).ProviderPath.TrimEnd('\', '/')
  Get-ChildItem -LiteralPath $full -Recurse -Force -File | ForEach-Object {
    $_.FullName.Substring($full.Length).TrimStart('\', '/')
  }
}

function Copy-Files([string] $fromRoot, [string] $toRoot, [string[]] $files) {
  foreach ($rel in $files) { Copy-WithRetry (Join-Path $fromRoot $rel) (Join-Path $toRoot $rel) }
}

function Start-App([string] $why) {
  $path = Join-Path $AppDir $Exe
  Log "abrindo $path ($why)"
  $proc = Start-Process -FilePath $path -WorkingDirectory $AppDir -PassThru
  $null = $proc.Handle  # guarda o handle para ler o ExitCode depois
  return $proc
}

try {
  Log "atualização: pacote $NewDir -> $AppDir"

  $old = Get-Process -Id $AppPid -ErrorAction SilentlyContinue
  if ($old) {
    Log "esperando o app (pid $AppPid) fechar"
    $old | Wait-Process -Timeout 60 -ErrorAction SilentlyContinue
    if (Get-Process -Id $AppPid -ErrorAction SilentlyContinue) {
      Log 'ERRO: o app não fechou em 60 s; nada foi trocado'
      exit 2
    }
  }

  $newFiles = @(Get-RelativeFiles $NewDir)
  if ($newFiles.Count -eq 0) { throw "pacote vazio em $NewDir" }

  # 2. Cópia de segurança só do que vai ser trocado.
  if (Test-Path -LiteralPath $BackupDir) { Remove-Item -LiteralPath $BackupDir -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
  $replaced = @($newFiles | Where-Object { Test-Path -LiteralPath (Join-Path $AppDir $_) -PathType Leaf })
  Copy-Files $AppDir $BackupDir $replaced
  Log "cópia de segurança: $($replaced.Count) arquivos em $BackupDir"

  # 3. Troca.
  try {
    Copy-Files $NewDir $AppDir $newFiles
  } catch {
    Log "ERRO na cópia: $($_.Exception.Message); voltando a versão anterior"
    Copy-Files $BackupDir $AppDir $replaced
    Start-App 'versão anterior, depois de erro na cópia' | Out-Null
    exit 3
  }
  Log "versão nova copiada: $($newFiles.Count) arquivos"

  # 4. Abre e confere que continua aberta.
  $p = Start-App 'versão nova'
  $deadline = (Get-Date).AddSeconds($WaitSeconds)
  while ((Get-Date) -lt $deadline -and -not $p.HasExited) { Start-Sleep -Milliseconds 250 }
  if ($p.HasExited -and $p.ExitCode -ne 0) {
    Log "ERRO: a versão nova fechou com código $($p.ExitCode) em menos de $WaitSeconds s; voltando a anterior"
    Copy-Files $BackupDir $AppDir $replaced
    Start-App 'versão anterior, depois de falha da nova' | Out-Null
    exit 4
  }
  Log 'ok: versão nova aberta'
  exit 0
} catch {
  Log "ERRO: $($_.Exception.Message)"
  exit 1
}
