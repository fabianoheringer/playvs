#!/usr/bin/env bash
# Instala e registra o runner self-hosted do GitHub Actions (jobs de iOS do playvs) neste Mac.
# Uso:  ./instalar.sh <TOKEN_DE_REGISTRO>      (token gerado pelo Fabiano; vale 1 hora)
#       ./instalar.sh --remover <TOKEN_DE_REMOCAO>
# Rode como o usuário que vai executar os jobs (de preferência um usuário comum dedicado, ex.: "runner"),
# NÃO com sudo. O script pede a senha de administrador só para o pmset (não dormir).
set -euo pipefail

REPO="fabianoheringer/playvs"
LABEL="playvs-ios"
DIR="$HOME/actions-runner-playvs"
FLUTTER_VERSION="3.50.3"

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\033[31mERRO: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "isto só roda em macOS"
[ "$(id -u)" -ne 0 ] || die "não rode com sudo/root; rode como o usuário do runner"

if [ "${1:-}" = "--remover" ]; then
  tok="${2:-}"; [ -n "$tok" ] || die "faltou o token de remoção"
  cd "$DIR"
  ./svc.sh stop || true; ./svc.sh uninstall || true
  ./config.sh remove --token "$tok"
  echo "Runner removido."; exit 0
fi

TOKEN="${1:-}"; [ -n "$TOKEN" ] || die "uso: ./instalar.sh <TOKEN_DE_REGISTRO>"

case "$(uname -m)" in arm64) ARCH=arm64;; x86_64) ARCH=x64;; *) die "arquitetura desconhecida";; esac

say "1/6 Xcode 26 ou mais novo (o TestFlight exige o SDK do iOS 26)"
X=$(ls -d /Applications/Xcode_2[6-9]*.app /Applications/Xcode.app 2>/dev/null | sort -V | tail -1 || true)
[ -n "$X" ] || die "Xcode não encontrado em /Applications. Instale o Xcode 26+ pela App Store ou developer.apple.com e rode de novo."
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$X/Contents/Info.plist")
case "$VER" in 2[6-9]*|[3-9][0-9]*) ;; *) die "Xcode $VER é antigo; precisa do 26 ou mais novo";; esac
echo "Xcode $VER em $X"
echo "(vai pedir a senha de administrador)"
sudo xcode-select -s "$X/Contents/Developer"
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch || true
xcodebuild -downloadPlatform iOS || true   # SDK/simulador do iOS, se faltar

say "2/6 Homebrew e ferramentas (git, cmake, cocoapods)"
if ! command -v brew >/dev/null; then
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
[ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
[ -x /usr/local/bin/brew ] && eval "$(/usr/local/bin/brew shellenv)"
brew install git cmake cocoapods jq || brew upgrade git cmake cocoapods jq || true

say "3/6 Baixando o runner do GitHub Actions"
mkdir -p "$DIR"; cd "$DIR"
REL=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest)
RVER=$(echo "$REL" | jq -r .tag_name | sed 's/^v//')
FILE="actions-runner-osx-$ARCH-$RVER.tar.gz"
URL=$(echo "$REL" | jq -r --arg f "$FILE" '.assets[] | select(.name==$f) | .browser_download_url')
[ -n "$URL" ] || URL="https://github.com/actions/runner/releases/download/v$RVER/$FILE"
if [ ! -f ./config.sh ]; then
  curl -fsSL -o "$FILE" "$URL"
  SUM=$(echo "$REL" | jq -r .body | grep -A0 -i "osx-$ARCH" | grep -oE '[a-f0-9]{64}' | head -1 || true)
  if [ -n "$SUM" ]; then
    echo "$SUM  $FILE" | shasum -a 256 -c - || die "checksum do runner não confere"
  else
    echo "aviso: checksum não encontrado nas notas da versão; seguindo sem conferir"
  fi
  tar xzf "$FILE"; rm -f "$FILE"
fi

say "4/6 Registrando no repositório $REPO (rótulo: $LABEL)"
./config.sh --unattended --replace \
  --url "https://github.com/$REPO" --token "$TOKEN" \
  --name "mac-mini-$(hostname -s)" --labels "$LABEL" --work _work

say "5/6 Rodando como serviço (inicia no login e reinicia sozinho)"
./svc.sh install || true
./svc.sh start
./svc.sh status || true

say "6/6 Não dormir"
sudo pmset -a sleep 0 disksleep 0 displaysleep 10 autorestart 1 womp 1 || true
sudo systemsetup -setrestartfreeze on 2>/dev/null || true
pmset -g | grep -E "^ *(sleep|disksleep|autorestart)" || true

cat <<MSG

Pronto. Falta só (uma vez, em Ajustes do Sistema):
  - Usuários e Grupos > Login automático: ativar para este usuário (o serviço do runner só sobe depois do login).
  - Ajustes > Compartilhamento: ativar "Login Remoto" (SSH) para suporte, se quiser.
  - Ajustes > Rede/Wi-Fi: deixar ligado; Bloqueio de tela pode ficar ativo (o serviço continua).
Confira em https://github.com/$REPO/settings/actions/runners : o runner deve aparecer "Idle" (verde).
MSG
