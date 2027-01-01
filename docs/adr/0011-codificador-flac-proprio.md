# ADR-011 — Codificador de FLAC próprio, decodificador dr_flac

Status: Aceita em 29/12/2026 · Spec 0016

## Contexto
Os stems vão para a nuvem em FLAC de 24 bits (spec 0016). O app precisa codificar no Windows e no iPad e decodificar ao baixar, sem mexer no motor nem no callback.

## Decisão
- Decodificar com o dr_flac (domínio público ou MIT-0, mesmo repositório e mesmo commit do dr_mp3, um só `.h`).
- Codificar com um codificador próprio pequeno (`app/native/src/flac_writer.cpp`): predição fixa de ordem 0 a 4, estéreo L/R, L/S, S/R ou M/S, Rice com partições, subquadro constante para silêncio. Sem MD5 no cabeçalho (campo zerado = desconhecido, válido no formato).

## Alternativas
- libFLAC (BSD): compressão uns 6% melhor (nível 5), mas é uma dependência a mais para compilar no Windows (MSVC), no iOS e nos sanitizadores, e a conferência do FLAC iria passar por uma biblioteca grande.
- MP3/Opus: rejeitados pelo Fabiano (perda e atraso).

## Consequências
- Sem dependência nova; o mesmo código roda no Windows e no iOS.
- Medido num sinal de 20 s estéreo com ruído de 12 bits: 3,61 MB contra 3,63 MB do `ffmpeg -compression_level 0`, 3,39 MB do nível 5 e 3,33 MB do nível 8. O `ffmpeg` decodifica sem erro de CRC.
- Se a economia ficar abaixo do esperado em música real, trocar o codificador por libFLAC não muda o formato nem o resto do app.
