// O "cérebro" do app (spec 0004, Design): setlist, transporte, mix, faixa de estado e cifras.
// A tela só chama este controlador; ele fala com o motor pela interface Engine.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../engine/engine.dart';
import '../model/app_data.dart';
import '../model/audio_analysis.dart';
import '../model/chord_chart.dart';
import '../model/importer.dart';
import '../model/mix.dart';
import '../model/pitch_shift.dart';
import '../model/song_info.dart';
import '../model/synth_guide.dart' show isCountSection;
import '../model/store.dart';
import '../model/tempo_map.dart';
import '../model/waveform.dart';
import '../storage/pad_cloud.dart' show PadSyncState;
import 'pad_click_player.dart';
import 'pad_layers.dart';
import 'stage_cues.dart';

enum AlertLevel { info, warning, error }

/// "72" ou "128.5".
String formatBpm(double bpm) => bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : (bpm * 10 % 1 == 0 ? 1 : 2));

class StatusAlert {
  StatusAlert(this.level, this.text) : at = DateTime.now();
  final AlertLevel level;
  final String text;
  final DateTime at;
}

/// Analisa os WAVs de uma música (BPM, tom...). Nulo = cancelada (a música começou a tocar).
typedef SongAnalyzer = Future<SongAnalysis?> Function(AnalysisRequest request);

/// Lê ou calcula a forma de onda de uma música (R23). Nulo = cancelada (a música começou a tocar).
typedef WaveformLoader = Future<Waveform?> Function(WaveformRequest request);

class ShowController extends ChangeNotifier {
  ShowController({
    required this.engine,
    required this.store,
    required this.data,
    this.pollPeriod = const Duration(milliseconds: 250),
    bool autoPoll = true,
    bool? autoAnalyze,
    SongAnalyzer? analyzer,
    WaveformLoader? waveformLoader,
    bool? loadWaveforms,
  }) : autoAnalyze = autoAnalyze ?? autoPoll {
    _analyzer = analyzer ?? _isolateAnalyzer;
    // Nos testes (sem poll automático) a onda só vem de um carregador dado pelo teste.
    _waveformLoader = waveformLoader ?? ((loadWaveforms ?? autoPoll) ? _isolateWaveform : null);
    if (store.warning != null) alert = StatusAlert(AlertLevel.warning, store.warning!);
    if (engine.isDemo) {
      alert = StatusAlert(
        AlertLevel.warning,
        'Sem motor: demonstração${engine.demoReason.isEmpty ? '' : ' (${engine.demoReason})'}',
      );
    }
    if (autoPoll) _timer = Timer.periodic(pollPeriod, (_) => poll());
    padLayers.start();
  }

  static const int rate = 48000;

  final Engine engine;
  final AppStore store;
  final AppData data;
  final Duration pollPeriod;
  Timer? _timer;
  Timer? _saveTimer;

  // ------------------------------------------------------------ estado do palco

  /// Música escolhida (índice na setlist atual).
  int selected = 0;

  /// Trecho da setlist que está no motor: começa em [segmentStart] e tem [segmentLength] músicas.
  int segmentStart = 0;
  int segmentLength = 0;

  /// O motor tem o trecho que começa em [selected], na posição 0 ou na guardada.
  bool loaded = false;

  EngineStatus status = EngineStatus.closed;
  DateTime statusAt = DateTime.now();
  StatusAlert? alert;
  bool deviceLost = false;
  bool busy = false;

  /// Progresso da importação para a tela (ex.: conversão para 48 kHz); nulo fora dela.
  String? importStatus;

  /// Fração (0 a 1) da música que está sendo importada/convertida agora.
  double importProgress = 0;

  int failures = 0;
  DateTime? firstFailureAt;
  String? lastFailure;

  bool _segmentEnded = false;
  int _songEndedValue = -1;
  int _lastFailureCount = 0;

  final Map<String, ChordChart?> _charts = {};
  final Map<String, String> chartErrors = {};

  // Gerador de músicas de teste.
  GenStatus? genStatus;
  Timer? _genTimer;

  /// Controles de show do Palco: loop, pular seção, segurar, pausa com fade.
  late final StageCues cues = StageCues(this, onChanged: notifyListeners);

  /// Camadas de pad do Palco (spec 0018): criadas ao primeiro uso.
  late final PadLayers padLayers = PadLayers(this);

  /// Pad e Click da aba: vive aqui para o estado (tocando ou não) não depender de a aba estar aberta.
  /// Download dos pads da nuvem (janela de progresso e aviso "baixando").
  final PadSyncState padSync = PadSyncState();

  late final PadClickPlayer padClick = PadClickPlayer(this, onChanged: () => notifyListeners());

  bool get isOpen => status.open;
  bool get isPlaying => status.open && status.transport != Transport.stopped;
  bool get mixLocked => data.mixLocked;

  Setlist? get setlist => data.currentSetlist;
  List<SetlistEntry> get entries => setlist?.entries ?? const [];

  Song? songAt(int i) => (i >= 0 && i < entries.length) ? data.songs[entries[i].songId] : null;

  /// Música que soa (ou vai soar ao tocar).
  int get currentIndex {
    if (loaded && status.open) {
      final i = segmentStart + status.songIndex;
      if (i >= 0 && i < entries.length) return i;
    }
    return selected.clamp(0, entries.isEmpty ? 0 : entries.length - 1);
  }

  Song? get currentSong => songAt(currentIndex);
  SetlistEntry? get currentEntry => currentIndex < entries.length ? entries[currentIndex] : null;
  int get nextIndex => currentIndex + 1 < entries.length ? currentIndex + 1 : -1;

  /// Posição da música atual em segundos, interpolada entre leituras quando toca.
  double positionSeconds([DateTime? now]) {
    if (!status.open) return 0;
    // Recarregando por um pedido de posição (clique ou arraste na Montagem): vale o ponto pedido.
    if (!loaded) return _seeking ? (_seekTarget ?? 0) : 0;
    var s = status.songPositionSample / rate;
    // Logo depois de mudar a posição, o motor ainda pode mostrar a antiga por alguns blocos.
    final seek = _seekFrame;
    if (seek != null) {
      final pos = status.songPositionSample;
      final fresh = pos >= seek && pos < seek + 2 * rate;
      if (fresh || DateTime.now().difference(_seekAt).inMilliseconds > 1500) {
        _seekFrame = null;
      } else {
        s = seek / rate;
      }
    }
    if (status.transport == Transport.playing) {
      final dt = (now ?? DateTime.now()).difference(statusAt).inMicroseconds / 1e6;
      s += dt.clamp(0, 0.5);
    }
    final song = currentSong;
    if (song != null && song.frames > 0) s = s.clamp(0, song.seconds);
    return s;
  }

  /// O que está saindo na caixa agora: a posição menos a latência de saída do driver. É este
  /// instante que a Montagem marca, para a seção cair onde a pessoa ouviu.
  double heardSeconds([DateTime? now]) {
    final s = positionSeconds(now);
    if (!isPlaying) return s;
    return math.max(0, s - status.outputLatencyFrames / rate);
  }

  // ------------------------------------------------------------ leitura do motor

