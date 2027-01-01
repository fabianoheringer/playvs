// Dados do app (spec 0004, "Dados do app"): músicas, setlists, mix, tom do dia e saída.
// Gravados em app.json com "format": 1.
import 'dart:io' show Platform;

import '../engine/engine.dart' show DeviceType;
import 'audio_analysis.dart';
import 'container_path.dart';

class StemInfo {
  StemInfo({required this.id, required this.file, required this.role, required this.bus, this.channels = 1});
  factory StemInfo.fromJson(Map<String, dynamic> j) => StemInfo(
        id: j['id'] as String,
        file: j['file'] as String,
        role: (j['role'] ?? '') as String,
        bus: (j['bus'] as num?)?.toInt() ?? 1,
        channels: (j['channels'] as num?)?.toInt() ?? 1,
      );
  final String id;
  final String file;
  final String role;

  /// 0 = click (click e guia), 1 = banda.
  final int bus;
  final int channels;

  bool get isClickBus => bus == 0;

  Map<String, dynamic> toJson() => {'id': id, 'file': file, 'role': role, 'bus': bus, 'channels': channels};
}

class MixSetting {
  MixSetting({this.gainDb = 0, this.trimDb = 0, this.mute = false, this.solo = false});
  factory MixSetting.fromJson(Map<String, dynamic> j) => MixSetting(
        gainDb: (j['gainDb'] as num?)?.toDouble() ?? 0,
        trimDb: (j['trimDb'] as num?)?.toDouble() ?? 0,
        mute: j['mute'] == true,
        solo: j['solo'] == true,
      );
  double gainDb;

  /// Ganho de entrada do stem (knob, spec 0004, R35), somado ao fader.
  double trimDb;
  bool mute;
  bool solo;
  Map<String, dynamic> toJson() => {'gainDb': gainDb, 'trimDb': trimDb, 'mute': mute, 'solo': solo};
}

class Song {
  Song({
    required this.id,
    required this.title,
    required this.folder,
    required this.manifestPath,
    this.frames = 0,
    this.endFrame,
    List<StemInfo>? stems,
    Map<String, MixSetting>? mix,
    this.chartPath,
    this.analysis,
    this.error,
    List<String>? padLayers,
    this.syntheticGuideActive = true,
  })  : stems = stems ?? [],
        mix = mix ?? {},
        padLayers = padLayers ?? [];
  factory Song.fromJson(Map<String, dynamic> j) => Song(
        id: j['id'] as String,
        title: j['title'] as String,
        folder: rebaseContainerPath(j['folder'] as String),
        manifestPath: rebaseContainerPath(j['manifestPath'] as String),
        frames: (j['frames'] as num?)?.toInt() ?? 0,
        endFrame: (j['endFrame'] as num?)?.toInt(),
        stems: [for (final s in (j['stems'] as List? ?? const [])) StemInfo.fromJson(s as Map<String, dynamic>)],
        mix: {
          for (final e in (j['mix'] as Map<String, dynamic>? ?? const {}).entries)
            e.key: MixSetting.fromJson(e.value as Map<String, dynamic>)
        },
        syntheticGuideActive: j['syntheticGuideActive'] != false,
        padLayers: [for (final x in (j['padLayers'] as List? ?? const [])) x as String],
        chartPath: j['chartPath'] == null ? null : rebaseContainerPath(j['chartPath'] as String),
        analysis: j['analysis'] is Map<String, dynamic>
            ? SongAnalysis.fromJson(j['analysis'] as Map<String, dynamic>)
            : null,
      );

  final String id;
  String title;
  final String folder;
  final String manifestPath;
  /// Duração dos arquivos (o stem mais longo), em quadros a 48 kHz.
  int frames;

  /// Fim marcado na Montagem (spec 0004, R37), em quadros a 48 kHz; nulo = fim dos arquivos.
  /// Vai para o manifesto como `endSample`; nenhum arquivo de áudio muda.
  int? endFrame;
  List<StemInfo> stems;
  final Map<String, MixSetting> mix;
  String? chartPath;

