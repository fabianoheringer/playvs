// Motor falso (spec 0004, R13 e testes A3 a A9): imita a ponte sem áudio. Nos testes o tempo
// anda por advance(); no modo de demonstração, por um relógio de parede.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'engine.dart';

class FakeSong {
  FakeSong(this.frames, {this.title = '', this.stems = const []});
  final int frames;
  final String title;

  /// [{id, role, bus}]
  final List<Map<String, Object>> stems;
}

class FakeEngine implements Engine {
  FakeEngine({this.demoReason = '', this.realtime = false});

  @override
  final String demoReason;

  /// Verdadeiro: o tempo anda sozinho (modo de demonstração).
  final bool realtime;

  /// Manifesto -> música. Sem entrada, a música tem 3 min e nenhum stem.
  final Map<String, FakeSong> songs = {};

  /// Pasta -> resposta de scanFolder.
  final Map<String, List<Map<String, Object>>> folders = {};

  /// Manifestos que falham no set_playlist.
  final Set<String> badPaths = {};

  /// Comandos recebidos, para os testes conferirem (os de ganho ficam em [gainCalls]).
  final List<String> calls = [];
  final List<String> gainCalls = [];

  bool failOpen = false;

  /// Conversões pedidas (origem, destino). O falso copia a origem para o destino na hora.
  final List<(String, String)> convertJobs = [];

  /// Origens que falham na conversão.
  final Set<String> badConvert = {};
  ConvertStatus _conv = ConvertStatus(const {'running': false, 'total': 0, 'finished': 0, 'errors': []});

  /// Imita a ponte dizendo que a linha do motor está travada.
  bool stale = false;
  bool _open = false;
  String _device = '';
  int _buffer = 256;
  List<String> _playlist = const [];
  int _song = 0;
  int _position = 0;
  int _clock = 0;
  int _transport = Transport.stopped;
  bool _ended = false;
  final List<EngineEvent> _events = [];
  final Map<String, int> counters = {
    'late_callbacks': 0,
    'missed_callbacks': 0,
    'disk_underruns': 0,
    'loopback_glitches': 0,
  };
  final Map<String, double> gains = {};

  /// Pulo programado (setJump) e os comandos recebidos, para os testes.
  int _jumpFrom = -1;
  int _jumpTo = 0;
  bool _jumpRepeat = false;
  final List<String> jumpCalls = [];
  int jumpsDone = 0;
  Timer? _timer;
  DateTime? _lastTick;

  @override
  bool get isDemo => true;

  int framesOf(int i) => framesOfManifest(_playlist[i]);
  /// Como o motor (spec 0004, R37): o `endSample` do manifesto, se houver, encurta a música.
  int framesOfManifest(String manifest) {
    final files = songs[manifest]?.frames ?? 48000 * 180;
    final end = _endOf.putIfAbsent(manifest, () => _readEnd(manifest));
    return end != null && end < files ? end : files;
  }

  final Map<String, int?> _endOf = {};

