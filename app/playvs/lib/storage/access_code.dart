// Código de acesso à biblioteca (spec 0010): o dono gera no app dele, os testadores colam uma vez.
// Contém o refresh token do Dropbox do dono (só a pasta Apps/PlayTracks): é segredo, vai por
// mensagem privada, nunca para o repositório, o instalador ou o log. Os testadores guardam o
// token com a mesma proteção do dono (DPAPI). Revogar o token no Dropbox derruba todos os códigos.
import 'dart:convert';

import 'package:crypto/crypto.dart';

const String kAccessCodePrefix = 'PTK1.';

class AccessCode {
  AccessCode(this.refreshToken, this.appKey);
  final String refreshToken;
  final String appKey;
}

String _check(String body) => sha256.convert(utf8.encode(body)).toString().substring(0, 6);

String encodeAccessCode(String refreshToken, String appKey) {
  final body = base64Url.encode(utf8.encode(jsonEncode({'v': 1, 'a': appKey, 'r': refreshToken}))).replaceAll('=', '');
  return '$kAccessCodePrefix$body.${_check(body)}';
}

/// Lê um código colado (espaços e quebras de linha são ignorados); nulo se não é um código válido
/// (prefixo, soma de conferência ou conteúdo errado: o erro de digitar ou cortar o código aparece aqui).
AccessCode? decodeAccessCode(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), '');
  if (!t.startsWith(kAccessCodePrefix)) return null;
  final rest = t.substring(kAccessCodePrefix.length);
  final dot = rest.lastIndexOf('.');
  if (dot <= 0) return null;
  final body = rest.substring(0, dot);
  if (_check(body) != rest.substring(dot + 1)) return null;
  try {
    final padded = body + '=' * ((4 - body.length % 4) % 4);
    final j = jsonDecode(utf8.decode(base64Url.decode(padded)));
    if (j is! Map<String, dynamic> || j['v'] != 1 || j['r'] is! String || j['a'] is! String) return null;
    return AccessCode(j['r'] as String, j['a'] as String);
  } catch (_) {
    return null;
  }
}
