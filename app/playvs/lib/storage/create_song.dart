// Spec 0013: "Criar nova música" no app. Copia ou extrai os stems para a pasta do app (a origem não é
// tocada), converte para 48 kHz descartando a cópia, envia os dados e os stems à nuvem e põe na setlist.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../model/song_info.dart';
import '../model/zip_import.dart';
import 'cloud_storage.dart';
import 'library_storage.dart';
import 'site_session.dart';

/// Um stem a incluir: arquivo solto (ou de pasta) ou entrada de um .zip.
class StemSource {
  StemSource({required this.name, required this.size, required this.kind, this.file, this.zip, this.entry});
  final String name; // nome gravado na pasta da música
  final int size;
  String kind; // banda, click ou guia
  final String? file; // caminho do arquivo solto
  final String? zip; // caminho do .zip
  final String? entry; // entrada dentro do zip
}

class CreateSongException implements Exception {
  CreateSongException(this.message);
  final String message;
  @override
  String toString() => message;
}

String createNormalize(String v) {
  const from = 'àáâãäåèéêëìíîïòóôõöùúûüçñ';
  const to = 'aaaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in v.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _folderName(String title) {
  final n = title.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim().replaceAll(RegExp(r'[. ]+$'), '');
  return n.isEmpty ? 'musica' : n;
}

/// Pasta da música: a de uma tentativa anterior (mesmo id) ou uma livre dentro de [root].
String createFolderFor(String root, SongInfo info) {
  final base = _folderName(info.title);
  for (var k = 1;; k++) {
    final dir = p.join(root, k == 1 ? base : '$base ($k)');
    if (!Directory(dir).existsSync()) return dir;
    try {
      if (readSongInfo(dir)?.id == info.id) return dir;
    } on FormatException {
      // pasta de outra coisa: tenta o próximo nome
    }
  }
}

/// Recusa título+artista que já existem (na nuvem ou no app). [cloud] vem da lista da conta.
void checkNotDuplicate(ShowController c, SongInfo info, Iterable<({String title, String artist})> cloud) {
  final t = createNormalize(info.title), a = createNormalize(info.artist);
  for (final x in cloud) {
    if (createNormalize(x.title) == t && createNormalize(x.artist) == a) {
      throw CreateSongException('Já existe "${x.title}" na biblioteca (mesmo título e artista). Não criei de novo.');
    }
  }
  final like = c.songLike(info.title, info.artist, createNormalize);
  if (like != null && c.infoOf(like)?.id != info.id) {
    throw CreateSongException('Já existe "${like.title}" no app (mesmo título e artista). Não criei de novo.');
  }
}

/// Cria a música. [info] já traz id (UUID, o mesmo em novas tentativas) e os dados do formulário.
/// Devolve a pasta. Repetir com o mesmo [info] retoma sem reenviar o que já subiu.
Future<String> createSong({
  required ShowController c,
  required CloudStorage cloud,
  required String root,
  required SongInfo info,
  required List<StemSource> stems,
  required Iterable<({String title, String artist})> existing,
  CancelToken? cancel,
  Progress? onProgress,
  void Function(String status)? onStatus,
  /// Progresso geral de 0 a 1, que só cresce: copiar (até 25%), converter (até 40%), enviar (até 100%).
  void Function(double fraction)? onPercent,
}) async {
  var best = 0.0;
  void pct(double v) {
    if (v > best) best = v > 1 ? 1 : v;
    onPercent?.call(best);
  }
  double part(int d, int t, double from, double to) => t <= 0 ? to : from + (to - from) * (d / t).clamp(0.0, 1.0);
  pct(0);
  if (info.title.trim().isEmpty) throw CreateSongException('Dê um título à música.');
  if (stems.isEmpty) throw CreateSongException('Escolha ao menos um stem (arquivos, pasta ou .zip).');
  final names = <String>{};
  for (final s in stems) {
    if (!names.add(s.name.toLowerCase())) throw CreateSongException('Dois stems com o nome "${s.name}".');
  }
  final dest = createFolderFor(root, info);
  final resuming = File(p.join(dest, kSongInfoName)).existsSync();
  if (!resuming) checkNotDuplicate(c, info, existing);

  if (!resuming) {
    onStatus?.call('Copiando os stems...');
    Directory(dest).createSync(recursive: true);
    final total = stems.fold<int>(0, (s, x) => s + x.size);
    var done = 0;
    // Do zip, um zip por vez, só os stems escolhidos.
    final byZip = <String, List<StemSource>>{};
    for (final s in stems) {
      cancel?.check();
      if (s.zip != null) {
        byZip.putIfAbsent(s.zip!, () => []).add(s);
      } else {
        await File(s.file!).copy(p.join(dest, s.name));
        done += s.size;
        onProgress?.call(done, total);
        pct(part(done, total, 0, 0.25));
      }
    }
    for (final e in byZip.entries) {
      await extractZipStems(
        e.key,
        [for (final s in e.value) ZipStem(entry: s.entry!, name: s.name, size: s.size, kind: s.kind)],
        dest,
        cancel: cancel,
        onProgress: (d, _) {
          onProgress?.call(done + d, total);
          pct(part(done + d, total, 0, 0.25));
        },
      );
      done += e.value.fold<int>(0, (a, s) => a + s.size);
    }
    // Os tipos escolhidos viram os papéis que o importador lê (click e guia vão para o bus certo).
    File(p.join(dest, 'poc-manifest.json')).writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
      'stems': [
        for (final s in stems)
          {
            'file': s.name,
            'role': switch (s.kind) {
              'click' => 'click',
              'guia' => 'guide',
              _ => p.basenameWithoutExtension(s.name).toLowerCase(),
            },
          }
      ]
    }));
    writeSongInfo(dest, info);
  }

  pct(0.25);
  cancel?.check();
  if (c.songInFolder(dest) == null) {
    onStatus?.call('Convertendo para 48 kHz e descartando a cópia...');
    final problems = await c.addFolders([dest], discardOriginals: true);
    if (c.songInFolder(dest) == null) {
      throw CreateSongException(problems.isEmpty ? 'Não consegui importar os stems.' : problems.join('; '));
    }
  }
  pct(0.4);
  onStatus?.call('Enviando para a nuvem...');
  try {
    await cloud.uploadWithChart(dest, cancel: cancel, onProgress: (d, t) {
      onProgress?.call(d, t);
      pct(part(d, t, 0.4, 1));
    });
  } on SiteException catch (e) {
    if (e.code == 'musica_duplicada') throw CreateSongException('Já existe uma música com esse título e artista na biblioteca.');
    rethrow;
  }
  c.addToSetlist(c.songInFolder(dest)!);
  pct(1);
  return dest;
}
