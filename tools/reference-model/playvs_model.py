#!/usr/bin/env python3
"""Modelo de referência independente do motor (spec 0002, A7 e R10).

Refaz em Python puro, sem usar o código do motor, a conta que o motor faz na renderização
offline: lê o poc-manifest.json e os WAVs, soma estéreo em mono como (E+D)/2, aplica o gainDb
do manifesto e as trocas de ganho com rampa linear de 64 amostras, soma por bus na ordem do
manifesto, limita a +-1 e compara com a saída gravada pelo playvs_a7_render.

Uso: playvs_model.py <pasta com comandos.json e motor.f32> [--tolerance 0.00001]
Sai com 0 se a diferença máxima ficar dentro da tolerância.

Só usa a biblioteca padrão, para rodar em qualquer executor do CI.
"""
import argparse
import array
import json
import math
import os
import struct
import sys

RAMP = 64
CLICK_ROLES = ("click", "guide")


def read_wav(path):
    """Devolve (canais, lista de array('f') por canal) de um WAV PCM 16/24 ou float 32."""
    with open(path, "rb") as f:
        data = f.read()
    if data[0:4] != b"RIFF" or data[8:12] != b"WAVE":
        raise ValueError(path + ": não é RIFF/WAVE")
    pos = 12
    fmt = None
    audio = None
    while pos + 8 <= len(data):
        tag = data[pos:pos + 4]
        size = struct.unpack_from("<I", data, pos + 4)[0]
        body = pos + 8
        if tag == b"fmt ":
            fmt = struct.unpack_from("<HHIIHH", data, body)
        elif tag == b"data":
            audio = data[body:body + size]
        pos = body + size + (size & 1)
    tag, channels, rate, _, align, bits = fmt
    if tag == 0xFFFE:
        tag = struct.unpack_from("<H", data, data.find(b"fmt ") + 8 + 24)[0]
    if rate != 48000:
        raise ValueError(path + ": taxa diferente de 48000")
    frames = len(audio) // align
    audio = audio[:frames * align]
    if tag == 1 and bits == 16:
        ints = array.array("h")
        ints.frombytes(audio)
        scale = 1.0 / 32768.0
    elif tag == 1 and bits == 24:
        # Cada amostra de 3 bytes vira um inteiro de 32 bits deslocado de 8.
        wide = bytearray(len(audio) // 3 * 4)
        wide[1::4] = audio[0::3]
        wide[2::4] = audio[1::3]
        wide[3::4] = audio[2::3]
        ints = array.array("i")
        ints.frombytes(bytes(wide))
        scale = 1.0 / 2147483648.0
    elif tag == 3 and bits == 32:
        ints = array.array("f")
        ints.frombytes(audio)
        scale = 1.0
    else:
        raise ValueError(path + ": formato não aceito")
    if sys.byteorder != "little":
        ints.byteswap()
    out = []
    for c in range(channels):
        # array('f') arredonda para float de 32 bits, como o leitor do motor.
        out.append(array.array("f", [v * scale for v in ints[c::channels]]))
    return channels, out


def stem_mono(path):
    channels, chans = read_wav(path)
    if channels == 1:
        return chans[0]
    left, right = chans
    return array.array("f", [(l + r) * 0.5 for l, r in zip(left, right)])


def gain_track(base, changes, frames):
    """Ganho do stem amostra por amostra, ou um número se não muda."""
    if not changes:
        return base
    track = [0.0] * frames
    frm = to = base
    start = -RAMP
    ci = 0
    changes = sorted(changes, key=lambda c: c[0])
    for t in range(frames):
        while ci < len(changes) and changes[ci][0] == t:
            # Nova rampa parte do valor de agora.
            frm = current(frm, to, start, t)
            to = changes[ci][1]
            start = t
            ci += 1
        track[t] = current(frm, to, start, t)
    return track


def current(frm, to, start, t):
    if t >= start + RAMP:
        return to
    if t <= start:
        return frm
    return frm + (to - frm) * float(t - start) / float(RAMP)


def db_to_gain(db):
    return math.pow(10.0, db / 20.0)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("folder")
    ap.add_argument("--tolerance", type=float, default=0.00001)
    args = ap.parse_args()

    with open(os.path.join(args.folder, "comandos.json"), encoding="utf-8") as f:
        cmd = json.load(f)
    frames = cmd["frames"]
    manifest_path = cmd["manifest"]
    with open(manifest_path, encoding="utf-8-sig") as f:
        manifest = json.load(f)
    song_dir = os.path.dirname(manifest_path)

    changes = {}
    for c in cmd["gainChanges"]:
        changes.setdefault(c["stem"], []).append((c["at"], db_to_gain(c["gainDb"])))

    buses = {"click": [0.0] * frames, "band": [0.0] * frames}
    song_frames = 0
    for stem in manifest["stems"]:
        mono = stem_mono(os.path.join(song_dir, stem["file"]))
        song_frames = max(song_frames, len(mono))
        n = min(len(mono), frames)
        samples = list(mono[:n]) + [0.0] * (frames - n)
        base = db_to_gain(float(stem.get("gainDb", 0)))
        g = gain_track(base, changes.get(stem["id"], []), frames)
        acc = buses["click" if stem.get("role") in CLICK_ROLES else "band"]
        if isinstance(g, float):
            acc[:] = [a + s * g for a, s in zip(acc, samples)]
        else:
            acc[:] = [a + s * gg for a, s, gg in zip(acc, samples, g)]
    if song_frames < frames:
        print("o modelo só cobre uma música mais longa que a renderização", file=sys.stderr)
        return 2

    model = []
    for name in ("click", "band"):
        model.append(array.array("f", [max(-1.0, min(1.0, v)) for v in buses[name]]))

    engine = array.array("f")
    with open(os.path.join(args.folder, "motor.f32"), "rb") as f:
        engine.frombytes(f.read())
    if sys.byteorder != "little":
        engine.byteswap()
    if len(engine) != 2 * frames:
        print("motor.f32 tem %d amostras, esperava %d" % (len(engine), 2 * frames), file=sys.stderr)
        return 1

    worst = 0.0
    worst_at = None
    equal = 0
    for ch in range(2):
        mine = model[ch]
        theirs = engine[ch::2]
        for i in range(frames):
            d = abs(mine[i] - theirs[i])
            if d == 0.0:
                equal += 1
            elif d > worst:
                worst = d
                worst_at = (ch, i)
    total = 2 * frames
    print("A7: diferença máxima %.3g (tolerância %.3g); %d de %d amostras idênticas" % (worst, args.tolerance, equal, total))
    if worst > args.tolerance:
        ch, i = worst_at
        print("pior amostra: canal %d, quadro %d" % (ch, i), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
