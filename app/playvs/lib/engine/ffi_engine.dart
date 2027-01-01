// Motor de verdade pela ponte nativa (app/native, playvs_bridge.dll). Spec 0004, Design:
// as chamadas que esperam a linha do cliente rodam num isolate de trabalho, nunca no da tela;
// estado e eventos vêm do cache da ponte, lidos direto.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'engine.dart';

typedef _StrFn = Pointer<Utf8> Function();
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);
typedef _InitC = Int32 Function();
typedef _InitD = int Function();
typedef _VoidC = Void Function();
typedef _VoidD = void Function();
typedef _VerC = Uint32 Function();
typedef _VerD = int Function();

const int kBridgeApiVersion = 3;

/// Nome da biblioteca no sistema; PLAYVS_BRIDGE no ambiente troca o caminho.
String bridgeLibraryPath() {
  final env = Platform.environment['PLAYVS_BRIDGE'];
  if (env != null && env.isNotEmpty) return env;
  if (Platform.isWindows) return 'playvs_bridge.dll';
  if (Platform.isMacOS) return 'libplayvs_bridge.dylib';
  return 'libplayvs_bridge.so';
}

/// Abre a biblioteca, confere a versão e liga a ponte. Lança se não der.
DynamicLibrary _openBridge(String path) {
  // No iOS a ponte é uma biblioteca estática ligada ao app (spec 0010, R5), não um arquivo solto.
  final lib = Platform.isIOS ? DynamicLibrary.process() : DynamicLibrary.open(path);
  final version = lib.lookupFunction<_VerC, _VerD>('pvb_api_version')();
  if (version != kBridgeApiVersion) {
    throw StateError('ponte na versão $version; o app espera $kBridgeApiVersion');
  }
  return lib;
}

/// Copia o texto da ponte e libera o ponteiro, mesmo com UTF-8 malformado.
String _take(DynamicLibrary lib, Pointer<Utf8> p) {
  if (p == nullptr) return '{"ok":false,"code":"NULL","error":"a ponte devolveu nulo"}';
  final free = lib.lookupFunction<_FreeC, _FreeD>('pvb_free');
  try {
    return utf8.decode(p.cast<Uint8>().asTypedList(p.length), allowMalformed: true);
  } finally {
    free(p);
  }
}

/// Pedido para o isolate de trabalho.
class _Request {
  _Request(this.id, this.op, this.args);
  final int id;
  final String op;
  final List<Object> args;
}

/// Isolate de trabalho: abre a mesma biblioteca e faz as chamadas que esperam.
void _worker(List<Object> init) {
  final reply = init[0] as SendPort;
  final path = init[1] as String;
  final inbox = ReceivePort();
  reply.send(inbox.sendPort);
  // iOS: a ponte está ligada ao próprio app (spec 0010, R5).
  final lib = Platform.isIOS ? DynamicLibrary.process() : DynamicLibrary.open(path);

  String call(String op, List<Object> a) {
    return using((arena) {
      Pointer<Utf8> s(int i) => (a[i] as String).toNativeUtf8(allocator: arena);
      switch (op) {
        case 'devices':
          return _take(lib, lib.lookupFunction<Pointer<Utf8> Function(Int32), Pointer<Utf8> Function(int)>(
              'pvb_devices_json')(a[0] as int));
        case 'open':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Int32, Pointer<Utf8>, Uint32, Int32, Pointer<Utf8>),
                      Pointer<Utf8> Function(int, Pointer<Utf8>, int, int, Pointer<Utf8>)>('pvb_open')(
                  a[0] as int, s(1), a[2] as int, a[3] as int, s(4)));
        case 'close':
        case 'play':
        case 'stop':
        case 'next_song':
          final name = op == 'close' ? 'pvb_close' : 'pvb_$op';
          return _take(lib, lib.lookupFunction<_StrFn, _StrFn>(name)());
        case 'set_playlist':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>, Int64), Pointer<Utf8> Function(Pointer<Utf8>, int)>(
                  'pvb_set_playlist_at')(s(0), a[1] as int));
        case 'set_output_profile':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>, Int32, Int32, Float, Float),
                      Pointer<Utf8> Function(Pointer<Utf8>, int, int, double, double)>('pvb_set_output_profile')(
                  s(0), a[1] as int, a[2] as int, a[3] as double, a[4] as double));
        case 'set_stem_gain':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>, Float),
                  Pointer<Utf8> Function(Pointer<Utf8>, double)>('pvb_set_stem_gain')(s(0), a[1] as double));
        case 'pad_load':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Int32, Pointer<Utf8>, Uint32),
                  Pointer<Utf8> Function(int, Pointer<Utf8>, int)>('pvb_pad_load')(a[0] as int, s(1), a[2] as int));
        case 'pad_set':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Int32, Int32, Uint32), Pointer<Utf8> Function(int, int, int)>(
                  'pvb_pad_set')(a[0] as int, a[1] as int, a[2] as int));
        case 'pad_set_gain':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Int32, Float), Pointer<Utf8> Function(int, double)>(
                  'pvb_pad_set_gain')(a[0] as int, a[1] as double));
        case 'fade_stop':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Uint32), Pointer<Utf8> Function(int)>('pvb_fade_stop')(
                  a[0] as int));
        case 'clear_jump':
          return _take(lib, lib.lookupFunction<_StrFn, _StrFn>('pvb_clear_jump')());
        case 'set_jump':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Int64, Int64, Int32),
                  Pointer<Utf8> Function(int, int, int)>('pvb_set_jump')(a[0] as int, a[1] as int, a[2] as int));
        case 'song_info':
        case 'scan_folder':
        case 'convert_start':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>), Pointer<Utf8> Function(Pointer<Utf8>)>(
                  'pvb_$op')(s(0)));
        case 'shutdown':
          lib.lookupFunction<_VoidC, _VoidD>('pvb_shutdown')();
          return '{"ok":true}';
        case 'gen_stems_start':
          return _take(
              lib,
              lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>, Int32, Double),
                  Pointer<Utf8> Function(Pointer<Utf8>, int, double)>('pvb_gen_stems_start')(
                  s(0), a[1] as int, a[2] as double));
        default:
          return '{"ok":false,"code":"OP","error":"operação desconhecida: $op"}';
      }
    });
  }

  inbox.listen((msg) {
    if (msg is _Request) {
      String out;
      try {
        out = call(msg.op, msg.args);
      } catch (e) {
        out = '{"ok":false,"code":"DART","error":"${e.toString().replaceAll('"', "'")}"}';
      }
      reply.send([msg.id, out]);
    } else if (msg == 'fim') {
      inbox.close();
    }
  });
}

