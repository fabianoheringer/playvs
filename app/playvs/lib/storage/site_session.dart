// Conta do site PlayTracks (spec 0012, E6): o app entra com e-mail e senha (contas criadas pelo
// administrador) e guarda o token de sessão criptografado (DPAPI no Windows), como o Dropbox.
// A senha nunca é guardada nem vai para o log.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path/path.dart' as p;

import 'secret_box.dart';

const String kSiteApi = 'https://playtracks-api.playtracks.workers.dev';

class SiteException implements Exception {
  SiteException(this.message, {this.status, this.code, this.data});
  final String message;
  final int? status;

  /// Código de erro da API (ex.: `conflito`, `musica_duplicada`) e a resposta inteira.
  final String? code;
  final Map<String, dynamic>? data;
  @override
  String toString() => message;
}

/// A pessoa cancelou (botão Cancelar): o que já veio fica para continuar depois.
class SiteCancelled extends SiteException {
  SiteCancelled() : super('Cancelado.');
}

/// Passado a download e envio; `cancel()` faz parar no próximo pedaço.
class CancelToken {
  bool cancelled = false;
  void cancel() => cancelled = true;
  void check() {
    if (cancelled) throw SiteCancelled();
  }
}

const Map<String, String> _msgs = {
  'credenciais_invalidas': 'E-mail ou senha incorretos.',
  'muitas_tentativas': 'Muitas tentativas. Espere 15 minutos.',
  'nao_autenticado': 'Sessão vencida: entre de novo.',
  'dropbox_nao_configurado': 'O armazenamento do site ainda não foi ligado.',
  'dropbox_indisponivel': 'O armazenamento do site está indisponível. Tente de novo.',
  'nao_encontrado': 'Música não encontrada no site.',
  'musica_duplicada': 'Já existe uma música com esse título e artista na biblioteca.',
  'conflito': 'A cifra mudou em outro lugar.',
  'cota_excedida': 'A cota de armazenamento da sua conta acabou.',
  'arquivo_grande': 'Arquivo acima de 1 GB.',
  'tamanho_diferente': 'O envio chegou incompleto ao site. Tente de novo.',
  'limite_diario': 'O limite diário de vozes da sua conta acabou. Volta amanhã.',
  'voz_nao_configurada': 'A voz do site ainda não foi ligada.',
  'voz_falhou': 'A voz do site falhou. Tente de novo.',
  'envio_nao_encontrado': 'O envio não chegou ao armazenamento. Tente de novo.',
};

class SiteTokenStore {
  SiteTokenStore(this.dir, {SecretBox? box}) : _box = box ?? SecretBox.platform();
  final String dir;
  final SecretBox _box;
  File get _file => File(p.join(dir, 'site.dat'));

  Map<String, dynamic>? load() {
    try {
      final plain = _box.unprotect(base64Decode(_file.readAsStringSync()));
      if (plain == null) return null;
      final j = jsonDecode(utf8.decode(plain));
      return j is Map<String, dynamic> && j['token'] is String ? j : null;
    } catch (_) {
      return null;
    }
  }

  void save(Map<String, dynamic> data) {
    Directory(dir).createSync(recursive: true);
    final tmp = File('${_file.path}.tmp');
    tmp.writeAsStringSync(base64Encode(_box.protect(utf8.encode(jsonEncode(data)))), flush: true);
    tmp.renameSync(_file.path);
  }

  void clear() {
    if (_file.existsSync()) _file.deleteSync();
  }
}

class SiteSession {
  SiteSession(this.store, {String? api, HttpClient? http})
      : api = api ?? kSiteApi,
        _client = http {
    final d = store.load();
    _token = d?['token'] as String?;
    email = d?['email'] as String?;
    name = d?['name'] as String?;
    signedInNotifier = ValueNotifier<bool>(_token != null);
  }
  final SiteTokenStore store;
  final String api;
  // Só cria o cliente HTTP quando a primeira chamada precisar (sem conta aberta, nada de rede).
  HttpClient? _client;
  HttpClient get _http => _client ??= HttpClient();
  String? _token;
  String? email;
  String? name;

  /// Muda quando a sessão abre ou fecha (entrar, sair, token vencido): a tela de entrada escuta.
  late final ValueNotifier<bool> signedInNotifier;

  bool get signedIn => _token != null;

