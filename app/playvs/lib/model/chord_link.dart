// Cifra pelo link (spec 0007, R11 e R12; ADR-007): baixa uma vez a página do Cifra Club que a
// pessoa colou, com limites de tempo e tamanho, e extrai o texto da cifra para o mesmo leitor da
// cifra colada. Só na Montagem, nunca com a música tocando; o show não depende disso.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Falha ao abrir o link, com o motivo para a pessoa.
class ChordLinkError implements Exception {
  ChordLinkError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sites lidos pelo link (o Letras tem só a letra; a cifra dele é a do Cifra Club).
const Set<String> kChordHosts = {
  'cifraclub.com.br',
  'www.cifraclub.com.br',
  'm.cifraclub.com.br',
  'cifraclub.com',
  'www.cifraclub.com',
  'm.cifraclub.com',
};

class ChordLinkPolicy {
  const ChordLinkPolicy({
    this.hosts = kChordHosts,
    this.requireHttps = true,
    this.timeout = const Duration(seconds: 15),
    this.maxBytes = 2 * 1024 * 1024,
  });
  static const standard = ChordLinkPolicy();

  final Set<String> hosts;
  final bool requireHttps;

  /// Tempo total, redirecionamentos incluídos.
  final Duration timeout;

  /// Contado nos bytes recebidos, não no Content-Length.
  final int maxBytes;
}

const _paste = 'copie e cole o texto da cifra';

/// O texto colado é só um link (sem quebra de linha nem espaço no meio).
bool looksLikeLink(String text) {
  final t = text.trim();
  return RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(t);
}

/// Por que o link não pode ser baixado, ou nulo se pode.
String? chordLinkProblem(Uri url, {ChordLinkPolicy policy = ChordLinkPolicy.standard}) {
  final scheme = url.scheme.toLowerCase();
  if (policy.requireHttps ? scheme != 'https' : scheme != 'https' && scheme != 'http') {
    return 'O link precisa começar com https://; $_paste';
  }
  if (url.userInfo.isNotEmpty || !policy.hosts.contains(url.host.toLowerCase())) {
    return 'Este site ainda não é lido pelo link; $_paste';
  }
  if (policy.requireHttps && url.hasPort && url.port != 443) {
    return 'Este site ainda não é lido pelo link; $_paste';
  }
  return null;
}

typedef ChordPageFetcher = Future<String> Function(Uri url, {ChordLinkPolicy policy});

/// Quem baixa a página na tela; os testes trocam por um falso.
ChordPageFetcher chordPageFetcher = fetchChordPage;

/// Baixa o HTML da página (R12): só HTTPS, só os hosts da [policy], redirecionamentos conferidos
/// um a um, sem cookies nem login, até [ChordLinkPolicy.maxBytes] e [ChordLinkPolicy.timeout].
Future<String> fetchChordPage(Uri url, {ChordLinkPolicy policy = ChordLinkPolicy.standard}) async {
  final clock = Stopwatch()..start();
  Duration left() {
    final d = policy.timeout - clock.elapsed;
    if (d <= Duration.zero) throw TimeoutException('tempo', policy.timeout);
    return d;
  }

  final client = HttpClient()
    ..userAgent = 'playvs (cifra pelo link)'
    ..connectionTimeout = policy.timeout
    ..autoUncompress = true;
  try {
    var u = url;
    for (var hop = 0; hop < 5; hop++) {
      final problem = chordLinkProblem(u, policy: policy);
      if (problem != null) {
        throw ChordLinkError(hop == 0 ? problem : 'O link levou para outro site (${u.host}); $_paste');
      }
      final req = await client.getUrl(u).timeout(left());
      req.followRedirects = false;
      final res = await req.close().timeout(left());
      if (res.isRedirect) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>().catchError((_) {});
        if (location == null) throw ChordLinkError('O site redirecionou sem dizer para onde; $_paste');
        final next = Uri.tryParse(location);
        if (next == null) throw ChordLinkError('O site redirecionou para um endereço inválido; $_paste');
        u = u.resolve(next.toString());
        continue;
      }
      if (res.statusCode != 200) {
        await res.drain<void>().catchError((_) {});
        throw ChordLinkError('Não consegui abrir o link (o site respondeu ${res.statusCode}); $_paste');
      }
      final bytes = await _readLimited(res, policy.maxBytes, left());
      return utf8.decode(bytes, allowMalformed: true);
    }
    throw ChordLinkError('O link redirecionou vezes demais; $_paste');
  } on TimeoutException {
    throw ChordLinkError('Não consegui abrir o link (tempo esgotado em ${policy.timeout.inSeconds} s); $_paste');
  } on ChordLinkError {
    rethrow;
  } on FormatException {
    throw ChordLinkError('O site respondeu com um endereço inválido; $_paste');
  } on HandshakeException {
    throw ChordLinkError('Não consegui abrir o link (conexão segura recusada); $_paste');
  } on IOException {
    throw ChordLinkError('Não consegui abrir o link (sem internet ou o site não respondeu); $_paste');
  } finally {
    client.close(force: true);
  }
}