  /// Medidores da música [song] (spec 0004, R34): nível por id de stem e os buses (click, banda).
  /// Vazio quando o motor não está com essa música da setlist (outra tocando, ou a Montagem).
  ({Map<String, Level> stems, List<Level> bus}) levelsFor(Song song) {
    const none = (stems: <String, Level>{}, bus: <Level>[]);
    if (!loaded || !status.open) return none;
    final l = engine.readLevels();
    if (l.song < 0 || songAt(segmentStart + l.song) != song || l.stems.length != song.stems.length) return none;
    return (stems: {for (var i = 0; i < song.stems.length; i++) song.stems[i].id: l.stems[i]}, bus: l.bus);
  }

  // Diagnóstico de velocidade (iPad): amostras que o motor contou contra o relógio real, desde que a
  // interface abriu. Perto de 1,0000 é normal; abaixo de 1 a posição na tela atrasa em relação ao som.
  DateTime? _clockWall0;
  int _clockSample0 = 0;
  double? clockRatio;
  double clockSeconds = 0;

  void _trackClock() {
    if (!status.open) {
      _clockWall0 = null;
      clockRatio = null;
      return;
    }
    final w0 = _clockWall0;
    if (w0 == null) {
      _clockWall0 = statusAt;
      _clockSample0 = status.clockSample;
      return;
    }
    clockSeconds = statusAt.difference(w0).inMicroseconds / 1e6;
    clockRatio = clockSeconds >= 10 ? (status.clockSample - _clockSample0) / (clockSeconds * rate) : null;
  }

  // Diagnóstico da timeline: quanto a posição avança por segundo real, tocando sem parar. "motor" é a
  // posição da música que o motor informa; "tela" é a que o cursor usa (com a interpolação).
  DateTime? _posWall0;
  int _pos0 = 0;
  int _posLast = 0;
  double _cur0 = 0;
  double? posRatioEngine;
  double? posRatioScreen;
  double posSeconds = 0;

  // Diagnóstico do cursor da timeline: o quanto ele fica atrás da posição que o motor tem agora
  // (lida na hora), em segundos. Amostrado a cada ~200 ms pelo desenho da timeline, só tocando.
  DateTime _lagAt = DateTime.fromMillisecondsSinceEpoch(0);
  double lagLast = 0;
  double lagMax = 0;
  double lagAvg = 0;
  int lagN = 0;

  void sampleCursorLag() {
    final now = DateTime.now();
    if (!isPlaying || !loaded || now.difference(_lagAt).inMilliseconds < 200) return;
    _lagAt = now;
    final cursor = positionSeconds(now);
    final fresh = engine.readStatus().songPositionSample / rate;
    lagLast = fresh - cursor;
    lagN++;
    lagAvg += (lagLast - lagAvg) / (lagN < 50 ? lagN : 50);
    if (lagLast.abs() > lagMax.abs()) lagMax = lagLast;
  }

  void _trackPos() {
    if (!status.open || status.transport != Transport.playing || !loaded) {
      _posWall0 = null;
      return;
    }
    final p = status.songPositionSample;
    final w0 = _posWall0;
    if (w0 == null || p < _posLast) {
      _posWall0 = statusAt;
      _pos0 = p;
      _posLast = p;
      _cur0 = positionSeconds(statusAt);
      posRatioEngine = posRatioScreen = null;
      return;
    }
    _posLast = p;
    posSeconds = statusAt.difference(w0).inMicroseconds / 1e6;
    if (posSeconds < 10) return;
    posRatioEngine = (p - _pos0) / (posSeconds * rate);
    posRatioScreen = (positionSeconds(statusAt) - _cur0) / posSeconds;
  }

  void poll() {
    final before = status;
    status = engine.readStatus();
    statusAt = DateTime.now();
    _trackClock();
    _trackPos();
    for (final e in engine.pollEvents()) {
      _handleEvent(e);
      cues.onEvent(e);
    }
    cues.onPoll();
    if (status.open) {
      final f = status.failures;
      if (f > _lastFailureCount) {
        firstFailureAt ??= DateTime.now();
        failures = f;
      }
      _lastFailureCount = f;
    }
    if (_resendMixAfterStart) {
      _resendMixAfterStart = false;
      final song = currentSong;
      if (song != null) _sendMix(song);
    }
    if (_segmentEnded && status.transport == Transport.stopped) {
      _segmentEnded = false;
      final last = segmentStart + segmentLength - 1;
      loaded = false;
      if (last + 1 < entries.length) {
        selectSong(last + 1);
      } else {
        selected = last.clamp(0, entries.isEmpty ? 0 : entries.length - 1);
      }
    }
    if (loaded && status.open && status.transport != Transport.stopped) selected = currentIndex;
    if (before.open && !status.open) loaded = false;
    if (status.stale && !before.stale) {
      alert = StatusAlert(AlertLevel.error, 'O motor não responde (driver travado?): o estado na tela está parado');
    }
    if (autoAnalyze) _maybeAnalyze();
    notifyListeners();
  }

  void _handleEvent(EngineEvent e) {
    switch (e.type) {
      case 'DEVICE_LOST':
        deviceLost = true;
        loaded = false;
        alert = StatusAlert(AlertLevel.error, 'Interface desconectada: reabra em Saídas');
      case 'SONG_ENDED':
        _songEndedValue = e.value;
        if (_songEndedValue >= segmentLength - 1) _segmentEnded = true;
      case 'SONG_STARTED':
        _segmentEnded = false;
        // A música nova começa com a mix do manifesto, que pode ter sido gravado antes de uma
        // mudança (trecho "seguir"): manda de novo a mix atual dela.
        _sentGains.clear();
        _resendMixAfterStart = true;
      case 'ERROR':
        alert = StatusAlert(AlertLevel.error, 'Erro: ${e.detail}');
      case 'BUFFER_SIZE_CHANGED':
        alert = StatusAlert(AlertLevel.warning, 'O driver mudou o buffer para ${e.value}');
      case 'SAMPLE_RATE_CHANGED':
        alert = StatusAlert(AlertLevel.error, 'A taxa mudou para ${e.value} Hz: o motor só toca a 48 kHz');
      default:
        if (e.isAudioFailure) {
          firstFailureAt ??= e.time;
          final what = switch (e.type) {
            'DISK_UNDERRUN' => 'disco atrasou${e.detail.isEmpty ? '' : ' (${e.detail})'}',
            'MISSED_CALLBACK' => 'buffer perdido',
            'LATE_CALLBACK' => 'processamento atrasado',
            'LOOPBACK_GLITCH' => 'falha no teste de retorno',
            'DRIVER_XRUN' => 'o driver avisou falha',
            _ => e.type,
          };
          lastFailure = '$what às ${_hms(e.time)}';
          alert = StatusAlert(AlertLevel.error, 'Falha de áudio: $lastFailure');
        }
    }
  }