  /// Camadas de pad ligadas nesta música (botão PAD do Palco, spec 0018): 'set:Nome' ou caminho de um pad.
  final List<String> padLayers;

  /// Guia sintética (spec 0020): com as duas guias na música, qual toca. Vale `true` quando só a
  /// sintética foi criada; a original continua no pacote, só muda o ganho.
  bool syntheticGuideActive;

  /// BPM, tom, compasso e início detectados nos WAVs (spec 0004, R19); nulo antes da análise.
  SongAnalysis? analysis;

  /// Erro da última importação ou montagem da lista (não é gravado).
  String? error;

  /// Quadros que tocam: até o fim marcado, ou o fim dos arquivos se ele vem antes.
  int get playFrames {
    final e = endFrame;
    return e != null && e > 0 && e < frames ? e : frames;
  }

  /// Duração que toca (Palco, Setlist, transporte), em segundos.
  double get seconds => playFrames / 48000.0;

  /// Duração dos arquivos, em segundos (linha do tempo da Montagem, que mostra o depois do fim).
  double get fileSeconds => frames / 48000.0;

  MixSetting mixOf(String stemId) => mix.putIfAbsent(stemId, MixSetting.new);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'folder': folder,
        'manifestPath': manifestPath,
        'frames': frames,
        if (endFrame != null) 'endFrame': endFrame,
        'stems': [for (final s in stems) s.toJson()],
        'mix': {for (final e in mix.entries) e.key: e.value.toJson()},
        if (chartPath != null) 'chartPath': chartPath,
        if (padLayers.isNotEmpty) 'padLayers': padLayers,
        if (!syntheticGuideActive) 'syntheticGuideActive': false,
        if (analysis != null) 'analysis': analysis!.toJson(),
      };
}

class Transition {
  static const String stop = 'parar';
  static const String follow = 'seguir';
}

class SetlistEntry {
  SetlistEntry({required this.songId, this.transpose = 0, this.transition = Transition.stop});
  factory SetlistEntry.fromJson(Map<String, dynamic> j) => SetlistEntry(
        songId: j['songId'] as String,
        transpose: (j['transpose'] as num?)?.toInt() ?? 0,
        transition: (j['transition'] ?? Transition.stop) as String,
      );
  final String songId;

  /// Tom do dia: semitons em relação ao tom da cifra (-11 a 11).
  int transpose;
  String transition;
  Map<String, dynamic> toJson() => {'songId': songId, 'transpose': transpose, 'transition': transition};
}

class Setlist {
  Setlist({required this.id, required this.name, List<SetlistEntry>? entries}) : entries = entries ?? [];
  factory Setlist.fromJson(Map<String, dynamic> j) => Setlist(
        id: j['id'] as String,
        name: j['name'] as String,
        entries: [for (final e in (j['entries'] as List? ?? const [])) SetlistEntry.fromJson(e as Map<String, dynamic>)],
      );
  final String id;
  String name;
  final List<SetlistEntry> entries;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'entries': [for (final e in entries) e.toJson()]};
}

class OutputSettings {
  OutputSettings({
    int? deviceType,
    this.deviceName = '',
    this.bufferFrames = 256,
    this.clickChannel = 0,
    this.bandChannel = 1,
    this.clickGainDb = 0,
    this.bandGainDb = 0,
    this.loopbackInput = -1,
    this.writeLog = true,
  }) : deviceType = deviceType ?? DeviceType.platformDefault;
  factory OutputSettings.fromJson(Map<String, dynamic> j) => OutputSettings(
        deviceType: Platform.isIOS ? DeviceType.ios : (j['deviceType'] as num?)?.toInt(),
        deviceName: (j['deviceName'] ?? '') as String,
        bufferFrames: (j['bufferFrames'] as num?)?.toInt() ?? 256,
        clickChannel: (j['clickChannel'] as num?)?.toInt() ?? 0,
        bandChannel: (j['bandChannel'] as num?)?.toInt() ?? 1,
        clickGainDb: (j['clickGainDb'] as num?)?.toDouble() ?? 0,
        bandGainDb: (j['bandGainDb'] as num?)?.toDouble() ?? 0,
        loopbackInput: (j['loopbackInput'] as num?)?.toInt() ?? -1,
        writeLog: j['writeLog'] != false,
      );
  int deviceType;
  String deviceName;
  int bufferFrames;
  int clickChannel;
  int bandChannel;
  double clickGainDb;
  double bandGainDb;
  int loopbackInput;
  bool writeLog;

