// Spec 0005: versão (A9), notas de versão e conferência do manifesto (A4).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/update/manifest.dart';
import 'package:playvs/update/release_notes.dart';
import 'package:playvs/update/semver.dart';
import 'package:playvs/version.dart';

import 'update_test_helpers.dart';

void main() {
  test('app.json guarda lastSeenVersion e checkForUpdates; arquivo antigo liga a procura', () {
    final d = AppData()
      ..lastSeenVersion = '0.1.0'
      ..checkForUpdates = false;
    final back = AppData.fromJson(d.toJson());
    expect(back.lastSeenVersion, '0.1.0');
    expect(back.checkForUpdates, isFalse);
    final old = AppData.fromJson({'format': 1});
    expect(old.lastSeenVersion, isNull);
    expect(old.checkForUpdates, isTrue);
  });

  test('SemVer compara número a número', () {
    expect(SemVer.parse('0.10.0') > SemVer.parse('0.9.3'), isTrue);
    expect(SemVer.parse('v1.2.3'), SemVer(1, 2, 3));
    expect(SemVer.parse('1.0.0') > SemVer.parse('0.99.99'), isTrue);
    expect(SemVer.tryParse('1.2'), isNull);
    expect(SemVer.tryParse('1.2.3-beta'), isNull);
    expect(() => SemVer.parse('abc'), throwsFormatException);
  });

  test('A9: version.dart é igual ao version do pubspec', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)(\+\d+)?\s*$', multiLine: true).firstMatch(pubspec);
    expect(m, isNotNull);
    expect(appVersion, m![1]);
  });

  test('A9: as notas de versão têm a entrada da versão do app, com itens', () {
    final notes = parseReleaseNotes(File('NOTAS-DE-VERSAO.md').readAsStringSync());
    final mine = notes.where((n) => n.version == SemVer.parse(appVersion)).toList();
    expect(mine, hasLength(1));
    expect(mine.single.items, isNotEmpty);
    expect(notes.first.version, SemVer.parse(appVersion), reason: 'a versão do app é a mais nova das notas');
  });

  test('notas: títulos, datas, itens com continuação e ordem', () {
    final notes = parseReleaseNotes('''
# Notas

## 0.1.0 – 13/12/2026
- Primeira
- Segunda linha
  que continua

## 0.2.0 - 20/12/2026
- Nova
''');
    expect(notes.map((n) => '${n.version}'), ['0.2.0', '0.1.0']);
    expect(notes[1].date, '13/12/2026');
    expect(notes[1].items, ['Primeira', 'Segunda linha que continua']);
    expect(notesBetween(notes, after: SemVer(0, 1, 0)).map((n) => '${n.version}'), ['0.2.0']);
    expect(notesBetween(notes, after: SemVer(0, 0, 1), upTo: SemVer(0, 1, 0)).map((n) => '${n.version}'), ['0.1.0']);
  });

  group('A4: manifesto', () {
    final zip = fakeInstaller();
    Map<String, dynamic> j(String url) => manifestJson(url: url, zip: zip);

    test('manifesto bom do GitHub é aceito', () {
      final m = UpdateManifest.fromJson(
          j('https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-setup-0.2.0.exe'));
      expect(m.version, SemVer(0, 2, 0));
      expect(m.size, zip.length);
      expect(m.installer.fileName, 'playvs-setup-0.2.0.exe');
      expect(m.notes.first.version, SemVer(0, 2, 0));
    });

    test('http:// e outros domínios são recusados', () {
      for (final url in [
        'http://github.com/x.zip',
        'https://example.com/x.zip',
        'https://github.com.evil.io/x.zip',
        'file:///C:/x.zip',
      ]) {
        expect(() => UpdateManifest.fromJson(j(url)), throwsFormatException, reason: url);
      }
      expect(githubOnly(Uri.parse('https://release-assets.githubusercontent.com/a')), isTrue);
      expect(githubOnly(Uri.parse('https://objects.githubusercontent.com/a')), isTrue);
    });

    test('formato maior, versão, sha e tamanho inválidos são recusados', () {
      const ok = 'https://github.com/x.zip';
      expect(() => UpdateManifest.fromJson({...j(ok), 'format': 3}), throwsFormatException);
      expect(() => UpdateManifest.fromJson(manifestJson(url: ok, zip: zip, format: 1)), throwsFormatException,
          reason: 'formato 1 não tem instalador');
      final noInstaller = j(ok)..['windows'] = {'url': ok, 'sha256': '0' * 64, 'size': 1};
      expect(() => UpdateManifest.fromJson(noInstaller), throwsFormatException);
      expect(() => UpdateManifest.fromJson({...j(ok), 'version': 'nova'}), throwsFormatException);
      expect(() => UpdateManifest.fromJson(manifestJson(url: ok, zip: zip, sha: 'abc')), throwsFormatException);
      expect(() => UpdateManifest.fromJson(manifestJson(url: ok, zip: zip, size: 0)), throwsFormatException);
      expect(() => UpdateManifest.fromJson([1, 2]), throwsFormatException);
    });
  });
}
