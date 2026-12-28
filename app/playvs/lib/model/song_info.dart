// Dados da música para a biblioteca (spec 0010): artista, gênero, tom original, BPM etc., gravados
// em `playvs-song.json` na pasta da música. Campos que este app não conhece são guardados e
// regravados como vieram (outra versão ou o futuro serviço pode ter acrescentado).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'tempo_map.dart';

const String kSongInfoName = 'playvs-song.json';

/// Sobe quando o formato muda; a leitura de formatos antigos continua (spec 0010).
const int kSongInfoFormat = 1;

class SongInfo {
  SongInfo({
    required this.id,
    this.title = '',
    this.artist = '',
    this.genre = '',
    this.originalKey = '',
    this.bpm,
    List<TempoChange>? tempoChanges,
    this.timeSignature = '',
    this.durationSeconds,
    this.language = '',
    List<String>? tags,
    this.notes = '',
    this.updatedAt,
    Map<String, dynamic>? extra,
  })  : tempoChanges = tempoChanges ?? [],
        tags = tags ?? [],
        extra = extra ?? {};

  factory SongInfo.fromJson(Map<String, dynamic> j) {
    const known = {
      'format', 'id', 'title', 'artist', 'genre', 'originalKey', 'bpm', 'timeSignature',
      'durationSeconds', 'language', 'tags', 'notes', 'updatedAt', 'tempoChanges',
    };
    final id = j['id'];
    if (id is! String || id.isEmpty) throw const FormatException('playvs-song.json sem id');
    return SongInfo(
      id: id,
      title: (j['title'] ?? '') as String,
      artist: (j['artist'] ?? '') as String,
      genre: (j['genre'] ?? '') as String,
      originalKey: (j['originalKey'] ?? '') as String,
      bpm: (j['bpm'] as num?)?.toDouble(),
      tempoChanges: tempoChangesFromJson(j['tempoChanges']),
      timeSignature: (j['timeSignature'] ?? '') as String,
      durationSeconds: (j['durationSeconds'] as num?)?.toDouble(),
      language: (j['language'] ?? '') as String,
      tags: [for (final t in (j['tags'] as List? ?? const [])) t.toString()],
      notes: (j['notes'] ?? '') as String,
      updatedAt: j['updatedAt'] is String ? DateTime.tryParse(j['updatedAt'] as String) : null,
      extra: {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value},
    );
  }

  /// Identidade da música na biblioteca (UUID fixo): o caminho pode mudar, o id não.
  final String id;
  String title;
  String artist;
  String genre;
  String originalKey;
  double? bpm;

  /// Mudanças de BPM a partir de um compasso (spec 0014); vazio = um BPM só.
  List<TempoChange> tempoChanges;
  String timeSignature;
  double? durationSeconds;
  String language;
  List<String> tags;
  String notes;
  DateTime? updatedAt;

  /// Campos desconhecidos, preservados ao regravar (ex.: `ownerId` e `license`, do futuro).
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() => {
        ...extra,
        'format': kSongInfoFormat,
        'id': id,
        'title': title,
        'artist': artist,
        'genre': genre,
        'originalKey': originalKey,
        if (bpm != null) 'bpm': bpm,
        if (tempoChanges.isNotEmpty) 'tempoChanges': [for (final c in tempoChanges) c.toJson()],
        'timeSignature': timeSignature,
        if (durationSeconds != null) 'durationSeconds': durationSeconds,
        'language': language,
        'tags': tags,
        'notes': notes,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };
}

/// Lê `playvs-song.json` da pasta da música; nulo se não existe. Arquivo ilegível ou de um formato
/// mais novo que este app lança [FormatException] (o app não regrava o que não entende).
SongInfo? readSongInfo(String folder) {
  final f = File(p.join(folder, kSongInfoName));
  if (!f.existsSync()) return null;
  final j = jsonDecode(f.readAsStringSync());
  if (j is! Map<String, dynamic>) throw const FormatException('playvs-song.json inválido');
  final fmt = (j['format'] as num?)?.toInt() ?? 1;
  if (fmt > kSongInfoFormat) {
    throw FormatException('playvs-song.json é do formato $fmt; atualize o app');
  }
  return SongInfo.fromJson(j);
}

/// Grava de forma atômica (arquivo temporário e renomear) e marca a data de alteração.
void writeSongInfo(String folder, SongInfo info, {DateTime? now}) {
  info.updatedAt = (now ?? DateTime.now()).toUtc();
  final f = File(p.join(folder, kSongInfoName));
  final tmp = File('${f.path}.tmp');
  tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(info.toJson()));
  tmp.renameSync(f.path);
}

/// Dados iniciais para uma música que ainda não tem o arquivo: título da música, e BPM, tom e
/// compasso detectados (R19 da spec 0004) como sugestão.
SongInfo seedSongInfo({
  required String id,
  required String title,
  double? bpm,
  String? key,
  int? beatsPerBar,
  double? durationSeconds,
}) =>
    SongInfo(
      id: id,
      title: title,
      bpm: bpm == null ? null : double.parse(bpm.toStringAsFixed(1)),
      originalKey: key ?? '',
      timeSignature: beatsPerBar == null ? '' : '$beatsPerBar/4',
      durationSeconds: durationSeconds,
    );
