"""Gera as referências que travam o porte do BTC em Dart (spec 0008, R14 e A12).

Uso: python -I reference.py <pasta do BTC-ISMIR19> <btc_model_large_voca.pt> <pasta de saída>

Grava em <saída>:
- model_block.json: um bloco de entrada (108 × 144, já normalizado, sorteado com semente fixa) e
  os logits (108 × 170) do modelo original em PyTorch;
- synth_refs.json: para 3 sinais sintéticos de 30 s a 22.050 Hz (a mesma fórmula está em
  app/playvs/test/support/synth_chords.dart), o log do CQT do librosa no 1º bloco de 10 s e o
  acorde de cada quadro, calculado como o BTC faz (CQT por blocos de 10 s).
Arrays em float32 little endian codificado em base64. Nenhuma música entra aqui.
Versões usadas: librosa 1.0.1, numpy 2.x, torch 2.15 (CPU).
"""
import base64
import json
import sys

import numpy
import torch

numpy.float = float  # o btc_model usa np.float, que o numpy 2 tirou

btc_dir, ckpt_path, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path.insert(0, btc_dir)
from btc_model import BTC_model  # noqa: E402
import yaml  # noqa: E402

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from convert import load  # noqa: E402


def b64(a):
    return base64.b64encode(numpy.ascontiguousarray(a, dtype="<f4").tobytes()).decode()


def main():
    with open(f"{btc_dir}/run_config.yaml") as f:
        model_cfg = yaml.safe_load(f)["model"]
    model_cfg["num_chords"] = 170
    model = BTC_model(config=model_cfg)
    ckpt = load(ckpt_path)
    model.load_state_dict({k: torch.from_numpy(v) for k, v in ckpt["model"].items()})
    model.eval()
    rng = numpy.random.default_rng(8)
    x = rng.standard_normal((1, 108, 144)).astype(numpy.float32)
    with torch.no_grad():
        hidden, _ = model.self_attn_layers(torch.from_numpy(x))
        logits = model.output_layer.output_projection(hidden)
    with open(f"{out_dir}/model_block.json", "w") as f:
        json.dump({"input": b64(x[0]), "logits": b64(logits[0].numpy())}, f)
    synth_refs(model, ckpt, out_dir)


SR = 22050
# Acordes de 2,5 s (notas MIDI); a 1ª nota de cada um é o baixo.
REFS = {
    "g_d_em_c": [[43, 55, 59, 62], [38, 50, 54, 57], [40, 52, 55, 59], [36, 48, 52, 55]] * 3,
    "tetrades": [[36, 48, 52, 55, 59], [45, 57, 60, 64, 67], [38, 50, 53, 57, 60], [43, 55, 59, 62, 65]] * 3,
    "menores": [[42, 54, 57, 61], [47, 59, 63, 66], [40, 52, 56, 59], [49, 61, 64, 68]] * 3,
}


def synth(chords):
    """Mesma fórmula do synth_chords.dart: 6 harmônicos 1/h, queda exp(-0,4 τ), ruído LCG."""
    n = int(SR * 2.5) * len(chords)
    t = numpy.arange(n) / SR
    y = numpy.zeros(n)
    seg = int(SR * 2.5)
    for i, notes in enumerate(chords):
        tt = t[i * seg:(i + 1) * seg]
        tau = tt - i * 2.5
        env = numpy.exp(-0.4 * tau)
        acc = numpy.zeros(seg)
        for p in notes:
            f = 440.0 * 2.0 ** ((p - 69) / 12.0)
            for h in range(1, 7):
                if h * f < SR / 2:
                    acc += numpy.sin(2 * numpy.pi * h * f * tt) / h
        y[i * seg:(i + 1) * seg] = 0.08 * acc * env
    x = 1
    noise = numpy.empty(n)
    for i in range(n):
        x = (1103515245 * x + 12345) % 2147483648
        noise[i] = (x / 2147483648.0 - 0.5) * 0.002
    return (y + noise).astype(numpy.float32)


def btc_cqt(y, librosa):
    """Como o audio_file_to_features do BTC: CQT por blocos de 220.500 amostras."""
    step = int(SR * 10.0)
    feats = []
    pos = 0
    while len(y) > pos + step:
        feats.append(cqt(y[pos:pos + step], librosa))
        pos += step
    feats.append(cqt(y[pos:], librosa))
    return numpy.concatenate(feats, axis=1)


def cqt(y, librosa):
    return numpy.abs(
        librosa.cqt(y, sr=SR, n_bins=144, bins_per_octave=24, hop_length=2048, tuning=0.0)
    )


def synth_refs(model, ckpt, out_dir):
    import librosa

    refs = {}
    for name, chords in REFS.items():
        y = synth(chords)
        feat = numpy.log(btc_cqt(y, librosa) + 1e-6)
        x = ((feat - ckpt["mean"]) / ckpt["std"]).T.astype(numpy.float32)
        n = x.shape[0]
        pad = (-n) % 108
        xb = numpy.pad(x, ((0, pad), (0, 0))).reshape(-1, 108, 144)
        with torch.no_grad():
            hidden, _ = model.self_attn_layers(torch.from_numpy(xb))
            logits = model.output_layer.output_projection(hidden)
        pred = logits.argmax(-1).reshape(-1)[:n].tolist()
        refs[name] = {"chords": chords, "logcqt_block0": b64(feat[:, :108].T), "frames": n, "argmax": pred}
    with open(f"{out_dir}/synth_refs.json", "w") as f:
        json.dump(refs, f)


if __name__ == "__main__":
    main()
