// Interface do motor vista pelo app (spec 0004, Design). Duas implementações: a ponte nativa
// (FfiEngine, com áudio) e o motor falso (FakeEngine, para testes e modo de demonstração).
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

/// Tipos de aparelho (PV_DEVICE_* de engine.h).
class DeviceType {
  static const int asio = 1;
  static const int wasapiExclusive = 2;
  static const int ios = 3;

  /// Tipo padrão da plataforma (iPad: CoreAudio; Windows: ASIO).
  static int get platformDefault => Platform.isIOS ? ios : asio;
  static String name(int t) => switch (t) {
        asio => 'ASIO',
        wasapiExclusive => 'WASAPI exclusivo',
        ios => 'CoreAudio (iPad)',
        _ => 'tipo $t',
      };
}

/// Estado do transporte (PV_TRANSPORT_*).
class Transport {
  static const int stopped = 0;
  static const int preparing = 1;
  static const int playing = 2;
}

/// Resposta de um comando: {"ok":true,...} ou {"ok":false,"code":...,"error":...}.
class EngineResult {
  EngineResult(this.json);
  factory EngineResult.parse(String text) => EngineResult(jsonDecode(text) as Map<String, dynamic>);
  factory EngineResult.ok([Map<String, dynamic> extra = const {}]) => EngineResult({'ok': true, ...extra});
  factory EngineResult.error(String code, String error) => EngineResult({'ok': false, 'code': code, 'error': error});
  final Map<String, dynamic> json;
  bool get ok => json['ok'] == true;
  String get code => (json['code'] ?? '') as String;
  String get error => (json['error'] ?? '') as String;
  @override
  String toString() => ok ? 'ok' : '$code: $error';
}

/// Estatísticas do motor (pv_stats), lidas do cache da ponte.
class EngineStatus {
  EngineStatus({required this.open, this.device = '', Map<String, dynamic>? stats}) : stats = stats ?? const {};
  factory EngineStatus.parse(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    return EngineStatus(
      open: j['open'] == true,
      device: (j['device'] ?? '') as String,
      stats: (j['stats'] as Map<String, dynamic>?) ?? const {},
    ).._stale = j['stale'] == true;
  }
  static final closed = EngineStatus(open: false);

  final bool open;
  final String device;

  /// A ponte não lê o motor há mais de 1 s: a linha do motor está travada (driver?).
  bool get stale => _stale;
  bool _stale = false;
  final Map<String, dynamic> stats;

  int _i(String k) => (stats[k] as num?)?.toInt() ?? 0;
  double _d(String k) => (stats[k] as num?)?.toDouble() ?? 0;

  int get sampleRate => _i('sample_rate');
  int get bufferFrames => _i('buffer_frames');
  int get transport => _i('transport');
  int get songIndex => _i('song_index');
  int get clockSample => _i('clock_sample');
  int get songPositionSample => _i('song_position_sample');
  int get callbacks => _i('callbacks');
  int get lateCallbacks => _i('late_callbacks');
  int get missedCallbacks => _i('missed_callbacks');
  int get diskUnderruns => _i('disk_underruns');
  int get loopbackGlitches => _i('loopback_glitches');
  int get driverXruns => _i('driver_xruns');
  int get roundtripFrames => _i('roundtrip_frames_measured');
  int get outputLatencyFrames => _i('output_latency_frames');
  int get inputLatencyFrames => _i('input_latency_frames');
  int get outputChannels => _i('output_channels');
  int get inputChannels => _i('input_channels');
  int get clipped => _i('clipped_click') + _i('clipped_band');
  double get cpuP99 => _d('cpu_p99_10s');
  double get cpuPeakTotal => _d('cpu_peak_total');
  int get privateBytes => _i('private_bytes');

  /// Falhas de áudio que contam no contador do palco (spec 0003, R6).
  int get failures =>
      lateCallbacks + missedCallbacks + diskUnderruns + loopbackGlitches + (driverXruns > 0 ? driverXruns : 0);
}

/// Nível de um medidor (spec 0004, R34): pico e RMS lineares (1 = 0 dBFS).
class Level {
  const Level(this.peak, this.rms);
  static const silent = Level(0, 0);
  final double peak;
  final double rms;

  /// Em dBFS; -inf no silêncio.
  double get peakDb => toDb(peak);
  double get rmsDb => toDb(rms);
  static double toDb(double v) => v > 0 ? 20 * math.log(v) / math.ln10 : double.negativeInfinity;
}

/// Medidores do motor, do cache da ponte: um nível por stem, na ordem do manifesto da música
/// [song] da lista, e um por bus (click, banda).
class EngineLevels {
  const EngineLevels(this.song, this.stems, this.bus);
  factory EngineLevels.parse(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    Level lv(dynamic e) => Level(((e as List)[0] as num).toDouble(), (e[1] as num).toDouble());
    return EngineLevels(
      (j['song'] as num?)?.toInt() ?? -1,
      [for (final e in (j['stems'] as List?) ?? const []) lv(e)],
      [for (final e in (j['bus'] as List?) ?? const []) lv(e)],
    );
  }
  static const none = EngineLevels(-1, [], []);
  final int song;
  final List<Level> stems;
  final List<Level> bus;
}