Future<List<int>> _readLimited(Stream<List<int>> body, int maxBytes, Duration timeout) {
  final out = BytesBuilder(copy: false);
  final done = Completer<List<int>>();
  late StreamSubscription<List<int>> sub;
  final timer = Timer(timeout, () {
    if (done.isCompleted) return;
    sub.cancel();
    done.completeError(TimeoutException('tempo', timeout));
  });
  sub = body.listen(
    (chunk) {
      if (done.isCompleted) return;
      out.add(chunk);
      if (out.length > maxBytes) {
        sub.cancel();
        timer.cancel();
        done.completeError(ChordLinkError(
            'A página é grande demais (mais de ${maxBytes ~/ (1024 * 1024)} MB) para ser uma cifra; $_paste'));
      }
    },
    onError: (Object e) {
      timer.cancel();
      if (!done.isCompleted) done.completeError(e);
    },
    onDone: () {
      timer.cancel();
      if (!done.isCompleted) done.complete(out.takeBytes());
    },
    cancelOnError: true,
  );
  return done.future;
}

// ---------------------------------------------------------------- extração

class ChordPage {
  ChordPage(this.text, {this.title, this.artist});

  /// No formato da cifra colada, com o tom e o capotraste da página na frente.
  final String text;
  final String? title;
  final String? artist;
}

/// O texto da cifra numa página do Cifra Club: o `<pre>`, sem as tablaturas e as tags.
ChordPage extractChordText(String html) {
  final pre = RegExp(r'<pre\b[^>]*>([\s\S]*?)</pre>', caseSensitive: false).firstMatch(html);
  if (pre == null) throw ChordLinkError('Não achei a cifra nesta página; $_paste');
  final body = _text(_removeByClass(pre.group(1)!, 'tablatura'));
  String? byId(String id) {
    final inner = _element(html, RegExp('<([a-z0-9]+)\\b[^>]*\\bid="$id"[^>]*>', caseSensitive: false))?.inner;
    final t = inner == null ? '' : _text(inner).replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? null : t;
  }

  String? tag(String name) {
    final m = RegExp('<$name\\b[^>]*>([\\s\\S]*?)</$name>', caseSensitive: false).firstMatch(html);
    final t = m == null ? '' : _text(m.group(1)!).replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? null : t;
  }

  final head = <String>[];
  final tom = byId('cifra_tom');
  if (tom != null) head.add(tom.replaceFirst(RegExp(r'^tom\s*:?\s*', caseSensitive: false), 'Tom: '));
  final capo = byId('cifra_capo');
  if (capo != null) head.add(capo);
  if (body.trim().isEmpty) throw ChordLinkError('Não achei a cifra nesta página; $_paste');
  return ChordPage([...head, body].join('\n'), title: tag('h1'), artist: tag('h2'));
}

/// O primeiro elemento cuja tag de abertura casa com [open] (grupo 1 = nome da tag), até a tag
/// que o fecha, contando as do mesmo nome dentro dele.
({int start, int end, String inner})? _element(String html, RegExp open) {
  final m = open.firstMatch(html);
  if (m == null) return null;
  final tags = RegExp('<(/?)${m.group(1)!}\\b[^>]*>', caseSensitive: false);
  var depth = 0;
  for (final t in tags.allMatches(html, m.start)) {
    depth += t.group(1)!.isEmpty ? 1 : -1;
    if (depth == 0) return (start: m.start, end: t.end, inner: html.substring(m.end, t.start));
  }
  return (start: m.start, end: html.length, inner: html.substring(m.end));
}

/// Tira os elementos com a classe [cls], com tudo dentro (inclusive spans dentro de spans).
String _removeByClass(String html, String cls) {
  final open = RegExp('<([a-z0-9]+)\\b[^>]*\\bclass="[^"]*\\b$cls\\b[^"]*"[^>]*>', caseSensitive: false);
  var s = html;
  for (var guard = 0; guard < 1000; guard++) {
    final e = _element(s, open);
    if (e == null) break;
    s = s.substring(0, e.start) + s.substring(e.end);
  }
  return s;
}

String _text(String html) =>
    _decode(html.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]*>'), ''));

const _named = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ', 'ordf': 'ª', 'ordm': 'º',
  'deg': '°', 'ndash': '–', 'mdash': '—', 'hellip': '…', 'laquo': '«', 'raquo': '»',
};
const _accents = {'acute': '́', 'grave': '̀', 'circ': '̂', 'tilde': '̃', 'uml': '̈'};
const _composed = {
  'á': 'á', 'é': 'é', 'í': 'í', 'ó': 'ó', 'ú': 'ú',
  'à': 'à', 'è': 'è', 'ì': 'ì', 'ò': 'ò', 'ù': 'ù',
  'â': 'â', 'ê': 'ê', 'î': 'î', 'ô': 'ô', 'û': 'û',
  'ã': 'ã', 'õ': 'õ', 'ñ': 'ñ',
  'ä': 'ä', 'ë': 'ë', 'ï': 'ï', 'ö': 'ö', 'ü': 'ü',
};

String _decode(String s) => s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
      final e = m.group(1)!;
      if (e.startsWith('#x') || e.startsWith('#X')) {
        final code = int.tryParse(e.substring(2), radix: 16);
        return code == null || code > 0x10FFFF ? m.group(0)! : String.fromCharCode(code);
      }
      if (e.startsWith('#')) {
        final code = int.tryParse(e.substring(1));
        return code == null || code > 0x10FFFF ? m.group(0)! : (code == 160 ? ' ' : String.fromCharCode(code));
      }
      final named = _named[e];
      if (named != null) return named;
      if (e == 'ccedil') return 'ç';
      if (e == 'Ccedil') return 'Ç';
      for (final entry in _accents.entries) {
        if (e.length == entry.key.length + 1 && e.endsWith(entry.key)) {
          final letter = e[0];
          final c = _composed['${letter.toLowerCase()}${entry.value}'];
          if (c != null) return letter == letter.toLowerCase() ? c : c.toUpperCase();
        }
      }
      return m.group(0)!;
    });
