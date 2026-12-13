"""Converte os pesos do BTC (vocabulário grande) para o formato simples do playvs.

Uso: python -I convert.py <btc_model_large_voca.pt> <saida btc-large-v1.bin>

O .pt vem de https://github.com/jayg996/BTC-ISMIR19 (test/btc_model_large_voca.pt, licença MIT).
Formato de saída (little endian), lido por app/playvs/lib/model/chord_model.dart:
  8 bytes  "PVBTC\\0\\0\\1"
  float64  média da normalização
  float64  desvio da normalização
  uint32   número de tensores
  por tensor: uint16 tamanho do nome, nome UTF-8, uint8 dimensões, uint32 por dimensão,
              float32 × produto das dimensões
Spec 0008, ADR-008.
"""
import hashlib
import struct
import sys

import numpy
import torch
from numpy._core.multiarray import scalar

MAGIC = b"PVBTC\x00\x00\x01"


def load(path):
    # weights_only: o pickle do checkpoint não roda código; só os tipos abaixo são aceitos.
    torch.serialization.add_safe_globals(
        [(scalar, "numpy.core.multiarray.scalar"), numpy.dtype, numpy.dtypes.Float64DType]
    )
    return torch.load(path, map_location="cpu", weights_only=True)


def main():
    src, dst = sys.argv[1], sys.argv[2]
    ckpt = load(src)
    sd = ckpt["model"]
    # O LSTM da camada de saída existe no checkpoint, mas o BTC não o usa na inferência.
    names = [k for k in sd.keys() if ".lstm." not in k]
    with open(dst, "wb") as f:
        f.write(MAGIC)
        f.write(struct.pack("<dd", float(ckpt["mean"]), float(ckpt["std"])))
        f.write(struct.pack("<I", len(names)))
        for k in names:
            t = sd[k].detach().to(torch.float32).contiguous().numpy()
            nb = k.encode("utf-8")
            f.write(struct.pack("<H", len(nb)))
            f.write(nb)
            f.write(struct.pack("<B", t.ndim))
            for d in t.shape:
                f.write(struct.pack("<I", d))
            f.write(t.astype("<f4").tobytes())
    h = hashlib.sha256(open(dst, "rb").read()).hexdigest()
    print(f"{dst}: {len(names)} tensores, sha256 {h}")


if __name__ == "__main__":
    main()