  /// Nome do perfil para o log do motor.
  String get profileName => 'app-click$clickChannel-banda$bandChannel';

  Map<String, dynamic> toJson() => {
        'deviceType': deviceType,
        'deviceName': deviceName,
        'bufferFrames': bufferFrames,
        'clickChannel': clickChannel,
        'bandChannel': bandChannel,
        'clickGainDb': clickGainDb,
        'bandGainDb': bandGainDb,
        'loopbackInput': loopbackInput,
        'writeLog': writeLog,
      };
}

class AppData {
  AppData({Map<String, Song>? songs, List<Setlist>? setlists, this.currentSetlistId, OutputSettings? output, this.mixLocked = false, this.lastSeenVersion, this.checkForUpdates = true, this.stagePanelOpen = false, this.stageTab = 'cifras'})
      : songs = songs ?? {},
        setlists = setlists ?? [],
        output = output ?? OutputSettings();

  static const int currentFormat = 1;

  factory AppData.fromJson(Map<String, dynamic> j) {
    final format = (j['format'] as num?)?.toInt() ?? 1;
    if (format > currentFormat) {
      throw FormatException('app.json no formato $format; este app lê até $currentFormat');
    }
    return AppData(
      songs: {
        for (final s in (j['songs'] as List? ?? const []))
          (s as Map<String, dynamic>)['id'] as String: Song.fromJson(s)
      },
      setlists: [for (final s in (j['setlists'] as List? ?? const [])) Setlist.fromJson(s as Map<String, dynamic>)],
      currentSetlistId: j['currentSetlistId'] as String?,
      output: j['output'] == null ? null : OutputSettings.fromJson(j['output'] as Map<String, dynamic>),
      mixLocked: j['mixLocked'] == true,
      lastSeenVersion: j['lastSeenVersion'] as String?,
      checkForUpdates: j['checkForUpdates'] != false,
      stagePanelOpen: j['stagePanelOpen'] == true,
      stageTab: stageTabs.contains(j['stageTab']) ? j['stageTab'] as String : 'cifras',
    );
  }

  final Map<String, Song> songs;
  final List<Setlist> setlists;
  String? currentSetlistId;
  OutputSettings output;
  bool mixLocked;

  /// Última versão do app aberta neste notebook (spec 0005, R10); nula na primeira abertura.
  String? lastSeenVersion;

  /// Procurar atualizações ao abrir e a cada 6 h (spec 0005, R3).
  bool checkForUpdates;

  /// Abas do painel do Palco (spec 0004, R24).
  static const stageTabs = ['cifras', 'video', 'lyrics'];

  /// Painel do Palco expandido (R24).
  bool stagePanelOpen;

  /// Aba aberta no painel do Palco: um de [stageTabs] (R24).
  String stageTab;

  Setlist? get currentSetlist {
    for (final s in setlists) {
      if (s.id == currentSetlistId) return s;
    }
    return setlists.isEmpty ? null : setlists.first;
  }

  Map<String, dynamic> toJson() => {
        'format': currentFormat,
        'songs': [for (final s in songs.values) s.toJson()],
        'setlists': [for (final s in setlists) s.toJson()],
        if (currentSetlistId != null) 'currentSetlistId': currentSetlistId,
        'output': output.toJson(),
        'mixLocked': mixLocked,
        if (lastSeenVersion != null) 'lastSeenVersion': lastSeenVersion,
        'checkForUpdates': checkForUpdates,
        'stagePanelOpen': stagePanelOpen,
        'stageTab': stageTab,
      };
}

/// Identificador curto e único o bastante para músicas e setlists.
String newId() {
  final t = DateTime.now().microsecondsSinceEpoch;
  _counter = (_counter + 1) % 1000;
  return '${t.toRadixString(36)}${_counter.toRadixString(36)}';
}

int _counter = 0;