  static String _hms(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  /// Aviso na faixa de estado vindo de fora do controlador (ex.: a atualização, spec 0005).
  void showAlert(StatusAlert a) {
    alert = a;
    notifyListeners();
  }

  void resetFailures() {
    failures = 0;
    firstFailureAt = null;
    lastFailure = null;
    _lastFailureCount = status.failures;
    notifyListeners();
  }

  // ------------------------------------------------------------ aparelho

  Future<EngineResult> openDevice() async {
    busy = true;
    notifyListeners();
    try {
      return await _openDevice();
    } catch (e) {
      alert = StatusAlert(AlertLevel.error, 'A interface não abriu: $e');
      return EngineResult.error('DART', '$e');
    } finally {
      busy = false;
      poll();
    }
  }

  Future<EngineResult> _openDevice() async {
    final o = data.output;
    String logPath = '';
    if (o.writeLog) {
      final dir = Directory(p.join(store.dir, 'logs'));
      try {
        dir.createSync(recursive: true);
        final t = DateTime.now();
        final stamp = '${t.year}${_two(t.month)}${_two(t.day)}-${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';
        logPath = p.join(dir.path, 'show-$stamp.jsonl');
      } catch (_) {}
    }
    final r = await engine.open(
      deviceType: o.deviceType,
      deviceName: o.deviceName,
      bufferFrames: o.bufferFrames,
      loopbackInput: o.loopbackInput,
      logPath: logPath,
    );
    lastLogPath = r.ok ? logPath : lastLogPath;
    if (r.ok) {
      deviceLost = false;
      loaded = false;
      _lastFailureCount = 0;
      await applyOutputProfile();
      alert = StatusAlert(AlertLevel.info, 'Interface aberta');
      poll();
      await _load(selected);
    } else {
      alert = StatusAlert(AlertLevel.error, 'A interface não abriu: ${r.error}');
    }
    return r;
  }

  String? lastLogPath;

  static String _two(int v) => v.toString().padLeft(2, '0');

  Future<void> closeDevice() async {
    busy = true;
    notifyListeners();
    try {
      final r = await engine.close();
      if (!r.ok) alert = StatusAlert(AlertLevel.error, 'A interface não fechou direito: ${r.error}');
    } finally {
      loaded = false;
      busy = false;
      poll();
    }
  }

  /// Fecha a interface e a ponte (fim do app).
  Future<void> shutdown() async {
    _timer?.cancel();
    _cancelAnalysis();
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      save();
    }
    await engine.dispose();
  }

  Future<EngineResult> applyOutputProfile() async {
    final o = data.output;
    return engine.setOutputProfile(o.profileName, o.clickChannel, o.bandChannel, o.clickGainDb, o.bandGainDb);
  }

  void updateOutput(void Function(OutputSettings o) change) {
    change(data.output);
    save();
    if (status.open) applyOutputProfile();
    notifyListeners();
  }

  // ------------------------------------------------------------ transporte

  /// Trecho que vai para o motor a partir de [i]: [i] e as seguintes enquanto a transição for
  /// "seguir" (spec 0004, Música atual).
  List<int> segmentFrom(int i) {
    final out = <int>[i];
    var k = i;
    while (k + 1 < entries.length && entries[k].transition == Transition.follow) {
      out.add(++k);
    }
    return out;
  }

  /// Escolhe a música [i] com o transporte parado. Tocando, não faz nada.
  Future<bool> selectSong(int i) async {
    if (isPlaying || i < 0 || i >= entries.length) return false;
    selected = i;
    notifyListeners();
    return _load(i);
  }

  /// Quadro onde a música começa a tocar: se a 1ª seção da cifra é a "Contagem" (spec 0020, R3b), é o
  /// "Início do 1º compasso" dela (a mesma marca `inicio:` de sempre); o áudio antes fica sem tocar e
  /// nada é apagado. Sem a seção, é o começo dos arquivos.
  int beginFrame(Song song) {
    final chart = chartFor(song);
    if (chart == null) return 0;
    final spans = chart.timeline().sections;
    if (spans.length < 2 || !isCountSection(spans.first.name)) return 0;
    final f = (chart.beatToSeconds(spans.first.startBeat) * rate).round();
    return f.clamp(0, song.playFrames > 1 ? song.playFrames - 1 : 0);
  }

  Future<bool> _load(int i, {int? startFrame}) async {
    startFrame ??= songAt(i) == null ? 0 : beginFrame(songAt(i)!);
    loaded = false;
    cues.reset();
    if (!status.open || entries.isEmpty || i < 0 || i >= entries.length) {
      notifyListeners();
      return false;
    }
    final seg = segmentFrom(i);
    final paths = <String>[];
    final loadedIds = <String>{};
    for (final k in seg) {
      final song = songAt(k);
      if (song == null) {
        alert = StatusAlert(AlertLevel.error, 'Música ${k + 1} não está na biblioteca');
        notifyListeners();
        return false;
      }
      final tone = entries[k].transpose;
      if (!toneReady(song, tone)) {
        alert = StatusAlert(AlertLevel.error,
            'Tom ${tone > 0 ? '+' : ''}$tone de "${song.title}" não está preparado. Na Setlist, toque em Preparar tom antes do show');
        notifyListeners();
        return false;
      }
      final over = toneFileOverrides(song, tone);
      try {
        writeManifest(song);
        if (over.isNotEmpty) writeManifest(song, path: toneManifestPath(song, tone), fileOverrides: over);
      } catch (e) {
        // Sem o manifesto o motor só devolveria "manifesto ausente": diz já o que houve de verdade.
        final gone = !Directory(song.folder).existsSync();
        final why = gone
            ? 'a pasta da música sumiu do aparelho (${song.folder}). Tire a música da setlist e adicione de novo em Adicionar música'
            : 'não consegui gravar o manifesto: $e';
        song.error = gone ? 'arquivos sumiram do aparelho' : why;
        alert = StatusAlert(AlertLevel.error, 'Não deu para carregar "${song.title}": $why');
        notifyListeners();
        return false;
      }
      paths.add(over.isEmpty ? song.manifestPath : toneManifestPath(song, tone));
      loadedIds.add(song.id);
    }
    var r = await engine.setPlaylist(paths, startFrame: startFrame);
    if (!r.ok && r.error.contains('PV_ERR_STATE')) {
      // O motor diz que está tocando ou preparando (o estado na tela pode estar atrasado): para, espera e tenta de novo.
      final st = await engine.stop();
      if (st.ok && await _waitStopped()) r = await engine.setPlaylist(paths, startFrame: startFrame);
      if (!r.ok && r.error.contains('PV_ERR_STATE')) {
        alert = StatusAlert(AlertLevel.error,
            'O motor não parou para carregar a música (o áudio pode ter sido interrompido). Feche e abra a interface em Saídas.');
        notifyListeners();
        return false;
      }
    }
    if (!r.ok) {
      final bad = songAt(i);
      bad?.error = r.error;
      alert = StatusAlert(AlertLevel.error, 'Não deu para carregar "${bad?.title ?? '?'}": ${r.error}');
      notifyListeners();
      return false;
    }
    for (final k in seg) {
      songAt(k)?.error = null;
    }
    segmentStart = i;
    segmentLength = seg.length;
    _segmentEnded = false;
    _loadedPaths = paths;
    _loadedSongIds = loadedIds;
    _sentGains.clear(); // o motor recomeça com a mix do manifesto: nada do que foi mandado antes vale
    loaded = true;
    poll();
    return true;
  }

  Future<void> play() async {
    if (!status.open) {
      alert = StatusAlert(AlertLevel.warning, 'Abra a interface em Saídas para tocar');
      notifyListeners();
      return;
    }
    if (isPlaying) return;
    if (!loaded && !await _load(selected)) return;
    _cancelAnalysis(); // o disco é do motor enquanto toca
    final r = await engine.play();
    if (!r.ok) alert = StatusAlert(AlertLevel.error, 'Não tocou: ${r.error}');
    poll();
  }

  Future<void> stop() async {
    if (!status.open) return;
    final r = await engine.stop();
    if (!r.ok) alert = StatusAlert(AlertLevel.error, 'Não parou: ${r.error}');
    poll();
  }

  /// Barra de espaço (spec 0004, R10): tocando, pausa na hora (a posição fica guardada); parado,
  /// toca dali.
  Future<void> togglePlayPause() => isPlaying ? stop() : play();

