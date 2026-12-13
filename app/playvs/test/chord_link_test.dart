// Spec 0007: A8 (R11, R12), cifra pelo link. A página HTML foi escrita para o teste, no formato
// do Cifra Club; o servidor é local.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_link.dart';
import 'package:playvs/model/chord_paste.dart';

const _page = '''
<!DOCTYPE html><html><head><title>Canção de Teste - Banda Exemplo - Cifra Club</title></head>
<body>
<h1 class="t1">Canção de Teste</h1>
<h2 class="t3"><a href="/banda-exemplo/">Banda Exemplo</a></h2>
<div class="cifra_header">
  <span id="cifra_tom">tom: <a class="js-modal-trigger">G</a></span>
  <span id="cifra_capo">Capotraste na 2ª casa</span>
</div>
<pre>[Intro] <b>G</b>  <b>D</b>  <b>Em</b>  <b>C</b>

<span class="tablatura"><span class="cnt">E|---0---3---|
B|---1---0---|</span></span>

[Primeira Parte]

<b>G</b>              <b>D/F#</b>
  Linha um &amp; dois &quot;de teste&quot;
<b>Em</b>             <b>C7M(9)</b>
  Linha&nbsp;tr&ecirc;s de teste &#233; aqui

[Refr&atilde;o]
<b>Am7</b>  <b>D4</b>  <b>D</b>
  Refr&atilde;o de teste
</pre>
<footer>rodapé</footer>
</body></html>
''';

void main() {
  group('link conhecido (R11)', () {
    test('hosts aceitos e recusados', () {
      for (final ok in [
        'https://www.cifraclub.com.br/banda-exemplo/cancao-de-teste/',
        'https://cifraclub.com.br/banda-exemplo/cancao-de-teste/',
        'https://m.cifraclub.com.br/banda-exemplo/cancao-de-teste/',
        'https://www.cifraclub.com/banda-exemplo/cancao/',
        '  https://www.cifraclub.com.br/x/y/  ',
      ]) {
        expect(chordLinkProblem(Uri.parse(ok.trim())), isNull, reason: ok);
        expect(looksLikeLink(ok), isTrue, reason: ok);
      }
      expect(chordLinkProblem(Uri.parse('http://www.cifraclub.com.br/x/y/')), contains('https'));
      expect(chordLinkProblem(Uri.parse('https://www.exemplo.com/x/')), contains('ainda não é lido pelo link'));
      expect(chordLinkProblem(Uri.parse('https://cifraclub.com.br.exemplo.com/x/')), isNotNull);
      expect(looksLikeLink('G  D  Em  C'), isFalse);
      expect(looksLikeLink('[Intro]\nhttps://www.cifraclub.com.br/x/\nG D'), isFalse);
    });

    test('a página vira o mesmo texto da cifra colada', () {
      final page = extractChordText(_page);
      expect(page.title, 'Canção de Teste');
      expect(page.artist, 'Banda Exemplo');
      expect(page.text, isNot(contains('<')));
      expect(page.text, isNot(contains('E|---')));
      expect(page.text, contains('Linha um & dois "de teste"'));
      expect(page.text, contains('Linha três de teste é aqui'));
      final p = parsePastedChart(page.text);
      // O mesmo que colar o texto que o site mostra.
      const pasted = 'Tom: G\nCapotraste na 2ª casa\n[Intro] G  D  Em  C\n\n[Primeira Parte]\n\n'
          'G              D/F#\n  Linha um & dois "de teste"\nEm             C7M(9)\n  Linha três de teste é aqui\n\n'
          '[Refrão]\nAm7  D4  D\n  Refrão de teste\n';
      expect(p.toChart(bpm: 60).write(), parsePastedChart(pasted).toChart(bpm: 60).write());
      expect(p.key, 'G');
      expect(p.capo, 2);
      expect(p.sections.map((s) => s.name), ['Intro', 'Verso 1', 'Refrão']);
      final c = p.toChart(bpm: 60, alreadySounding: true);
      expect([for (final b in c.sections[1].bars) b.slots.first.chord], ['G', 'D/F#', 'Em', 'C7M(9)']);
    });

    test('página sem cifra', () {
      expect(() => extractChordText('<html><body><h1>Nada</h1></body></html>'),
          throwsA(isA<ChordLinkError>().having((e) => e.message, 'message', contains('Não achei a cifra'))));
    });
  });

  group('download com limites (R12)', () {
    late HttpServer server;
    late String base;
    // Hosts de teste: localhost é o "site"; 127.0.0.1 é "outro host".
    const policy = ChordLinkPolicy(hosts: {'localhost'}, requireHttps: false);

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://localhost:${server.port}';
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/cifra/':
            expect(req.headers.value('user-agent'), contains('playvs'));
            expect(req.headers.value('cookie'), isNull);
            res.headers.contentType = ContentType.html;
            res.write(_page);
          case '/redireciona/':
            res.statusCode = 301;
            res.headers.set('location', '$base/cifra/');
          case '/outro-host/':
            res.statusCode = 302;
            res.headers.set('location', 'http://127.0.0.1:${server.port}/cifra/');
          case '/grande/':
            // 3 MB em pedaços, sem Content-Length.
            final chunk = utf8.encode('x' * 65536);
            for (var i = 0; i < 48; i++) {
              res.add(chunk);
            }
          case '/lenta/':
            await Future<void>.delayed(const Duration(milliseconds: 300));
            res.statusCode = 302;
            res.headers.set('location', '$base/devagar/');
          case '/devagar/':
            await Future<void>.delayed(const Duration(milliseconds: 300));
            res.write(_page);
          case '/torto/':
            res.statusCode = 302;
            res.headers.set('location', 'http://[::1');
          case '/sumiu/':
            res.statusCode = 404;
          default:
            res.statusCode = 500;
        }
        await res.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('baixa e segue redirecionamento no mesmo host', () async {
      final html = await fetchChordPage(Uri.parse('$base/redireciona/'), policy: policy);
      expect(extractChordText(html).title, 'Canção de Teste');
    });

    test('redirecionamento para outro host é recusado', () async {
      await expectLater(fetchChordPage(Uri.parse('$base/outro-host/'), policy: policy),
          throwsA(isA<ChordLinkError>().having((e) => e.message, 'message', contains('outro site'))));
    });

    test('página de 3 MB sem Content-Length é recusada', () async {
      await expectLater(fetchChordPage(Uri.parse('$base/grande/'), policy: policy),
          throwsA(isA<ChordLinkError>().having((e) => e.message, 'message', contains('grande'))));
    });

    test('tempo total conta os redirecionamentos', () async {
      await expectLater(
          fetchChordPage(Uri.parse('$base/lenta/'),
              policy: const ChordLinkPolicy(
                  hosts: {'localhost'}, requireHttps: false, timeout: Duration(milliseconds: 500))),
          throwsA(isA<ChordLinkError>().having((e) => e.message, 'message', contains('tempo'))));
    });

    test('redirecionamento malformado diz o motivo', () async {
      await expectLater(fetchChordPage(Uri.parse('$base/torto/'), policy: policy), throwsA(isA<ChordLinkError>()));
    });

    test('erro do site diz o motivo', () async {
      await expectLater(fetchChordPage(Uri.parse('$base/sumiu/'), policy: policy),
          throwsA(isA<ChordLinkError>().having((e) => e.message, 'message', contains('404'))));
    });

    test('a política padrão não aceita o servidor local', () async {
      await expectLater(fetchChordPage(Uri.parse('$base/cifra/')), throwsA(isA<ChordLinkError>()));
    });
  });
}
