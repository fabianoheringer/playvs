#!/usr/bin/env python3
"""Gera os MP3 de teste da importação (spec 0004, R33 e A31) e o mp3_fixtures.h.

Sinais sintéticos (nada com direitos autorais), codificados pelo LAME com a marca Info/LAME, que
guarda o atraso e o enchimento do codificador. Precisa do ffmpeg com libmp3lame:

    python3 app/native/tests/mp3/gerar_mp3.py

O .h fica no repositório (os testes não dependem do ffmpeg nem do Git LFS, que o CI não baixa).
"""
import math
import os
import struct
import subprocess
import tempfile

AQUI = os.path.dirname(os.path.abspath(__file__))


def lombada(n, centro, largura=32, amp=0.8):
    """Pulso curto em janela de Hann: tem banda limitada e sobrevive ao MP3 com o pico no lugar."""
    v = [0.0] * n
    for k in range(largura + 1):
        i = centro - largura // 2 + k
        v[i] = amp * 0.5 * (1 - math.cos(2 * math.pi * k / largura))
    return v


def grava_wav16(caminho, taxa, canais):
    quadros = len(canais[0])
    dados = bytearray()
    for i in range(quadros):
        for c in canais:
            dados += struct.pack('<h', max(-32767, min(32767, round(c[i] * 32767))))
    with open(caminho, 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', 36 + len(dados)) + b'WAVE')
        f.write(b'fmt ' + struct.pack('<IHHIIHH', 16, 1, len(canais), taxa, taxa * 2 * len(canais), 2 * len(canais), 16))
        f.write(b'data' + struct.pack('<I', len(dados)) + dados)


def codifica(wav, kbps, extra):
    mp3 = wav[:-4] + '.mp3'
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', wav, '-c:a', 'libmp3lame', '-b:a', f'{kbps}k', *extra, mp3],
                   check=True)
    with open(mp3, 'rb') as f:
        return f.read()


def main():
    arquivos = {}
    with tempfile.TemporaryDirectory() as tmp:
        # 44,1 kHz estéreo, 0,5 s: seno de 1 kHz na esquerda, pulso no meio (quadro 11025) na direita.
        n = 22050
        esq = [0.5 * math.sin(2 * math.pi * 1000 * i / 44100) for i in range(n)]
        dir_ = lombada(n, 11025)
        grava_wav16(os.path.join(tmp, 'estereo441.wav'), 44100, [esq, dir_])
        arquivos['kEstereo441'] = codifica(os.path.join(tmp, 'estereo441.wav'), 192, ['-joint_stereo', '0'])
        # 48 kHz mono, 0,25 s: pulso no quadro 6000.
        grava_wav16(os.path.join(tmp, 'mono48.wav'), 48000, [lombada(12000, 6000)])
        arquivos['kMono48'] = codifica(os.path.join(tmp, 'mono48.wav'), 96, [])

    linhas = [
        '// Gerado por gerar_mp3.py (não editar à mão). MP3 sintéticos do LAME para os testes da',
        '// importação de MP3 (spec 0004, R33 e A31).',
        '#pragma once',
        '#include <cstddef>',
        '',
        'namespace playvs_test::mp3 {',
        '',
        '// kEstereo441: 44,1 kHz, estéreo, 22050 quadros; esquerda = seno de 1 kHz (amplitude 0,5),',
        '// direita = pulso de Hann (32 amostras, pico 0,8) centrado no quadro 11025.',
        '// kMono48: 48 kHz, mono, 12000 quadros; pulso igual centrado no quadro 6000.',
    ]
    for nome, dados in arquivos.items():
        linhas.append(f'inline constexpr unsigned char {nome}[] = {{')
        for i in range(0, len(dados), 20):
            linhas.append('    ' + ', '.join(f'0x{b:02x}' for b in dados[i:i + 20]) + ',')
        linhas.append('};')
        linhas.append(f'inline constexpr std::size_t {nome}Size = sizeof({nome});')
        linhas.append('')
    linhas.append('}  // namespace playvs_test::mp3')
    with open(os.path.join(AQUI, 'mp3_fixtures.h'), 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(linhas) + '\n')


if __name__ == '__main__':
    main()
