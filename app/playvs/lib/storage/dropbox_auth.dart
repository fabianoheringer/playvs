// Login do Dropbox por OAuth 2 com PKCE (spec 0010, R14). App público: sem segredo. Fluxo sem
// endereço de retorno: o navegador mostra um código, a pessoa cola no app. O refresh token fica no
// disco do usuário, criptografado (dropbox.dat, DPAPI no Windows); nunca no log.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'access_code.dart';
import 'secret_box.dart';

/// App key do app "PlayTracks" no Dropbox (pública no PKCE; o App secret nunca entra no código).
const String kDropboxAppKey = 'pidabdlah4mykel';

class DropboxException implements Exception {
  DropboxException(this.message, {this.status, this.needsLogin = false});
  final String message;
  final int? status;

  /// O token foi recusado ou revogado: pedir para entrar de novo, sem apagar nada baixado.
  final bool needsLogin;
  @override
  String toString() => message;
}

class DropboxEndpoints {
  const DropboxEndpoints({
    this.api = 'https://api.dropboxapi.com',
    this.content = 'https://content.dropboxapi.com',
    this.authorize = 'https://www.dropbox.com/oauth2/authorize',
  });
  final String api;
  final String content;
  final String authorize;
}

/// Par verificador/desafio do PKCE (RFC 7636, método S256).
class Pkce {
  Pkce(this.verifier) : challenge = challengeFor(verifier);
  factory Pkce.generate([Random? random]) {
    final r = random ?? Random.secure();
    final bytes = List<int>.generate(48, (_) => r.nextInt(256));
    return Pkce(base64UrlEncode(bytes).replaceAll('=', ''));
  }
  static String challengeFor(String verifier) =>
      base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
  final String verifier;
  final String challenge;
}

/// Endereço para abrir no navegador.
Uri dropboxAuthorizeUrl(Pkce pkce, {String appKey = kDropboxAppKey, DropboxEndpoints ep = const DropboxEndpoints()}) =>
    Uri.parse(ep.authorize).replace(queryParameters: {
      'client_id': appKey,
      'response_type': 'code',
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      'token_access_type': 'offline',
    });

/// Guarda a conta entre execuções, criptografada (dropbox.dat): o refresh token só abre para o
/// mesmo usuário do Windows (DPAPI). Um dropbox.json em texto das versões 0.11.0 de teste é migrado.
class DropboxTokenStore {
  DropboxTokenStore(this.dir, {SecretBox? box}) : _box = box ?? SecretBox.platform();
  final String dir;
  final SecretBox _box;
  File get _file => File(p.join(dir, 'dropbox.dat'));
  File get _legacy => File(p.join(dir, 'dropbox.json'));

  Map<String, dynamic>? load() {
    if (!_file.existsSync() && _legacy.existsSync()) {
      try {
        final j = jsonDecode(_legacy.readAsStringSync());
        if (j is Map<String, dynamic> && j['refresh_token'] is String) {
          save(j['refresh_token'] as String, (j['account_id'] ?? '') as String);
        }
        _legacy.deleteSync();
      } catch (_) {
        // texto ilegível: a pessoa entra de novo
      }
    }
    try {
      final plain = _box.unprotect(base64Decode(_file.readAsStringSync()));
      if (plain == null) return null;
      final j = jsonDecode(utf8.decode(plain));
      return j is Map<String, dynamic> && j['refresh_token'] is String ? j : null;
    } catch (_) {
      return null;
    }
  }

  void save(String refreshToken, String accountId) {
    Directory(dir).createSync(recursive: true);
    final sealed = _box.protect(Uint8List.fromList(utf8.encode(jsonEncode({'refresh_token': refreshToken, 'account_id': accountId}))));
    final tmp = File('${_file.path}.tmp');
    tmp.writeAsStringSync(base64Encode(sealed));
    tmp.renameSync(_file.path);
    if (_legacy.existsSync()) _legacy.deleteSync();
  }

  void clear() {
    if (_file.existsSync()) _file.deleteSync();
    if (_legacy.existsSync()) _legacy.deleteSync();
  }
}

/// Sessão: troca o código, renova o token de acesso e entrega o cabeçalho de cada chamada.
class DropboxSession {
  DropboxSession(this.store,
      {this.appKey = kDropboxAppKey, this.endpoints = const DropboxEndpoints(), HttpClient? http, DateTime Function()? clock})
      : _http = http ?? HttpClient(),
        _now = clock ?? DateTime.now;