  Future<Map<String, dynamic>> _json(HttpClientResponse res) async {
    final t = await utf8.decodeStream(res);
    try {
      final j = jsonDecode(t);
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  SiteException _fail(HttpClientResponse res, Map<String, dynamic> j) {
    if (res.statusCode == 401 && _token != null) {
      // token vencido ou revogado: esquece, a pessoa entra de novo (nada baixado é apagado)
      _token = null;
      store.clear();
      signedInNotifier.value = false;
    }
    final code = (j['error'] ?? '') as String;
    return SiteException(_msgs[code] ?? 'O site respondeu ${res.statusCode}${code.isEmpty ? '' : ' ($code)'}.',
        status: res.statusCode, code: code, data: j);
  }

  Future<void> signIn(String email, String password) async {
    final HttpClientResponse res;
    try {
      final r = await _http.postUrl(Uri.parse('$api/api/login'));
      r.headers.contentType = ContentType.json;
      r.write(jsonEncode({'email': email.trim(), 'senha': password}));
      res = await r.close();
    } on SocketException {
      throw SiteException('Sem conexão com o site.');
    }
    final j = await _json(res);
    if (res.statusCode != 200) throw _fail(res, j);
    final u = (j['usuario'] ?? {}) as Map<String, dynamic>;
    _token = j['token'] as String;
    this.email = (u['email'] ?? email.trim()) as String;
    name = (u['nome'] ?? u['name'] ?? '') as String;
    store.save({'token': _token, 'email': this.email, 'name': name});
    signedInNotifier.value = true;
  }

  Future<void> signOut() async {
    final t = _token;
    _token = null;
    store.clear();
    signedInNotifier.value = false;
    if (t == null) return;
    try {
      final r = await _http.postUrl(Uri.parse('$api/api/logout'));
      r.headers.set('authorization', 'Bearer $t');
      await (await r.close()).drain<void>();
    } catch (_) {
      // sem rede: a sessão vence sozinha em 30 dias
    }
  }

  /// GET autenticado que devolve JSON.
  Future<Map<String, dynamic>> getJson(String path) async {
    final t = _token;
    if (t == null) throw SiteException('Entre na sua conta do site.');
    final HttpClientResponse res;
    try {
      final r = await _http.getUrl(Uri.parse('$api$path'));
      r.headers.set('authorization', 'Bearer $t');
      res = await r.close();
    } on SocketException {
      throw SiteException('Sem conexão com o site.');
    }
    final j = await _json(res);
    if (res.statusCode != 200) throw _fail(res, j);
    return j;
  }

  /// Chamada autenticada com corpo JSON (POST, PATCH, DELETE).
  Future<Map<String, dynamic>> sendJson(String method, String path, [Object? body]) async {
    final t = _token;
    if (t == null) throw SiteException('Entre na sua conta do site.');
    final HttpClientResponse res;
    try {
      final r = await _http.openUrl(method, Uri.parse('$api$path'));
      r.headers.set('authorization', 'Bearer $t');
      if (body != null) {
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode(body));
      }
      res = await r.close();
    } on SocketException {
      throw SiteException('Sem conexão com o site.');
    }
    final j = await _json(res);
    if (res.statusCode < 200 || res.statusCode >= 300) throw _fail(res, j);
    return j;
  }

  /// POST autenticado com corpo JSON cuja resposta são bytes (a fala da guia sintética).
  Future<Uint8List> postForBytes(String path, Object body) async {
    final t = _token;
    if (t == null) throw SiteException('Entre na sua conta do site.');
    final HttpClientResponse res;
    try {
      final r = await _http.postUrl(Uri.parse('$api$path'));
      r.headers.set('authorization', 'Bearer $t');
      r.headers.contentType = ContentType.json;
      r.write(jsonEncode(body));
      res = await r.close();
    } on SocketException {
      throw SiteException('Sem conexão com o site.');
    }
    if (res.statusCode != 200) throw _fail(res, await _json(res));
    final b = BytesBuilder(copy: false);
    await for (final c in res) {
      b.add(c);
    }
    return b.takeBytes();
  }

  /// Envia um arquivo ao link temporário de envio (sem o token da conta), em fluxo, com progresso.
  Future<void> postFile(String url, File f, {void Function(int sent)? onProgress, CancelToken? cancel}) async {
    final len = f.lengthSync();
    final r = await _http.postUrl(Uri.parse(url));
    r.headers.contentType = ContentType.binary;
    r.contentLength = len;
    var sent = 0;
    await r.addStream(f.openRead().map((c) {
      cancel?.check();
      sent += c.length;
      onProgress?.call(sent);
      return c;
    }));
    final res = await r.close();
    await res.drain<void>();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw SiteException('O armazenamento recusou o envio de ${p.basename(f.path)} (${res.statusCode}).', status: res.statusCode);
    }
  }

  /// Abre um link de download (já assinado, sem o token da conta).
  Future<HttpClientResponse> openDownload(String url, {int from = 0}) async {
    final r = await _http.getUrl(Uri.parse(url));
    if (from > 0) r.headers.set('range', 'bytes=$from-');
    return r.close();
  }
}