  double? _pendingSeek;
  bool _seeking = false;

  /// Uma mudança de posição está em andamento: a posição lida ainda pode ser a antiga.
  bool get isSeeking => _seeking;
  int? _seekFrame;
  DateTime _seekAt = DateTime.now();

  /// Leva a música atual para [seconds] (Montagem, R20). Tocando, para, remonta a lista na posição
  /// e volta a tocar; parado, só posiciona. Pedidos seguidos (arrastar a barra) viram o último.
  Future<void> seekCurrent(double seconds) async {
    _pendingSeek = seconds;
    _seekTarget = seconds; // enquanto o motor recarrega, a posição mostrada é a pedida (não volta a 0)
    if (_seeking) return;
    _seeking = true;
    try {
      while (_pendingSeek != null) {
        final target = _pendingSeek!;
        _pendingSeek = null;
        await _seekOnce(target);
      }
    } finally {
      _seeking = false;
      _seekTarget = null;
      notifyListeners();
    }
  }
  double? _seekTarget;

  /// "Fim da música aqui" (spec 0004, R37): a música [song] passa a acabar em [seconds]; nulo
  /// ("Tirar o fim") volta ao fim dos arquivos. Só o manifesto e o app.json mudam. Tocando, para
  /// antes (o fim é ali). Se a música está no motor, recarrega já, com o cursor antes do fim.
  /// Devolve o texto para a Montagem mostrar.
  Future<String> setSongEnd(Song song, double? seconds) async {
    int? frame;
    if (seconds != null) {
      frame = (seconds * rate).round();
      if (frame <= 0) return 'O fim precisa ficar depois do começo da música.';
      if (frame >= song.frames) frame = null; // no fim dos arquivos ou depois: é o mesmo que não ter
    }
    final isCurrent = currentSong == song;
    var pos = isCurrent ? positionSeconds() : 0.0;
    if (isCurrent && isPlaying) {
      pos = heardSeconds();
      final r = await engine.stop();
      if (!r.ok || !await _waitStopped()) {
        poll();
        return 'Não consegui parar a música para marcar o fim${r.ok ? '' : ': ${r.error}'}.';
      }
    }
    song.endFrame = frame;
    save();
    try {
      writeManifest(song);
    } catch (e) {
      song.error = 'não consegui gravar o manifesto: $e';
    }
    if (isCurrent && status.open) await _seekOnce(math.min(pos, (song.playFrames - 1) / rate));
    notifyListeners();
    final at = song.seconds;
    return frame == null
        ? 'Fim tirado: a música toca até o fim dos arquivos.'
        : 'Fim da música em ${_precise(at)}. O áudio depois dele não toca; nada foi apagado.';
  }

  static String _precise(double seconds) {
    final ms = (seconds * 1000).round();
    return '${ms ~/ 60000}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}';
  }

  Future<void> _seekOnce(double seconds) async {
    if (!status.open) {
      alert = StatusAlert(AlertLevel.warning, 'Abra a interface em Saídas para tocar');
      notifyListeners();
      return;
    }
    final i = currentIndex;
    final song = songAt(i);
    if (song == null) return;
    final last = song.playFrames > 0 ? song.playFrames - 1 : 0;
    final frame = (seconds * rate).round().clamp(0, last);
    final wasPlaying = isPlaying;
    if (wasPlaying) {
      final r = await engine.stop();
      if (!r.ok || !await _waitStopped()) {
        alert = StatusAlert(AlertLevel.error, 'Não consegui parar para mudar a posição${r.ok ? '' : ': ${r.error}'}');
        poll();
        return;
      }
    }
    selected = i;
    if (!await _load(i, startFrame: frame)) return;
    _seekFrame = frame;
    _seekAt = DateTime.now();
    if (wasPlaying) await play();
    notifyListeners();
  }

  /// Um comando de navegação por vez: duas batidas rápidas no pedal não pulam duas músicas
  /// com o índice velho.
  bool _navigating = false;

  Future<void> _nav(Future<void> Function() action) async {
    if (_navigating) return;
    _navigating = true;
    try {
      await action();
    } finally {
      _navigating = false;
    }
  }

  Future<void> next() => _nav(_next);
  Future<void> previous() => _nav(_previous);

  Future<void> _next() async {
    if (entries.isEmpty) return;
    if (isPlaying) {
      final idx = currentIndex;
      if (idx + 1 < segmentStart + segmentLength) {
        final r = await engine.nextSong();
        if (!r.ok) alert = StatusAlert(AlertLevel.error, 'Próxima falhou: ${r.error}');
        // Espera o motor trocar, para a próxima batida não usar o índice velho.
        for (var i = 0; i < 40 && r.ok && currentIndex == idx; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          poll();
        }
      } else if (idx + 1 < entries.length) {
        // A próxima não está no motor: para, carrega e toca (corta a atual).
        final r = await engine.stop();
        if (!r.ok || !await _waitStopped()) {
          alert = StatusAlert(AlertLevel.error, 'Não consegui parar para ir à próxima${r.ok ? '' : ': ${r.error}'}');
          poll();
          return;
        }
        if (await selectSong(idx + 1)) await play();
      }
      poll();
      return;
    }
    if (selected + 1 < entries.length) await selectSong(selected + 1);
  }

  Future<void> _previous() async {
    if (isPlaying || entries.isEmpty) return;
    final pos = loaded ? status.songPositionSample : 0;
    if (pos < 3 * rate && selected > 0) {
      await selectSong(selected - 1);
    } else {
      await selectSong(selected);
    }
  }

