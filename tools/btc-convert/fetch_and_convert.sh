#!/usr/bin/env bash
# Baixa o checkpoint do BTC numa versão fixa, confere o SHA-256, converte para o formato do playvs
# e confere o SHA-256 do resultado (o mesmo fixado em app/playvs/lib/model/chord_weights.dart).
# Uso: tools/btc-convert/fetch_and_convert.sh <saída btc-large-v1.bin>
# Precisa de curl e python3 (o numpy é instalado num venv temporário se faltar).
set -euo pipefail
out="$1"
here="$(cd "$(dirname "$0")" && pwd)"
commit=2682317be668032e6e4b269ded36adaa2ad57df0
pt_sha=1673d23f8f9a55ae7f9e8b80a51da616debb22675b8d8b67ea6ce0ef37b0ab51
bin_sha=92cc037e338bd77b32720768282f694882865f06b44c31cc9d1b047473fcb7d5
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/btc.pt" \
  "https://raw.githubusercontent.com/jayg996/BTC-ISMIR19/$commit/test/btc_model_large_voca.pt"
echo "$pt_sha  $tmp/btc.pt" | sha256sum -c -
py=python3
if ! python3 -c 'import numpy' 2>/dev/null; then
  python3 -m venv "$tmp/venv"
  "$tmp/venv/bin/pip" install -q numpy
  py="$tmp/venv/bin/python"
fi
"$py" -I "$here/convert.py" "$tmp/btc.pt" "$out"
echo "$bin_sha  $out" | sha256sum -c -