class EngineEvent {
  EngineEvent(this.type, {this.clock = 0, this.wallUs = 0, this.value = 0, this.detail = ''});
  factory EngineEvent.fromJson(Map<String, dynamic> j) => EngineEvent(
        j['type'] as String,
        clock: (j['clock'] as num).toInt(),
        wallUs: (j['wall_us'] as num).toInt(),
        value: (j['value'] as num).toInt(),
        detail: (j['detail'] ?? '') as String,
      );
  static List<EngineEvent> parseList(String text) =>
      [for (final e in jsonDecode(text) as List) EngineEvent.fromJson(e as Map<String, dynamic>)];

  final String type;
  final int clock;
  final int wallUs;
  final int value;
  final String detail;

  DateTime get time =>
      wallUs > 0 ? DateTime.fromMicrosecondsSinceEpoch(wallUs, isUtc: true).toLocal() : DateTime.now();

  /// Eventos que são falha de áudio no contador.
  bool get isAudioFailure => const {
        'LATE_CALLBACK',
        'MISSED_CALLBACK',
        'DISK_UNDERRUN',
        'LOOPBACK_GLITCH',
        'DRIVER_XRUN',
      }.contains(type);

  @override
  String toString() => '$type($value, $detail)';
}

class DeviceList {
  DeviceList(this.names, this.defaultIndex);
  final List<String> names;
  final int defaultIndex;
}

class GenStatus {
  GenStatus(this.json);
  final Map<String, dynamic> json;
  bool get running => json['running'] == true;
  bool get done => json['done'] == true;
  int get song => (json['song'] as num?)?.toInt() ?? 0;
  int get songs => (json['songs'] as num?)?.toInt() ?? 0;
  int get stem => (json['stem'] as num?)?.toInt() ?? 0;
  int get stems => (json['stems'] as num?)?.toInt() ?? 0;
  String get error => (json['error'] ?? '') as String;
}

/// Conversão para 48 kHz na importação (spec 0004, R18).
class ConvertStatus {
  ConvertStatus(this.json);
  final Map<String, dynamic> json;
  bool get running => json['running'] == true;
  int get total => (json['total'] as num?)?.toInt() ?? 0;
  int get finished => (json['finished'] as num?)?.toInt() ?? 0;
  List<String> get errors => [for (final e in (json['errors'] as List?) ?? const []) e as String];
}

/// Camadas de pad que o motor toca ao mesmo tempo.
const int kPadLayers = 4;

abstract class Engine {
  /// Verdadeiro no motor falso (sem DLL): a faixa de estado mostra "demonstração".
  bool get isDemo;

  /// Motivo do modo de demonstração, quando houver.
  String get demoReason => '';

  Future<DeviceList> devices(int deviceType);
  Future<EngineResult> open({
    required int deviceType,
    required String deviceName,
    required int bufferFrames,
    int loopbackInput = -1,
    String logPath = '',
  });
  Future<EngineResult> close();
  /// Monta a lista parada. [startFrame] > 0 começa a primeira música nesse quadro (spec 0004, R20).
  Future<EngineResult> setPlaylist(List<String> manifestPaths, {int startFrame = 0});
  Future<EngineResult> setOutputProfile(String name, int clickChannel, int bandChannel, double clickDb, double bandDb);
  Future<EngineResult> play();
  Future<EngineResult> stop();
  Future<EngineResult> nextSong();
  Future<EngineResult> setStemGain(String stemId, double gainDb);

  /// Pulo programado na música atual, sem corte: ao chegar ao quadro [fromFrame], segue em
  /// [toFrame]. Com [repeat], repete a cada volta até [clearJump]. O motor manda o evento JUMP
  /// (value = destino) a cada pulo e JUMP_MISSED se o pulo não deu tempo.
  Future<EngineResult> setJump(int fromFrame, int toFrame, {bool repeat = false});
  Future<EngineResult> clearJump();

  /// Pausa com fade: a saída cai a zero em [milliseconds] e o transporte para na posição.
  Future<EngineResult> fadeStop(int milliseconds);

  /// Camadas de pad (spec 0018): até [kPadLayers] loops em RAM, somados ao bus do click, com a música
  /// parada ou tocando. [padLoad] lê o WAV (48 kHz, 0,1 a 120 s); ligada, a troca faz crossfade.
  Future<EngineResult> padLoad(int layer, String wavPath, {int fadeMs = 0});
  Future<EngineResult> padSet(int layer, bool on, {int fadeMs = 0});
  Future<EngineResult> padSetGain(int layer, double gainDb);

  /// Sem esperar: lê o cache.
  EngineStatus readStatus();
  List<EngineEvent> pollEvents();

  /// Sem esperar: medidores do cache (spec 0004, R34).
  EngineLevels readLevels();

  Future<EngineResult> songInfo(String manifestPath);
  Future<EngineResult> scanFolder(String folder);
  Future<EngineResult> genStemsStart(String folder, int songs, double minutes);
  GenStatus genStemsStatus();

  /// Converte WAVs para 48 kHz em linhas próprias da ponte: (origem, destino).
  Future<EngineResult> convertStart(List<(String, String)> jobs);

  /// Sem esperar.
  ConvertStatus convertStatus();

  Future<void> dispose();
}