  Future<bool> _waitStopped() async {
    for (var i = 0; i < 40; i++) {
      poll();
      if (!isPlaying) return true;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return false;
  }

  // ------------------------------------------------------------ mix

  void setGain(Song song, String stemId, double db) {
    if (mixLocked) return;
    song.mixOf(stemId).gainDb = db.clamp(-60.0, 6.0);
    _mixChanged(song);
  }

  /// Knob de ganho de entrada do stem (R35), somado ao fader; passos de 0,5 dB.
  void setTrim(Song song, String stemId, double db) {
    if (mixLocked) return;
    song.mixOf(stemId).trimDb = ((db.clamp(kTrimMinDb, kTrimMaxDb)) * 2).round() / 2;
    _mixChanged(song);
  }

  void toggleMute(Song song, String stemId) {
    if (mixLocked) return;
    final m = song.mixOf(stemId);
    m.mute = !m.mute;
    _mixChanged(song);
  }

  /// Guia sintética ou original (spec 0020): só uma das duas toca; a outra continua no pacote.
  void setSyntheticGuideActive(Song song, bool synthetic) {
    if (mixLocked || song.syntheticGuideActive == synthetic) return;
    song.syntheticGuideActive = synthetic;
    _mixChanged(song);
  }

  /// Tira uma stem da música (para "Refazer" a guia sintética), sem apagar o arquivo.
  void removeStem(Song song, String stemId) {
    song.stems.removeWhere((x) => x.id == stemId);
    song.mix.remove(stemId);
  }

  void toggleSolo(Song song, String stemId) {
    if (mixLocked) return;
    final m = song.mixOf(stemId);
    m.solo = !m.solo;
    _mixChanged(song);
  }

  /// Mudo rápido do Palco para todos os stems de um papel (click, guide).
  void toggleRoleMute(Song song, String role) {
    if (mixLocked) return;
    final ids = [
      for (final s in song.stems)
        if (s.role == role) s.id,
    ];
    if (ids.isEmpty) return;
    final mute = !ids.every((id) => song.mixOf(id).mute);
    for (final id in ids) {
      song.mixOf(id).mute = mute;
    }
    _mixChanged(song);
  }

  /// Mudo rápido da banda toda: todos os stems que saem no bus da banda (tudo menos click e guia).
  /// Só muta ou desmuta o que é da banda; o mudo de cada stem em separado continua o mesmo para
  /// quem não foi tocado quando todos já estavam mudos.
  void toggleBandMute(Song song, {bool force = false}) {
    if (mixLocked && !force) return;
    final ids = _bandIds(song);
    if (ids.isEmpty) return;
    final mute = !ids.every((id) => song.mixOf(id).mute);
    for (final id in ids) {
      song.mixOf(id).mute = mute;
    }
    _mixChanged(song);
  }

  bool bandMuted(Song song) {
    final ids = _bandIds(song);
    return ids.isNotEmpty && ids.every((id) => song.mixOf(id).mute);
  }

  List<String> _bandIds(Song song) => [
        for (final s in song.stems)
          if (s.bus == 1) s.id,
      ];

  bool roleMuted(Song song, String role) {
    final ids = [
      for (final s in song.stems)
        if (s.role == role) s.id,
    ];
    return ids.isNotEmpty && ids.every((id) => song.mixOf(id).mute);
  }

  /// Expande ou recolhe o painel da cifra no Palco (spec 0004, R24).
  void setStagePanelOpen(bool open) {
    if (data.stagePanelOpen == open) return;
    data.stagePanelOpen = open;
    saveSoon();
    notifyListeners();
  }

  /// Escolhe a aba do painel do Palco; escolher uma aba com o painel recolhido o expande.
  void setStageTab(String tab) {
    if (!AppData.stageTabs.contains(tab)) return;
    if (data.stageTab == tab && data.stagePanelOpen) return;
    data.stageTab = tab;
    data.stagePanelOpen = true;
    saveSoon();
    notifyListeners();
  }

  void setMixLocked(bool v) {
    data.mixLocked = v;
    save();
    notifyListeners();
  }

  /// Ganho que o motor já confirmou para cada stem da música atual.
  final Map<String, double> _sentGains = {};
  bool _resendMixAfterStart = false;

  void _mixChanged(Song song) {
    if (loaded && status.open && currentSong?.id == song.id) _sendMix(song);
    saveSoon();
    notifyListeners();
  }

  /// Queda de ganho do Solo Click (0 = normal), aplicada à banda e à guia sem mexer no mix salvo.
  double duckDb = 0;

  void setDuck(double db) {
    duckDb = db;
    final song = currentSong;
    if (song != null && loaded && status.open) _sendMix(song);
  }

  /// Queda geral de ganho (fade de entrada e saída do Pad e Click), 0 = normal.
  double allDb = 0;

  void setAllDuck(double db) {
    allDb = db;
    final song = currentSong;
    if (song != null && loaded && status.open) _sendMix(song);
  }

  /// Troca de música tocando (duplo toque no cartão): a atual sai com fade até o fim do compasso e a
  /// escolhida entra com fade de entrada. Parado, só escolhe.
  bool switching = false;
  Timer? _switchRamp;

  Future<void> switchTo(int i) async {
    if (switching || i < 0 || i >= entries.length) return;
    if (!isPlaying) {
      await selectSong(i);
      return;
    }
    if (i == currentIndex) return;
    switching = true;
    try {
      final song = currentSong;
      final chart = song == null ? null : chartFor(song);
      var ms = 1500;
      if (chart != null) {
        final pos = positionSeconds();
        final bar = (chart.secondsToBeat(pos) / chart.beatsPerBar).floor() + 1;
        ms = ((chart.beatToSeconds(bar * chart.beatsPerBar.toDouble()) - pos) * 1000).round().clamp(300, 10000);
      }
      await engine.clearJump();
      cues.reset();
      final r = await engine.fadeStop(ms);
      if (!r.ok) {
        showAlert(StatusAlert(AlertLevel.warning, 'Não consegui trocar de música: ${r.error}'));
        return;
      }
      for (var t = 0; t < (ms + 1500) ~/ 25 && isPlaying; t++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        poll();
      }
      if (isPlaying || !await selectSong(i)) return;
      _switchRamp?.cancel();
      var db = -60.0;
      setAllDuck(db);
      await play();
      const stepMs = 40, fadeInMs = 900;
      _switchRamp = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
        db += 60.0 / (fadeInMs / stepMs);
        if (db >= 0) {
          db = 0;
          t.cancel();
        }
        setAllDuck(db);
      });
    } finally {
      switching = false;
      notifyListeners();
    }
  }

  /// Manifestos que estão na playlist do motor agora (a última carga que deu certo).
  List<String> _loadedPaths = const [];
  Set<String> _loadedSongIds = const {};

  void _sendMix(Song song) {
    // O motor só aceita ganho de canal da música que ele tem carregada: de outra música dá
    // PV_ERR_INVALID_ARG. Se ela não está na playlist dele, não manda nada (a mix vai na próxima carga).
    if (!_loadedSongIds.contains(song.id)) return;
    final gains = effectiveGains(song, duckDb: duckDb, allDb: allDb);
    for (final e in gains.entries) {
      final key = '${song.id}/${e.key}';
      if (_sentGains[key] == e.value) continue;
      engine.setStemGain(e.key, e.value).then((r) {
        // Só guarda o que deu certo: se falhou, a próxima mudança manda de novo.
        if (r.ok) {
          _sentGains[key] = e.value;
        } else {
          _sentGains.remove(key);
          alert = StatusAlert(AlertLevel.warning,
              'Ganho de ${e.key} não aplicado em "${song.title}": ${r.error} (motor com ${_loadedPaths.length} música(s) carregada(s), tocando a ${status.songIndex + 1}ª)');
          notifyListeners();
        }
      });
    }
  }

  // ------------------------------------------------------------ setlists e músicas

  Setlist ensureSetlist() {
    final s = setlist;
    if (s != null) return s;
    final fresh = Setlist(id: newId(), name: 'Setlist');
    data.setlists.add(fresh);
    data.currentSetlistId = fresh.id;
    return fresh;
  }

  void newSetlist(String name) {
    if (isPlaying) return;
    final s = Setlist(id: newId(), name: name);
    data.setlists.add(s);
    chooseSetlist(s.id);
  }

  void chooseSetlist(String id) {
    if (isPlaying) return;
    data.currentSetlistId = id;
    selected = 0;
    loaded = false;
    save();
    if (status.open) _load(0);
    notifyListeners();
  }

  void renameSetlist(Setlist s, String name) {
    s.name = name;
    save();
    notifyListeners();
  }

  void deleteSetlist(Setlist s) {
    if (isPlaying) return;
    data.setlists.remove(s);
    if (data.currentSetlistId == s.id) data.currentSetlistId = data.setlists.isEmpty ? null : data.setlists.first.id;
    selected = 0;
    loaded = false;
    save();
    notifyListeners();
  }

  /// A música dessa pasta já está no app (importada antes)?
  Song? songInFolder(String folder) {
    for (final x in data.songs.values) {
      if (p.equals(x.folder, folder)) return x;
    }
    return null;
  }

  /// A música da nuvem com esse id já está no app (em qualquer pasta)? Evita duplicar a mesma música.
  Song? songWithCloudId(String cloudId) {
    for (final x in data.songs.values) {
      if (infoOf(x)?.id == cloudId) return x;
    }
    return null;
  }

  /// Música do app com o mesmo título e artista (sem acento nem caixa), para não duplicar a que já existe.
  Song? songLike(String title, String artist, String Function(String) norm) {
    final t = norm(title), a = norm(artist);
    for (final x in data.songs.values) {
      final i = infoOf(x);
      if (norm(i?.title.isNotEmpty == true ? i!.title : x.title) == t && norm(i?.artist ?? '') == a) return x;
    }
    return null;
  }

  /// A música já está na setlist atual?
  bool isInSetlist(Song song) => setlist?.entries.any((e) => e.songId == song.id) ?? false;

  /// Quantas vezes a cifra de cada música foi relida do disco: a Montagem aberta troca o que mostra.
  final Map<String, int> chartReloads = {};

  /// Relê a cifra do disco (mudou por fora, ex.: veio da nuvem).
  void reloadChart(Song song) {
    chartReloads[song.id] = (chartReloads[song.id] ?? 0) + 1;
    _charts.remove(song.id);
    chartErrors.remove(song.id);
    notifyListeners();
  }

  /// Põe uma música que já está no app no fim da setlist atual (se ainda não estiver nela).
  void addToSetlist(Song song) {
    final s = ensureSetlist();
    if (s.entries.any((e) => e.songId == song.id)) return;
    s.entries.add(SetlistEntry(songId: song.id));
    save();
    notifyListeners();
  }

  /// Acrescenta canais prontos (WAV de 48 kHz já gravados em [Song.folder]/playvs-48k) a uma música que
  /// já está no app: entram no manifesto e na mix com o ganho padrão. Parado; recarrega a música.
  Future<bool> addStems(Song song, List<StemInfo> stems) async {
    if (isPlaying || stems.isEmpty) return false;
    final ids = song.stems.map((x) => x.id).toSet();
    for (final st in stems) {
      if (ids.add(st.id)) song.stems.add(st);
    }
    try {
      writeManifest(song);
    } catch (e) {
      alert = StatusAlert(AlertLevel.warning, 'Não consegui gravar o manifesto: $e');
    }
    save();
    loaded = false;
    notifyListeners();
    if (status.open && entries.isNotEmpty) await _load(selected);
    return true;
  }

  /// Importa pastas de WAVs e põe as músicas no fim da setlist atual. Devolve os problemas.
  Future<List<String>> addFolders(List<String> folders, {bool discardOriginals = false}) async {
    final problems = <String>[];
    final s = ensureSetlist();
    for (final f in folders) {
      final existing = data.songs.values.where((x) => p.equals(x.folder, f)).toList();
      importStatus = 'Lendo ${p.basename(f)}...';
      importProgress = 0;
      notifyListeners();
      ImportResult r;
      try {
        r = await importFolder(
          engine,
          f,
          id: existing.isEmpty ? null : existing.first.id,
          discardOriginals: discardOriginals,
          onProgress: (done, total) {
            importStatus = 'Convertendo ${p.basename(f)} para 48 kHz: $done de $total';
            importProgress = total == 0 ? 1 : done / total;
            notifyListeners();
          },
        );
      } catch (e) {
        r = ImportResult(null, ['erro na importação: $e']);
      }
      problems.addAll(r.problems.map((x) => '${p.basename(f)}: $x'));
      final song = r.song;
      if (song == null) continue;
      if (existing.isNotEmpty) {
        song.mix.addAll(existing.first.mix);
        // O fim marcado (R37) vale para a pasta reimportada; o manifesto é regravado ao carregar.
        song.endFrame = existing.first.endFrame;
      }
      data.songs[song.id] = song;
      _charts.remove(song.id);
      // Pasta administrada pelo app (cache da nuvem): reimportar não duplica a música na setlist.
      if (!(discardOriginals && s.entries.any((e) => e.songId == song.id))) s.entries.add(SetlistEntry(songId: song.id));
    }
    importStatus = null;
    save();
    if (!isPlaying) {
      loaded = false;
      if (status.open) await _load(selected);
    }
    notifyListeners();
    return problems;
  }

  void removeEntry(int i, {bool reload = true}) {
    if (isPlaying || i < 0 || i >= entries.length) return;
    entries.removeAt(i);
    try {
      pruneUnusedTones();
    } catch (_) {}
    if (selected >= entries.length) selected = entries.isEmpty ? 0 : entries.length - 1;
    loaded = false;
    save();
    if (reload && status.open && entries.isNotEmpty) _load(selected);
    notifyListeners();
  }

  /// Volta a carregar no motor a música escolhida (depois de um loop temporário, por exemplo). Parado.
  Future<void> reselect(int i) async {
    if (isPlaying || entries.isEmpty) return;
    selected = i.clamp(0, entries.length - 1);
    loaded = false;
    notifyListeners();
    if (status.open) await _load(selected);
  }

  void moveEntry(int from, int to) {
    if (isPlaying || from == to) return;
    final e = entries.removeAt(from);
    entries.insert(to.clamp(0, entries.length), e);
    selected = to.clamp(0, entries.length - 1);
    loaded = false;
    save();
    if (status.open) _load(selected);
    notifyListeners();
  }

  void setTranspose(int i, int semitones) {
    entries[i].transpose = semitones.clamp(-kMaxToneShift, kMaxToneShift);
    final song = songAt(i);
    if (!isPlaying && song != null && songNeedsTone(song)) loaded = false; // o motor precisa do manifesto do tom novo
    save();
    _scheduleTone(i);
    notifyListeners();
  }

  // ------------------------------------------------------------ tom do áudio (spec 0019)

  /// Progresso (0 a 1) do preparo do tom, por "música/semitons"; ausente = não está preparando.
  final Map<String, double> toneProgress = {};
  final Map<String, String> toneErrors = {};
  final Map<String, Completer<void>> _toneCancel = {};
  Timer? _toneTimer;

  String toneKey(Song song, int semitones) => '${song.id}/$semitones';

  /// O item da setlist [i] está pronto para tocar no tom escolhido?
  bool toneReadyAt(int i) {
    final song = songAt(i);
    return song == null || toneReady(song, entries[i].transpose);
  }

  bool tonePreparingAt(int i) {
    final song = songAt(i);
    return song != null && toneProgress.containsKey(toneKey(song, entries[i].transpose));
  }

  /// Prepara o tom do item [i] logo depois que o usuário parar de mexer (1,5 s).
  void _scheduleTone(int i) {
    _toneTimer?.cancel();
    final song = songAt(i);
    if (song == null) return;
    final n = entries[i].transpose;
    // Só o que está sendo preparado e não vale mais é cancelado: o tom antigo desse item.
    for (final k in _toneCancel.keys.toList()) {
      if (k.startsWith('${song.id}/') && k != toneKey(song, n)) _toneCancel[k]?.complete();
    }
    if (n == 0 || !songNeedsTone(song) || toneReady(song, n)) return;
    _toneTimer = Timer(const Duration(milliseconds: 1500), () => prepareToneAt(i));
  }

  /// Converte o áudio do item [i] para o tom escolhido (fora do show; não roda tocando).
  Future<void> prepareToneAt(int i) async {
    final song = songAt(i);
    if (song == null || i >= entries.length || isPlaying) return;
    final n = entries[i].transpose;
    final key = toneKey(song, n);
    if (n == 0 || toneProgress.containsKey(key) || toneReady(song, n)) return;
    final cancel = Completer<void>();
    _toneCancel[key] = cancel;
    toneProgress[key] = 0;
    toneErrors.remove(key);
    notifyListeners();
    try {
      await prepareTone(song, n, cancel: cancel.future, onProgress: (v) {
        toneProgress[key] = v;
        notifyListeners();
      });
    } on ToneCancelled {
      // o usuário mudou o tom ou cancelou
    } catch (e) {
      toneErrors[key] = '$e';
    } finally {
      toneProgress.remove(key);
      _toneCancel.remove(key);
      if (!isPlaying) loaded = false;
      try {
        pruneUnusedTones();
      } catch (_) {}
      notifyListeners();
    }
  }

  void cancelTone(int i) {
    final song = songAt(i);
    if (song != null) _toneCancel[toneKey(song, entries[i].transpose)]?.complete();
  }

  /// Apaga as versões de tom que nenhum item da setlist usa mais.
  void pruneUnusedTones() {
    for (final song in data.songs.values) {
      final keep = <int>{
        for (final sl in data.setlists)
          for (final e in sl.entries)
            if (e.songId == song.id) e.transpose,
      };
      pruneTones(song, keep);
    }
  }

  void setTransition(int i, String transition) {
    if (isPlaying) return;
    entries[i].transition = transition;
    loaded = false;
    save();
    if (status.open) _load(selected);
    notifyListeners();
  }

  // ------------------------------------------------------------ cifra

  /// Rascunhos da Montagem com alterações não salvas, por música (spec 0004, R26): ficam na
  /// memória ao trocar de tela ou de música, até "Salvar" ou "Descartar".
  final Map<String, ChordChart> arrangeDrafts = {};

  /// Grava todos os rascunhos da Montagem (aviso ao sair dela); devolve os erros, vazio se gravou
  /// tudo. O que não gravou continua como rascunho.
  List<String> saveArrangeDrafts() {
    final errors = <String>[];
    for (final id in arrangeDrafts.keys.toList()) {
      final song = data.songs[id];
      final d = arrangeDrafts[id]!;
      if (song == null) {
        arrangeDrafts.remove(id);
        continue;
      }
      try {
        ChordChart.parse(d.write());
      } on ChordChartError catch (e) {
        errors.add('${song.title}: $e');
        continue;
      }
      final err = saveChart(song, d);
      if (err != null) {
        errors.add('${song.title}: $err');
      } else {
        arrangeDrafts.remove(id);
      }
    }
    return errors;
  }

  // ------------------------------------------------ BPM e compasso: uma fonte só (dados da música)
  final Map<String, (DateTime, SongInfo?)> _infos = {};

  /// Dados da música (`playvs-song.json`), relidos só quando o arquivo muda. Nulo se não existe.
  SongInfo? infoOf(Song song) {
    final f = File(p.join(song.folder, kSongInfoName));
    if (!f.existsSync()) return null;
    final m = f.lastModifiedSync();
    final hit = _infos[song.id];
    if (hit != null && hit.$1 == m) return hit.$2;
    SongInfo? info;
    try {
      info = readSongInfo(song.folder);
    } catch (_) {
      info = null;
    }
    _infos[song.id] = (m, info);
    return info;
  }

  static final _tsRe = RegExp(r'^(\d+)\s*/\s*(4|8)$');

  /// Põe na [chart] o BPM e o compasso dos dados da música: eles mandam em tudo (Palco, Montagem,
  /// seções pela guia, acordes). O BPM e o compasso escritos na cifra em arquivo não valem mais.
  void unifyTiming(Song song, ChordChart chart) {
    final info = infoOf(song);
    if (info == null) return;
    final bpm = info.bpm;
    if (bpm != null && bpm >= 20 && bpm <= 400) chart.bpm = bpm;
    chart.tempoChanges = normalizeTempoChanges(info.tempoChanges, chart.bpm);
    final m = _tsRe.firstMatch(info.timeSignature.trim());
    if (m != null) {
      chart.beatsPerBar = int.parse(m.group(1)!).clamp(1, 16);
      chart.beatUnit = int.parse(m.group(2)!);
    }
  }

  /// Grava BPM e/ou compasso nos dados da música (cria o arquivo se faltar) e atualiza a cifra
  /// aberta na memória. [onlyIfEmpty]: só preenche o que os dados ainda não têm (sugestões).
  void setSongTiming(Song song, {double? bpm, String? timeSignature, bool onlyIfEmpty = false}) {
    final info = infoOf(song) ?? SongInfo(id: song.id, title: song.title);
    var changed = false;
    if (bpm != null && (!onlyIfEmpty || info.bpm == null)) {
      info.bpm = bpm;
      changed = true;
    }
    if (timeSignature != null && (!onlyIfEmpty || !_tsRe.hasMatch(info.timeSignature.trim()))) {
      info.timeSignature = timeSignature;
      changed = true;
    }
    if (!changed) return;
    try {
      writeSongInfo(song.folder, info);
    } catch (_) {
      return;
    }
    _infos.remove(song.id);
    final chart = _charts[song.id];
    if (chart != null) unifyTiming(song, chart);
    notifyListeners();
  }

  /// Grava as mudanças de BPM (spec 0014) nos dados da música; vale já para o Palco e a Montagem.
  void setTempoChanges(Song song, List<TempoChange> changes) {
    final info = infoOf(song) ?? SongInfo(id: song.id, title: song.title);
    info.tempoChanges = normalizeTempoChanges(changes, info.bpm ?? _charts[song.id]?.bpm ?? 120);
    try {
      writeSongInfo(song.folder, info);
    } catch (_) {
      return;
    }
    _infos.remove(song.id);
    final chart = _charts[song.id];
    if (chart != null) unifyTiming(song, chart);
    notifyListeners();
  }

  ChordChart? chartFor(Song song) {
    if (_charts.containsKey(song.id)) {
      final c = _charts[song.id];
      if (c != null) unifyTiming(song, c); // dados da música podem ter mudado (diálogo, outro lugar)
      return c;
    }
    ChordChart? chart;
    chartErrors.remove(song.id);
    final path = song.chartPath ?? p.join(song.folder, kChartName);
    final f = File(path);
    if (f.existsSync()) {
      try {
        chart = ChordChart.parse(f.readAsStringSync());
        unifyTiming(song, chart);
        song.chartPath = path;
      } on ChordChartError catch (e) {
        chartErrors[song.id] = e.toString();
      } catch (e) {
        chartErrors[song.id] = 'não consegui ler $path: $e';
      }
    }
    _charts[song.id] = chart;
    return chart;
  }

  /// Lê um arquivo de cifra escolhido pelo usuário; devolve o erro, ou nulo se deu certo.
  String? loadChartText(Song song, String text) {
    try {
      final chart = ChordChart.parse(text);
      return saveChart(song, chart);
    } on ChordChartError catch (e) {
      return e.toString();
    }
  }

  /// Grava a cifra na pasta da música; devolve o erro, ou nulo se deu certo.
  String? saveChart(Song song, ChordChart chart) {
    // Cifra vinda de fora com BPM/compasso e dados da música vazios: os dados passam a ter esses valores.
    setSongTiming(song, bpm: chart.bpm, timeSignature: '${chart.beatsPerBar}/${chart.beatUnit}', onlyIfEmpty: true);
    unifyTiming(song, chart);
    final path = p.join(song.folder, kChartName);
    try {
      File(path).writeAsStringSync(chart.write(), flush: true);
    } catch (e) {
      return 'não consegui gravar $path: $e';
    }
    song.chartPath = path;
    _charts[song.id] = chart;
    chartErrors.remove(song.id);
    save();
    // Criou ou tirou a seção "Contagem": o ponto onde a música começa mudou; parado, volta a carregar.
    final begin = beginFrame(song);
    final changed = (_beginOf[song.id] ?? 0) != begin;
    _beginOf[song.id] = begin;
    if (changed && !isPlaying && status.open && entries.isNotEmpty && currentSong?.id == song.id) {
      _load(selected);
    }
    notifyListeners();
    return null;
  }

  final Map<String, int> _beginOf = {};

  /// Transposição do dia em semitons para a música [i].
  int transposeOf(int i) => i >= 0 && i < entries.length ? entries[i].transpose : 0;

  /// Tom original: o da cifra, ou o detectado nos WAVs (R19).
  String? keyOf(Song song) => chartFor(song)?.key ?? song.analysis?.key;

  /// BPM: o da cifra, ou o detectado no click (R19).
  double? bpmOf(Song song) => chartFor(song)?.bpm ?? song.analysis?.bpm;

  /// Tom do dia para mostrar (tom original transposto), ou nulo.
  String? dayKey(int i) {
    final song = songAt(i);
    if (song == null) return null;
    final key = keyOf(song);
    if (key == null) return null;
    return transposeKey(key, transposeOf(i));
  }

  // ------------------------------------------------------------ BPM e tom pelos WAVs (R19)

  final bool autoAnalyze;
  late final SongAnalyzer _analyzer;
  bool _analyzing = false;
  Isolate? _analysisIsolate;

  /// Música sendo analisada agora (para a tela dizer "detectando").
  String? analyzingSongId;

  void _maybeAnalyze() {
    if (_analyzing || isPlaying || importStatus != null) return;
    for (final s in data.songs.values) {
      final a = s.analysis;
      if (a == null || a.version < kAnalysisVersion) {
        analyzeSong(s);
        return;
      }
    }
  }

  /// Detecta BPM, início, compasso e tom da música e guarda no app.json. Nunca com a música
  /// tocando: se ela começar, a análise é cancelada e volta depois.
  Future<SongAnalysis?> analyzeSong(Song song) async {
    if (_analyzing) return null;
    if (isPlaying) {
      alert = StatusAlert(AlertLevel.warning, 'Pare a música para detectar BPM e tom');
      notifyListeners();
      return null;
    }
    _analyzing = true;
    analyzingSongId = song.id;
    notifyListeners();
    try {
      final a = await _analyzer(AnalysisRequest.forSong(song));
      if (a == null) return null;
      song.analysis = a;
      // O detectado só preenche o que os dados da música ainda não têm.
      setSongTiming(song, bpm: a.bpm, timeSignature: a.beatsPerBar == null ? null : '${a.beatsPerBar}/4', onlyIfEmpty: true);
      save();
      return a;
    } catch (e) {
      // Guarda o motivo para não tentar de novo a cada abertura; "Detectar de novo" refaz.
      song.analysis = SongAnalysis(note: 'não consegui analisar: $e');
      save();
      return song.analysis;
    } finally {
      _analyzing = false;
      analyzingSongId = null;
      notifyListeners();
    }
  }

  Future<SongAnalysis?> _isolateAnalyzer(AnalysisRequest req) async {
    final port = ReceivePort();
    try {
      _analysisIsolate = await Isolate.spawn(analysisIsolateMain, [port.sendPort, req.toList()],
          onExit: port.sendPort, onError: port.sendPort);
      final msg = await port.first;
      if (msg is Map) return SongAnalysis.fromJson(msg.cast<String, dynamic>());
      if (msg == null) return null; // cancelada
      throw StateError(msg is List ? '${msg.first}' : '$msg');
    } finally {
      port.close();
      _analysisIsolate = null;
    }
  }

  void _cancelAnalysis() {
    _analysisIsolate?.kill(priority: Isolate.immediate);
    _waveformIsolate?.kill(priority: Isolate.immediate);
  }

  // ------------------------------------------------------------ forma de onda da Montagem (R23)

  late final WaveformLoader? _waveformLoader;
  final Map<String, Waveform> _waveforms = {};
  final Map<String, String> waveformErrors = {};
  Isolate? _waveformIsolate;

  /// Música cuja onda está sendo lida ou calculada.
  String? waveformLoadingId;

  Waveform? waveformOf(Song song) => _waveforms[song.id];

  /// Pede a onda da música (a Montagem chama ao mostrar). Nunca lê os WAVs com a música tocando:
  /// o disco é do motor; a Montagem pede de novo quando ela para.
  void ensureWaveform(Song song) {
    final load = _waveformLoader;
    if (load == null || waveformLoadingId != null || isPlaying) return;
    if (_waveforms.containsKey(song.id) || waveformErrors.containsKey(song.id)) return;
    waveformLoadingId = song.id;
    // Fora do build que pediu.
    scheduleMicrotask(() async {
      notifyListeners();
      try {
        final w = await load(WaveformRequest.forSong(song));
        if (w != null) _waveforms[song.id] = w;
      } catch (e) {
        waveformErrors[song.id] = '$e';
      } finally {
        waveformLoadingId = null;
        notifyListeners();
      }
    });
  }

  Future<Waveform?> _isolateWaveform(WaveformRequest req) async {
    final port = ReceivePort();
    try {
      _waveformIsolate = await Isolate.spawn(waveformIsolateMain, [port.sendPort, req.files, req.cachePath],
          onExit: port.sendPort, onError: port.sendPort);
      final msg = await port.first;
      if (msg is List && msg.length == 2 && msg[1] is Float32List) {
        return Waveform(msg[0] as int, msg[1] as Float32List);
      }
      if (msg == null) return null; // cancelada
      throw StateError(msg is List ? '${msg.first}' : '$msg');
    } finally {
      port.close();
      _waveformIsolate = null;
    }
  }

  // ------------------------------------------------------------ gerador de músicas de teste

  Future<String?> generateTestSongs(String folder, int songs, double minutes) async {
    final r = await engine.genStemsStart(folder, songs, minutes);
    if (!r.ok) return r.error;
    genStatus = engine.genStemsStatus();
    _genTimer?.cancel();
    _genTimer = Timer.periodic(const Duration(milliseconds: 300), (t) async {
      genStatus = engine.genStemsStatus();
      notifyListeners();
      if (genStatus!.running) return;
      t.cancel();
      if (!genStatus!.done) {
        alert = StatusAlert(AlertLevel.error, 'O gerador falhou: ${genStatus!.error}');
        notifyListeners();
        return;
      }
      if (isPlaying) return;
      newSetlist('Músicas de teste');
      final problems = await addFolders([for (var k = 1; k <= songs; k++) p.join(folder, 'musica-$k')]);
      alert = problems.isEmpty
          ? StatusAlert(AlertLevel.info, '$songs músicas de teste prontas')
          : StatusAlert(AlertLevel.warning, problems.join('; '));
      genStatus = null;
      notifyListeners();
    });
    notifyListeners();
    return null;
  }

  // ------------------------------------------------------------ gravação

  void save() {
    try {
      store.save(data);
    } catch (e) {
      alert = StatusAlert(AlertLevel.warning, 'Não consegui gravar os ajustes: $e');
    }
  }

  void saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), save);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _genTimer?.cancel();
    cues.dispose();
    padLayers.dispose();
    padClick.dispose();
    padSync.dispose();
    _cancelAnalysis();
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      save();
    }
    super.dispose();
  }
}