/// Um isolate de trabalho com fila própria. Se ele morrer, as chamadas pendentes voltam com erro.
class _Worker {
  _Worker(this.path, this.name);
  final String path;
  final String name;
  late final SendPort _to;
  final ReceivePort _from = ReceivePort();
  final ReceivePort _exit = ReceivePort();
  final Map<int, Completer<String>> _pending = {};
  int _nextId = 1;
  bool _dead = false;
  Isolate? _isolate;

  Future<void> start() async {
    final ready = Completer<SendPort>();
    _from.listen((msg) {
      if (msg is SendPort) {
        ready.complete(msg);
      } else if (msg is List) {
        _pending.remove(msg[0] as int)?.complete(msg[1] as String);
      }
    });
    _exit.listen((_) => _failAll('o isolate $name parou'));
    _isolate = await Isolate.spawn(_worker, [_from.sendPort, path],
        debugName: name, onExit: _exit.sendPort, onError: _exit.sendPort);
    _to = await ready.future;
  }

  void _failAll(String why) {
    _dead = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete('{"ok":false,"code":"WORKER","error":"$why"}');
    }
    _pending.clear();
  }

  Future<String> call(String op, List<Object> args) {
    if (_dead) return Future.value('{"ok":false,"code":"WORKER","error":"o isolate $name parou"}');
    final id = _nextId++;
    final c = Completer<String>();
    _pending[id] = c;
    _to.send(_Request(id, op, args));
    return c.future;
  }

  void stop() {
    if (!_dead) _to.send('fim');
    _failAll('o app está fechando');
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _from.close();
    _exit.close();
  }
}

class FfiEngine implements Engine {
  FfiEngine._(this._lib, this._path);

  /// Liga a ponte. Lança se a biblioteca não carregar ou não iniciar.
  static Future<FfiEngine> start([String? path]) async {
    final p = path ?? bridgeLibraryPath();
    final lib = _openBridge(p);
    final rc = lib.lookupFunction<_InitC, _InitD>('pvb_init')();
    if (rc != 0) throw StateError('pvb_init devolveu $rc');
    final e = FfiEngine._(lib, p);
    await e._startWorker();
    return e;
  }

  final DynamicLibrary _lib;
  final String _path;

  /// Comandos do motor (esperam a linha do cliente).
  late final _Worker _engineWorker = _Worker(_path, 'playvs-motor');

  /// Arquivos (pasta, manifesto, gerador): não esperam o motor, não atrasam um parar.
  late final _Worker _filesWorker = _Worker(_path, 'playvs-arquivos');
  bool _disposed = false;

