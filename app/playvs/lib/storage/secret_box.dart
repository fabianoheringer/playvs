// Guarda segredos criptografados (spec 0010, R14): o refresh token do Dropbox nunca fica em texto
// no disco. No Windows usa a DPAPI (CryptProtectData): só o mesmo usuário do Windows, no mesmo
// computador, consegue abrir. No iPad vai o Keychain (etapa do iPad). Nunca escrever o segredo no log.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

abstract class SecretBox {
  Uint8List protect(Uint8List plain);

  /// Nulo se não abre (outro usuário, outro computador, arquivo estragado).
  Uint8List? unprotect(Uint8List sealed);

  /// A caixa certa para o sistema. Fora do Windows (desenvolvimento e testes na nuvem) é a
  /// [PlainSecretBox], que não criptografa; o iPad troca pelo Keychain antes de chegar a um aparelho.
  static SecretBox platform() => Platform.isWindows ? DpapiSecretBox() : PlainSecretBox();
}

/// Sem criptografia: só para plataformas onde o app ainda não tem cofre.
class PlainSecretBox implements SecretBox {
  @override
  Uint8List protect(Uint8List plain) => plain;
  @override
  Uint8List? unprotect(Uint8List sealed) => sealed;
}

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptC = Int32 Function(
    Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_DataBlob>);
typedef _CryptD = int Function(
    Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<_DataBlob>);

/// DPAPI do Windows, por FFI (crypt32.dll), sem plugin.
class DpapiSecretBox implements SecretBox {
  static const int _uiForbidden = 0x1; // CRYPTPROTECT_UI_FORBIDDEN

  late final DynamicLibrary _crypt = DynamicLibrary.open('crypt32.dll');
  late final _CryptD _protect = _crypt.lookupFunction<_CryptC, _CryptD>('CryptProtectData');
  late final _CryptD _unprotect = _crypt.lookupFunction<_CryptC, _CryptD>('CryptUnprotectData');
  late final Pointer<Void> Function(Pointer<Void>) _localFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');

  Uint8List? _run(_CryptD fn, Uint8List data) {
    final inBuf = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    final inBlob = calloc<_DataBlob>();
    final outBlob = calloc<_DataBlob>();
    try {
      inBuf.asTypedList(data.length).setAll(0, data);
      inBlob.ref
        ..cbData = data.length
        ..pbData = inBuf;
      final ok = fn(inBlob, nullptr, nullptr, nullptr, nullptr, _uiForbidden, outBlob);
      if (ok == 0) return null;
      final out = Uint8List.fromList(outBlob.ref.pbData.asTypedList(outBlob.ref.cbData));
      _localFree(outBlob.ref.pbData.cast());
      return out;
    } finally {
      calloc.free(inBuf);
      calloc.free(inBlob);
      calloc.free(outBlob);
    }
  }

  @override
  Uint8List protect(Uint8List plain) {
    final r = _run(_protect, plain);
    if (r == null) throw StateError('o Windows não conseguiu proteger o acesso ao Dropbox');
    return r;
  }

  @override
  Uint8List? unprotect(Uint8List sealed) => _run(_unprotect, sealed);
}