  static int? _readEnd(String manifest) {
    try {
      final f = File(manifest);
      if (!f.existsSync()) return null;
      return ((jsonDecode(f.readAsStringSync()) as Map<String, dynamic>)['endSample'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  void _emit(String type, {int value = 0, String detail = ''}) {
    _events.add(EngineEvent(type,
        clock: _clock, wallUs: DateTime.now().toUtc().microsecondsSinceEpoch, value: value, detail: detail));
  }

  /// Injeta um evento (teste A4). Falhas de áudio sobem o contador certo.
  void inject(String type, {String detail = ''}) {
    switch (type) {
      case 'DISK_UNDERRUN':
        counters['disk_underruns'] = counters['disk_underruns']! + 1;
      case 'MISSED_CALLBACK':
        counters['missed_callbacks'] = counters['missed_callbacks']! + 1;
      case 'LATE_CALLBACK':
        counters['late_callbacks'] = counters['late_callbacks']! + 1;
      case 'LOOPBACK_GLITCH':
        counters['loopback_glitches'] = counters['loopback_glitches']! + 1;
      case 'DEVICE_LOST':
        _transport = Transport.stopped;
    }
    _emit(type, detail: detail);
  }

  /// Avança o tempo do aparelho em [frames] amostras.
  void advance(int frames) {
    if (!_open) return;
    _clock += frames;
    if (_transport != Transport.playing) return;
    var left = frames;
    while (left > 0 && _transport == Transport.playing) {
      var room = framesOf(_song) - _position;
      if (_jumpFrom >= 0 && _jumpFrom >= _position && _jumpFrom - _position < room) {
        final toJump = _jumpFrom - _position;
        if (left >= toJump) {
          _position = _jumpTo;
          left -= toJump;
          jumpsDone++;
          _emit('JUMP', value: _jumpTo);
          if (!_jumpRepeat) _jumpFrom = -1;
          continue;
        }
        room = toJump + 1;
      }
      if (left < room) {
        _position += left;
        left = 0;
      } else {
        left -= room;
        _emit('SONG_ENDED', value: _song);
        if (_song + 1 < _playlist.length) {
          _song++;
          _position = 0;
          _emit('SONG_STARTED', value: _song);
        } else {
          _position = framesOf(_song);
          _transport = Transport.stopped;
          _ended = true;
        }
      }
    }
  }

  void _tick() {
    final now = DateTime.now();
    final last = _lastTick ?? now;
    _lastTick = now;
    advance((now.difference(last).inMicroseconds * 48000 / 1e6).round());
  }

  @override
  Future<DeviceList> devices(int deviceType) async =>
      DeviceList(deviceType == DeviceType.platformDefault ? ['Demonstração (sem áudio)'] : const [], 0);

  @override
  Future<EngineResult> open({
    required int deviceType,
    required String deviceName,
    required int bufferFrames,
    int loopbackInput = -1,
    String logPath = '',
  }) async {
    calls.add('open:$deviceType:$bufferFrames');
    if (failOpen) return EngineResult.error('PV_ERR_DEVICE', 'aparelho não encontrado: $deviceName');
    _open = true;
    _device = deviceName.isEmpty ? 'Demonstração (sem áudio)' : deviceName;
    _buffer = bufferFrames;
    _emit('DEVICE_OPENED');
    if (realtime) {
      _lastTick = DateTime.now();
      _timer = Timer.periodic(const Duration(milliseconds: 20), (_) => _tick());
    }
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> close() async {
    calls.add('close');
    _timer?.cancel();
    _timer = null;
    _open = false;
    _transport = Transport.stopped;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> setPlaylist(List<String> manifestPaths, {int startFrame = 0}) async {
    calls.add('set_playlist:${manifestPaths.join('|')}${startFrame > 0 ? '@$startFrame' : ''}');
    // O motor lê os manifestos de novo a cada lista.
    _endOf.clear();
    if (!_open) return EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
    if (_transport != Transport.stopped) return EngineResult.error('PV_ERR_STATE', 'tocando');
    for (final p in manifestPaths) {
      if (badPaths.contains(p)) {
        _emit('ERROR', detail: 'arquivo ausente: $p');
        return EngineResult.error('PV_ERR_IO', 'arquivo ausente: $p');
      }
    }
    if (startFrame < 0 || startFrame >= framesOfManifest(manifestPaths.first)) {
      return EngineResult.error('PV_ERR_INVALID_ARG', 'posição fora da música');
    }
    _playlist = List.of(manifestPaths);
    _song = 0;
    _position = startFrame;
    _jumpFrom = -1;
    _ended = false;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> setOutputProfile(String name, int clickChannel, int bandChannel, double clickDb, double bandDb) async {
    calls.add('profile:$name:$clickChannel:$bandChannel');
    return _open ? EngineResult.ok() : EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
  }

  @override
  Future<EngineResult> play() async {
    calls.add('play');
    if (!_open) return EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
    if (_playlist.isEmpty || _ended) return EngineResult.error('PV_ERR_STATE', 'sem lista');
    if (_transport == Transport.stopped) {
      _transport = Transport.playing;
      _emit('SONG_STARTED', value: _song);
    }
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> stop() async {
    calls.add('stop');
    _transport = Transport.stopped;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> nextSong() async {
    calls.add('next_song');
    if (_playlist.isEmpty) return EngineResult.error('PV_ERR_STATE', 'sem lista');
    if (_song + 1 < _playlist.length) {
      _emit('SONG_ENDED', value: _song);
      _song++;
      _position = 0;
      if (_transport == Transport.playing) _emit('SONG_STARTED', value: _song);
    }
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> setStemGain(String stemId, double gainDb) async {
    gainCalls.add('$stemId:${gainDb.toStringAsFixed(1)}');
    // Como o motor real: o canal tem de existir na música que está carregada (quando se conhecem os canais).
    if (_playlist.isNotEmpty) {
      final stems = songs[_playlist[_song]]?.stems ?? const [];
      if (stems.isNotEmpty && !stems.any((x) => x['id'] == stemId)) {
        return EngineResult.error('PV_ERR_INVALID_ARG', 'canal $stemId não existe na música carregada');
      }
    }
    gains[stemId] = gainDb;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> setJump(int fromFrame, int toFrame, {bool repeat = false}) async {
    jumpCalls.add('set:$fromFrame>$toFrame${repeat ? ':repeat' : ''}');
    if (!_open) return EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
    if (fromFrame == toFrame || fromFrame < 0 || toFrame < 0) {
      return EngineResult.error('PV_ERR_INVALID_ARG', 'pulo inválido');
    }
    _jumpFrom = fromFrame;
    _jumpTo = toFrame;
    _jumpRepeat = repeat;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> fadeStop(int milliseconds) async {
    calls.add('fade_stop:$milliseconds');
    if (!_open) return EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
    _transport = Transport.stopped;
    return EngineResult.ok();
  }

  /// Camadas de pad: o que foi carregado e se está ligada (motor falso).
  final List<String?> padFiles = List.filled(kPadLayers, null);
  final List<bool> padOn = List.filled(kPadLayers, false);
  final List<double> padGainDb = List.filled(kPadLayers, 0);
  final List<String> padCalls = [];

  @override
  Future<EngineResult> padLoad(int layer, String wavPath, {int fadeMs = 0}) async {
    padCalls.add('load:$layer:$wavPath:$fadeMs');
    if (!_open) return EngineResult.error('PV_ERR_STATE', 'aparelho fechado');
    if (layer < 0 || layer >= kPadLayers) return EngineResult.error('PV_ERR_INVALID_ARG', 'camada inválida');
    if (!File(wavPath).existsSync()) return EngineResult.error('PV_ERR_IO', 'arquivo ausente: $wavPath');
    padFiles[layer] = wavPath;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> padSet(int layer, bool on, {int fadeMs = 0}) async {
    padCalls.add('set:$layer:${on ? 1 : 0}:$fadeMs');
    if (layer < 0 || layer >= kPadLayers) return EngineResult.error('PV_ERR_INVALID_ARG', 'camada inválida');
    if (padFiles[layer] == null) return EngineResult.error('PV_ERR_STATE', 'camada sem loop');
    padOn[layer] = on;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> padSetGain(int layer, double gainDb) async {
    padCalls.add('gain:$layer:${gainDb.toStringAsFixed(1)}');
    if (layer < 0 || layer >= kPadLayers) return EngineResult.error('PV_ERR_INVALID_ARG', 'camada inválida');
    padGainDb[layer] = gainDb;
    return EngineResult.ok();
  }

  @override
  Future<EngineResult> clearJump() async {
    jumpCalls.add('clear');
    _jumpFrom = -1;
    return EngineResult.ok();
  }

  @override
  EngineStatus readStatus() {
    if (!_open) return EngineStatus.closed;
    return EngineStatus.parse(jsonEncode({'open': true, 'device': _device, 'stale': stale, 'stats': {
      'sample_rate': 48000,
      'buffer_frames': _buffer,
      'output_channels': 2,
      'input_channels': 0,
      'transport': _transport,
      'song_index': _song,
      'clock_sample': _clock,
      'song_position_sample': _position,
      'callbacks': _clock ~/ _buffer,
      ...counters,
      'driver_xruns': 0,
      'roundtrip_frames_measured': -1,
      'cpu_p99_10s': 0.02,
      'cpu_peak_total': 0.03,
      'private_bytes': 26 * 1024 * 1024,
    }}));
  }

  /// Medidores que os testes impõem; sem eles, tocando, cada stem da música (de [FakeSong.stems])
  /// mostra pico de -12 dBFS mais o ganho pedido, e parado, nada.
  EngineLevels? levels;

  @override
  EngineLevels readLevels() {
    if (levels != null) return levels!;
    if (!_open || _transport != Transport.playing || _playlist.isEmpty) return EngineLevels.none;
    final stems = songs[_playlist[_song]]?.stems ?? const [];
    final bus = [0.0, 0.0];
    final out = <Level>[];
    for (final s in stems) {
      final g = gains[s['id']] ?? 0;
      final peak = 0.25 * math.pow(10, g / 20).toDouble();
      out.add(Level(peak, peak * 0.5));
      final b = (s['bus'] as int?) ?? 1;
      if (b >= 0 && b < 2) bus[b] += peak;
    }
    return EngineLevels(_song, out, [for (final b in bus) Level(b, b * 0.5)]);
  }

  @override
  List<EngineEvent> pollEvents() {
    final out = List.of(_events);
    _events.clear();
    return out;
  }

  @override
  Future<EngineResult> songInfo(String manifestPath) async {
    final s = songs[manifestPath];
    if (s == null) return EngineResult.error('PV_ERR_IO', 'sem motor: não consigo ler $manifestPath');
    return EngineResult.ok({'title': s.title, 'frames': s.frames, 'stems': s.stems});
  }

  @override
  Future<EngineResult> scanFolder(String folder) async {
    final f = folders[folder];
    if (f == null) return EngineResult.error('NO_ENGINE', 'sem motor: a importação precisa da ponte');
    return EngineResult.ok({'files': f});
  }

  @override
  Future<EngineResult> genStemsStart(String folder, int songs, double minutes) async =>
      EngineResult.error('NO_ENGINE', 'sem motor: o gerador precisa da ponte');

  @override
  GenStatus genStemsStatus() => GenStatus(const {'running': false});

  @override
  Future<EngineResult> convertStart(List<(String, String)> jobs) async {
    if (folders.isEmpty) return EngineResult.error('NO_ENGINE', 'sem motor: a conversão precisa da ponte');
    convertJobs.addAll(jobs);
    final errors = <String>[];
    for (final (src, dst) in jobs) {
      if (badConvert.contains(src)) {
        errors.add('$src: arquivo corrompido');
        continue;
      }
      Directory(File(dst).parent.path).createSync(recursive: true);
      File(src).copySync(dst);
    }
    _conv = ConvertStatus({'running': false, 'total': jobs.length, 'finished': jobs.length, 'errors': errors});
    return EngineResult.ok(const {});
  }

  @override
  ConvertStatus convertStatus() => _conv;

  @override
  Future<void> dispose() async {
    _timer?.cancel();
  }
}