  late final _stats = _lib.lookupFunction<_StrFn, _StrFn>('pvb_stats_json');
  late final _events = _lib.lookupFunction<_StrFn, _StrFn>('pvb_poll_events_json');
  late final _levels = _lib.lookupFunction<_StrFn, _StrFn>('pvb_levels_json');
  late final _gen = _lib.lookupFunction<_StrFn, _StrFn>('pvb_gen_stems_status');
  late final _conv = _lib.lookupFunction<_StrFn, _StrFn>('pvb_convert_status');

  Future<void> _startWorker() async {
    await _engineWorker.start();
    await _filesWorker.start();
  }

  Future<EngineResult> _call(String op, [List<Object> args = const []]) async {
    const fileOps = {'song_info', 'scan_folder', 'gen_stems_start', 'convert_start'};
    final w = fileOps.contains(op) ? _filesWorker : _engineWorker;
    return EngineResult.parse(await w.call(op, args));
  }

  @override
  bool get isDemo => false;
  @override
  String get demoReason => '';

  @override
  Future<DeviceList> devices(int deviceType) async {
    final r = await _call('devices', [deviceType]);
    if (!r.ok) return DeviceList(const [], -1);
    return DeviceList([for (final n in r.json['devices'] as List) n as String], (r.json['default'] as num).toInt());
  }

  @override
  Future<EngineResult> open({
    required int deviceType,
    required String deviceName,
    required int bufferFrames,
    int loopbackInput = -1,
    String logPath = '',
  }) =>
      _call('open', [deviceType, deviceName, bufferFrames, loopbackInput, logPath]);

  @override
  Future<EngineResult> close() => _call('close');
  @override
  Future<EngineResult> setPlaylist(List<String> manifestPaths, {int startFrame = 0}) =>
      _call('set_playlist', [manifestPaths.join('\n'), startFrame]);
  @override
  Future<EngineResult> setOutputProfile(String name, int clickChannel, int bandChannel, double clickDb, double bandDb) =>
      _call('set_output_profile', [name, clickChannel, bandChannel, clickDb, bandDb]);
  @override
  Future<EngineResult> play() => _call('play');
  @override
  Future<EngineResult> stop() => _call('stop');
  @override
  Future<EngineResult> nextSong() => _call('next_song');
  @override
  Future<EngineResult> setStemGain(String stemId, double gainDb) => _call('set_stem_gain', [stemId, gainDb]);
  @override
  Future<EngineResult> setJump(int fromFrame, int toFrame, {bool repeat = false}) =>
      _call('set_jump', [fromFrame, toFrame, repeat ? 1 : 0]);
  @override
  Future<EngineResult> clearJump() => _call('clear_jump');
  @override
  Future<EngineResult> fadeStop(int milliseconds) => _call('fade_stop', [milliseconds]);
  @override
  Future<EngineResult> padLoad(int layer, String wavPath, {int fadeMs = 0}) => _call('pad_load', [layer, wavPath, fadeMs]);
  @override
  Future<EngineResult> padSet(int layer, bool on, {int fadeMs = 0}) => _call('pad_set', [layer, on ? 1 : 0, fadeMs]);
  @override
  Future<EngineResult> padSetGain(int layer, double gainDb) => _call('pad_set_gain', [layer, gainDb]);

  @override
  EngineStatus readStatus() => EngineStatus.parse(_take(_lib, _stats()));
  @override
  List<EngineEvent> pollEvents() => EngineEvent.parseList(_take(_lib, _events()));
  @override
  EngineLevels readLevels() => EngineLevels.parse(_take(_lib, _levels()));

  @override
  Future<EngineResult> songInfo(String manifestPath) => _call('song_info', [manifestPath]);
  @override
  Future<EngineResult> scanFolder(String folder) => _call('scan_folder', [folder]);
  @override
  Future<EngineResult> genStemsStart(String folder, int songs, double minutes) =>
      _call('gen_stems_start', [folder, songs, minutes]);
  @override
  GenStatus genStemsStatus() => GenStatus(EngineResult.parse(_take(_lib, _gen())).json);
  @override
  Future<EngineResult> convertStart(List<(String, String)> jobs) =>
      _call('convert_start', [jobs.map((j) => '${j.$1}\t${j.$2}').join('\n')]);
  @override
  ConvertStatus convertStatus() => ConvertStatus(EngineResult.parse(_take(_lib, _conv())).json);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Fecha o aparelho e encerra a ponte pelo isolate de trabalho, sem travar a tela.
    await _engineWorker.call('shutdown', const []);
    _engineWorker.stop();
    _filesWorker.stop();
  }
}