  final DropboxTokenStore store;
  final String appKey;
  final DropboxEndpoints endpoints;
  final HttpClient _http;
  final DateTime Function() _now;

  String? _access;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);

  bool get signedIn => store.load() != null;

  /// Termina o login com o código que a pessoa colou.
  Future<void> signIn(String code, Pkce pkce) async {
    final j = await _token({
      'code': code.trim(),
      'grant_type': 'authorization_code',
      'code_verifier': pkce.verifier,
      'client_id': appKey,
    });
    final refresh = j['refresh_token'];
    if (refresh is! String) throw DropboxException('O Dropbox não devolveu a renovação do acesso. Tente entrar de novo.');
    store.save(refresh, (j['account_id'] ?? '') as String);
    _setAccess(j);
  }

  /// Entra com o código de acesso do dono (nenhum login no navegador): confere com o Dropbox e guarda.
  Future<void> signInWithCode(AccessCode code) async {
    if (code.appKey != appKey) throw DropboxException('Este código é de outro app. Peça um código do PlayTracks.');
    final before = store.load();
    store.save(code.refreshToken, '');
    try {
      await accessToken(force: true);
    } on DropboxException catch (e) {
      if (before != null) {
        store.save(before['refresh_token'] as String, (before['account_id'] ?? '') as String);
      } else {
        store.clear();
      }
      throw DropboxException(
        e.needsLogin ? 'O Dropbox não aceitou este código. Ele pode ter sido revogado: peça um novo.' : e.message,
        status: e.status,
        needsLogin: e.needsLogin,
      );
    }
  }

  /// Código de acesso para os testadores (só quem já entrou).
  String? makeAccessCode() {
    final saved = store.load();
    return saved == null ? null : encodeAccessCode(saved['refresh_token'] as String, appKey);
  }

  /// Revoga o acesso no Dropbox: todos os códigos e todos os aparelhos deixam de funcionar,
  /// inclusive este. Depois é preciso entrar de novo e gerar um código novo.
  Future<void> revokeAll() async {
    final token = await accessToken();
    final req = await _http.postUrl(Uri.parse('${endpoints.api}/2/auth/token/revoke'));
    req.headers.set('authorization', 'Bearer $token');
    final res = await req.close();
    await res.drain<void>();
    if (res.statusCode != 200) throw DropboxException('O Dropbox não revogou o acesso (${res.statusCode}). Tente de novo.', status: res.statusCode);
    signOut();
  }

  void signOut() {
    store.clear();
    _access = null;
  }

  /// Token de acesso válido (renova com 60 s de folga).
  Future<String> accessToken({bool force = false}) async {
    if (!force && _access != null && _now().isBefore(_expires.subtract(const Duration(seconds: 60)))) return _access!;
    final saved = store.load();
    if (saved == null) throw DropboxException('Entre no Dropbox primeiro.', needsLogin: true);
    try {
      final j = await _token({
        'grant_type': 'refresh_token',
        'refresh_token': saved['refresh_token'] as String,
        'client_id': appKey,
      });
      _setAccess(j);
    } on DropboxException catch (e) {
      if (e.status == 400 || e.status == 401) {
        throw DropboxException('O acesso ao Dropbox venceu ou foi retirado. Entre de novo.', status: e.status, needsLogin: true);
      }
      rethrow;
    }
    return _access!;
  }

  void _setAccess(Map<String, dynamic> j) {
    _access = j['access_token'] as String;
    _expires = _now().add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 14400));
  }

  Future<Map<String, dynamic>> _token(Map<String, String> form) async {
    final req = await _http.postUrl(Uri.parse('${endpoints.api}/oauth2/token'));
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.write(form.entries.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&'));
    final res = await req.close();
    final body = await utf8.decodeStream(res);
    if (res.statusCode != 200) {
      throw DropboxException('Dropbox recusou o login (${res.statusCode}).', status: res.statusCode);
    }
    final j = jsonDecode(body);
    if (j is! Map<String, dynamic> || j['access_token'] is! String) throw DropboxException('Resposta inesperada do Dropbox.');
    return j;
  }
}
