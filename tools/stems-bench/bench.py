"""Fase 0 da spec 0015: mede tempo de separação (HT-Demucs 4 e 6 stems) no Modal.

Uso (pelo workflow "Stems bench" ou local com MODAL_TOKEN_ID/MODAL_TOKEN_SECRET):
    modal run tools/stems-bench/bench.py --gpu L4 --seconds 240

O áudio é sintético (tons + ruído): serve só para tempo e custo, não para qualidade.
Qualidade exige músicas reais do Fabiano (escuta cega, critério A9).
"""
import json
import time

import modal

# Preço de tabela por segundo (modal.com/pricing, 28/12/2026).
PRECO_S = {"T4": 0.000150, "L4": 0.000206, "A10": 0.000275, "L40S": 0.000553}

image = (
    modal.Image.debian_slim(python_version="3.11")
    .apt_install("ffmpeg", "libsndfile1")
    .pip_install("audio-separator[gpu]==0.47.0", "soundfile")
    .env({"PYTHONUNBUFFERED": "1"})
)
app = modal.App("playvs-stems-bench", image=image)

MODELOS = {"rapido": "htdemucs.yaml", "completo": "htdemucs_6s.yaml"}


def _sintetico(seconds: int, path: str) -> None:
    import numpy as np
    import soundfile as sf

    sr = 44100
    t = np.arange(seconds * sr) / sr
    rng = np.random.default_rng(1)
    sinal = sum(0.1 * np.sin(2 * np.pi * f * t) for f in (110, 220, 330, 440, 880))
    sinal = sinal + 0.02 * rng.standard_normal(t.shape)
    sf.write(path, np.stack([sinal, sinal * 0.9], axis=1).astype("float32"), sr)


def _rodar(seconds: int, perfil: str) -> dict:
    # nome real da GPU que o Modal entregou (para o custo)
    nome_gpu = ""
    import os
    import tempfile

    import torch
    from audio_separator.separator import Separator

    # Falha logo se não houver GPU, em vez de rodar horas em CPU.
    import subprocess

    print(subprocess.run(["nvidia-smi", "-L"], capture_output=True, text=True).stdout, flush=True)
    print(f"[bench] cuda={torch.cuda.is_available()} torch={torch.__version__}", flush=True)
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA indisponível no contêiner: a separação cairia em CPU")
    nome_gpu = torch.cuda.get_device_name(0)
    print(f"[bench] gpu={nome_gpu}; perfil={perfil}", flush=True)
    d = tempfile.mkdtemp()
    entrada = os.path.join(d, "entrada.wav")
    _sintetico(seconds, entrada)
    t0 = time.perf_counter()
    sep = Separator(output_dir=d, output_format="WAV")
    sep.load_model(MODELOS[perfil])
    print("[bench] modelo carregado", flush=True)
    t1 = time.perf_counter()
    saidas = sep.separate(entrada)
    t2 = time.perf_counter()
    return {
        "gpu_real": nome_gpu,
        "perfil": perfil,
        "audio_s": seconds,
        "carregar_modelo_s": round(t1 - t0, 1),
        "separar_s": round(t2 - t1, 1),
        "stems": len(saidas),
    }


@app.function(gpu="L4", timeout=600)
def l4(seconds: int, perfil: str) -> dict:
    return _rodar(seconds, perfil)


@app.function(gpu="T4", timeout=600)
def t4(seconds: int, perfil: str) -> dict:
    return _rodar(seconds, perfil)


@app.function(gpu="A10", timeout=600)
def a10(seconds: int, perfil: str) -> dict:
    return _rodar(seconds, perfil)


# Fallback: o Modal tenta cada GPU da lista, na ordem, quando falta capacidade.
@app.function(gpu=["L4", "A10", "T4", "L40S"], timeout=600)
def qualquer(seconds: int, perfil: str) -> dict:
    return _rodar(seconds, perfil)


FUNCOES = {"L4": l4, "T4": t4, "A10": a10, "qualquer": qualquer}


@app.local_entrypoint()
def main(gpu: str = "qualquer", seconds: int = 240):
    f = FUNCOES[gpu]
    linhas = []
    for perfil in ("rapido", "completo"):
        for execucao in ("fria", "quente"):
            t0 = time.perf_counter()
            r = f.remote(seconds, perfil)
            r["execucao"] = execucao
            r["gpu"] = gpu
            r["total_s"] = round(time.perf_counter() - t0, 1)
            preco = next((v for k, v in PRECO_S.items() if k in r["gpu_real"]), None)
            r["custo_usd_estimado"] = (
                round((r["carregar_modelo_s"] + r["separar_s"]) * preco, 4) if preco else None
            )
            linhas.append(r)
            print(json.dumps(r, ensure_ascii=False), flush=True)
