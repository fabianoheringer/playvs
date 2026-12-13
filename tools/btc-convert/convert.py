"""Converte os pesos do BTC (vocabulário grande) para o formato simples do playvs.

Uso: python -I convert.py <btc_model_large_voca.pt> <saida btc-large-v1.bin>

O .pt vem de https://github.com/jayg996/BTC-ISMIR19 (test/btc_model_large_voca.pt, licença MIT).
Não precisa do PyTorch: o .pt é o formato antigo do torch.save (pickles em sequência e depois os
dados crus), lido aqui por um unpickler restrito que só aceita os tipos do checkpoint e não roda
código do arquivo. Só precisa do numpy.

Formato de saída (little endian), lido por app/playvs/lib/model/chord_model.dart:
  8 bytes  "PVBTC\\0\\0\\1"
  float64  média da normalização
  float64  desvio da normalização
  uint32   número de tensores
  por tensor: uint16 tamanho do nome, nome UTF-8, uint8 dimensões, uint32 por dimensão,
              float32 × produto das dimensões
Spec 0008, ADR-008.
"""
import collections
import hashlib
import io
import pickle
import struct
import sys

import numpy

MAGIC = b"PVBTC\x00\x00\x01"
LEGACY_MAGIC = 0x1950A86A20F9469CFC6C

_DTYPES = {"FloatStorage": numpy.float32, "DoubleStorage": numpy.float64, "LongStorage": numpy.int64}


class _Storage:
    def __init__(self, dtype, key):
        self.dtype = dtype
        self.key = key
        self.data = None


class _Tensor:
    def __init__(self, storage, offset, size, stride):
        self.storage, self.offset, self.size, self.stride = storage, offset, tuple(size), tuple(stride)

    def array(self):
        base = self.storage.data
        item = base.itemsize
        return numpy.lib.stride_tricks.as_strided(
            base[self.offset:], shape=self.size, strides=[s * item for s in self.stride]
        ).copy()


def _rebuild_tensor_v2(storage, offset, size, stride, *_):
    return _Tensor(storage, offset, size, stride)


def _latin1(text, encoding):
    # Bytes guardados pelo pickle do Python 2/3 como texto latin-1.
    if encoding != "latin1":
        raise pickle.UnpicklingError(f"codificação inesperada: {encoding}")
    return text.encode("latin1")


def _np_scalar(dtype, data):
    return numpy.frombuffer(data, dtype=dtype)[0]


class _Unpickler(pickle.Unpickler):
    ALLOWED = {
        ("collections", "OrderedDict"): collections.OrderedDict,
        ("torch._utils", "_rebuild_tensor_v2"): _rebuild_tensor_v2,
        ("numpy.core.multiarray", "scalar"): _np_scalar,
        ("numpy", "dtype"): numpy.dtype,
        ("_codecs", "encode"): _latin1,
    }

    def __init__(self, f, storages):
        super().__init__(f)
        self.storages = storages

    def find_class(self, module, name):
        if module == "torch" and name in _DTYPES:
            return name
        try:
            return self.ALLOWED[(module, name)]
        except KeyError:
            raise pickle.UnpicklingError(f"tipo não permitido no checkpoint: {module}.{name}") from None

    def persistent_load(self, pid):
        typename, storage_type, key, _location, _size = pid[:5]
        if typename != "storage" or storage_type not in _DTYPES:
            raise pickle.UnpicklingError(f"armazenamento inesperado: {pid!r}")
        if key not in self.storages:
            self.storages[key] = _Storage(_DTYPES[storage_type], key)
        return self.storages[key]


def load(path):
    """Devolve {'model': {nome: numpy.ndarray}, 'mean': float, 'std': float}."""
    with open(path, "rb") as fh:
        f = io.BytesIO(fh.read())
    safe = _Unpickler(f, {})
    if safe.load() != LEGACY_MAGIC:
        raise ValueError("não é um checkpoint antigo do torch.save")
    safe.load()  # versão do protocolo
    safe.load()  # informações do sistema
    storages = {}
    obj = _Unpickler(f, storages).load()
    keys = _Unpickler(f, {}).load()
    for key in keys:
        st = storages[key]
        (count,) = struct.unpack("<q", f.read(8))
        st.data = numpy.frombuffer(f.read(count * numpy.dtype(st.dtype).itemsize), dtype=st.dtype)
    model = {k: v.array() for k, v in obj["model"].items()}
    return {"model": model, "mean": float(obj["mean"]), "std": float(obj["std"])}


def main():
    src, dst = sys.argv[1], sys.argv[2]
    ckpt = load(src)
    sd = ckpt["model"]
    # O LSTM da camada de saída existe no checkpoint, mas o BTC não o usa na inferência.
    names = [k for k in sd.keys() if ".lstm." not in k]
    with open(dst, "wb") as f:
        f.write(MAGIC)
        f.write(struct.pack("<dd", ckpt["mean"], ckpt["std"]))
        f.write(struct.pack("<I", len(names)))
        for k in names:
            t = numpy.ascontiguousarray(sd[k], dtype="<f4")
            nb = k.encode("utf-8")
            f.write(struct.pack("<H", len(nb)))
            f.write(nb)
            f.write(struct.pack("<B", t.ndim))
            for d in t.shape:
                f.write(struct.pack("<I", d))
            f.write(t.tobytes())
    h = hashlib.sha256(open(dst, "rb").read()).hexdigest()
    print(f"{dst}: {len(names)} tensores, sha256 {h}")


if __name__ == "__main__":
    main()
