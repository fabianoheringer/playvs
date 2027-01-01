// Tela Saídas (spec 0003, tela 4; spec 0004): aparelho, driver, buffer, canais de click e banda,
// teste de retorno, contadores e log.
import 'dart:io' show Directory, Platform;

import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../engine/engine.dart';
import '../model/container_path.dart';
import 'theme.dart';

class OutputsScreen extends StatefulWidget {
  const OutputsScreen({super.key, required this.c});
  final ShowController c;
  @override
  State<OutputsScreen> createState() => _OutputsScreenState();
}

class _OutputsScreenState extends State<OutputsScreen> {
  List<String> devices = [];
  bool scanning = false;

  ShowController get c => widget.c;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() => scanning = true);
    final list = await c.engine.devices(c.data.output.deviceType);
    if (!mounted) return;
    setState(() {
      scanning = false;
      devices = list.names;
      if (c.data.output.deviceName.isEmpty && list.defaultIndex >= 0 && list.defaultIndex < list.names.length) {
        c.updateOutput((o) => o.deviceName = list.names[list.defaultIndex]);
      }
    });
  }

  Widget _field(String label, Widget child) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(width: 170, child: Text(label, style: const TextStyle(fontSize: 15, color: PvColors.textDim))),
          Expanded(child: child),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final o = c.data.output;
    final s = c.status;
    final open = s.open;
    final names = {...devices, if (o.deviceName.isNotEmpty) o.deviceName}.toList();
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: _Box(
            child: ListView(children: [
              const Text('Interface de áudio', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              _field(
                'Driver',
                DropdownButton<int>(
                  value: o.deviceType,
                  onChanged: open
                      ? null
                      : (v) {
                          c.updateOutput((o) {
                            o.deviceType = v!;
                            o.deviceName = '';
                          });
                          _scan();
                        },
                  items: Platform.isIOS
                      ? const [DropdownMenuItem(value: DeviceType.ios, child: Text('CoreAudio (iPad)'))]
                      : const [
                    DropdownMenuItem(value: DeviceType.asio, child: Text('ASIO (recomendado)')),
                    DropdownMenuItem(value: DeviceType.wasapiExclusive, child: Text('WASAPI exclusivo')),
                  ],
                ),
              ),
              _field(
                'Aparelho',
                Row(children: [
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: o.deviceName.isEmpty ? null : o.deviceName,
                      hint: Text(scanning ? 'Procurando...' : 'Nenhum aparelho encontrado'),
                      onChanged: open ? null : (v) => c.updateOutput((o) => o.deviceName = v ?? ''),
                      items: [for (final n in names) DropdownMenuItem(value: n, child: Text(n))],
                    ),
                  ),
                  IconButton(tooltip: 'Procurar de novo', onPressed: open ? null : _scan, icon: const Icon(Icons.refresh)),
                ]),
              ),
              _field(
                'Buffer',
                DropdownButton<int>(
                  value: o.bufferFrames,
                  onChanged: open ? null : (v) => c.updateOutput((o) => o.bufferFrames = v!),
                  items: [
                    for (final b in const [64, 128, 256, 512])
                      DropdownMenuItem(value: b, child: Text('$b amostras (${(b / 48).toStringAsFixed(1)} ms)')),
                  ],
                ),
              ),
              _field(
                'Click e guia na saída',
                DropdownButton<int>(
                  value: o.clickChannel,
                  onChanged: (v) => c.updateOutput((o) => o.clickChannel = v!),
                  items: [for (var ch = 0; ch < 8; ch++) DropdownMenuItem(value: ch, child: Text('${ch + 1}'))],
                ),
              ),
              _field(
                'Banda na saída',
                DropdownButton<int>(
                  value: o.bandChannel,
                  onChanged: (v) => c.updateOutput((o) => o.bandChannel = v!),
                  items: [for (var ch = 0; ch < 8; ch++) DropdownMenuItem(value: ch, child: Text('${ch + 1}'))],
                ),
              ),
              _field(
                'Teste de retorno',
                DropdownButton<int>(
                  value: o.loopbackInput,
                  onChanged: open ? null : (v) => c.updateOutput((o) => o.loopbackInput = v!),
                  items: const [
                    DropdownMenuItem(value: -1, child: Text('Desligado')),
                    DropdownMenuItem(value: 0, child: Text('Entrada 1 (cabo da saída 1)')),
                    DropdownMenuItem(value: 1, child: Text('Entrada 2')),
                  ],
                ),
              ),
              _field(
                'Gravar log',
                Align(
                  alignment: Alignment.centerLeft,
                  child: Switch(value: o.writeLog, onChanged: open ? null : (v) => c.updateOutput((o) => o.writeLog = v)),
                ),
              ),
              _field(
                'Procurar atualizações',
                Align(
                  alignment: Alignment.centerLeft,
                  child: Switch(
                    key: const Key('outputs-check-updates'),
                    value: c.data.checkForUpdates,
                    onChanged: (v) => setState(() {
                      c.data.checkForUpdates = v;
                      c.save();
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    key: const Key('outputs-open'),
                    onPressed: c.busy ? null : (open ? c.closeDevice : c.openDevice),
                    icon: Icon(open ? Icons.power_off : Icons.power),
                    label: Text(c.busy ? 'Aguarde...' : (open ? 'Fechar interface' : 'Abrir interface'),
                        style: const TextStyle(fontSize: 17)),
                  ),
                ),
                const SizedBox(width: 12),
                if (open)
                  const Expanded(
                    child: Text('Para trocar driver, aparelho ou buffer, feche antes.',
                        style: TextStyle(color: PvColors.textDim)),
                  ),
              ]),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 380,
          child: _Box(
            child: ListView(children: [
              const Text('Saúde do show', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              _kv('Estado', open ? 'aberta: ${s.device}' : 'fechada'),
              if (open) ...[
                _kv('Taxa / buffer', '${s.sampleRate} Hz / ${s.bufferFrames}'),
                _kv('Canais', '${s.outputChannels} saídas, ${s.inputChannels} entradas'),
                _kv('Latência do driver', 'saída ${s.outputLatencyFrames}, entrada ${s.inputLatencyFrames} amostras'),
                _kv('Ida e volta medida', s.roundtripFrames > 0 ? '${s.roundtripFrames} amostras (${(s.roundtripFrames / 48).toStringAsFixed(1)} ms)' : 'não medida'),
                const Divider(),
                _kv('Buffers atrasados', '${s.lateCallbacks}'),
                _kv('Buffers perdidos', '${s.missedCallbacks}'),
                _kv('Disco atrasado', '${s.diskUnderruns}'),
                _kv('Falhas no retorno', '${s.loopbackGlitches}'),
                _kv('Falhas do driver', s.driverXruns < 0 ? 'não informa' : '${s.driverXruns}'),
                _kv('Amostras cortadas', '${s.clipped}'),
                const Divider(),
                _kv('CPU do callback', 'p99 ${(s.cpuP99 * 100).toStringAsFixed(1)}%, pico ${(s.cpuPeakTotal * 100).toStringAsFixed(1)}%'),
                _kv('Memória', '${(s.privateBytes / (1024 * 1024)).toStringAsFixed(1)} MB'),
                _kv('Pastas das músicas', _folders()),
                _kv('Velocidade da posição', c.posRatioEngine == null
                    ? 'toque uma música por 10 s'
                    : 'motor ${c.posRatioEngine!.toStringAsFixed(4)}, tela ${c.posRatioScreen!.toStringAsFixed(4)} em ${c.posSeconds.round()} s'),
                _kv('Grade da cifra', _grade()),
                _kv('Cursor atrás do motor', c.lagN == 0 ? 'toque no Palco' : 'agora ${(c.lagLast * 1000).round()} ms, média ${(c.lagAvg * 1000).round()} ms, pior ${(c.lagMax * 1000).round()} ms'),
                if (Platform.isIOS) _kv('Contêiner (iPad)', containerNote ?? 'não medido (HOME ${Platform.environment['HOME']}, tmp ${Directory.systemTemp.path})'),
                _kv('Velocidade do relógio', c.clockRatio == null ? 'medindo (10 s)...' : '${c.clockRatio!.toStringAsFixed(5)} em ${c.clockSeconds.round()} s'),
              ],
              if (c.lastLogPath != null && c.lastLogPath!.isNotEmpty) ...[
                const Divider(),
                const Text('Log JSON Lines (para o playvs-poc report):', style: TextStyle(color: PvColors.textDim)),
                SelectableText(c.lastLogPath!, style: const TextStyle(fontSize: 13)),
              ],
              const SizedBox(height: 12),
              OutlinedButton(onPressed: c.resetFailures, child: const Text('Zerar contador de falhas da tela')),
            ]),
          ),
        ),
      ]),
    );
  }

  /// Compara o tamanho da cifra (compassos x BPM) com a duração da música tocando: se a grade cobre
  /// só metade da música, o BPM da grade está pela metade (diagnóstico da timeline lenta).
  String _grade() {
    final song = c.currentSong;
    if (song == null) return 'sem música';
    final chart = c.chartFor(song);
    if (chart == null) return 'sem cifra';
    final secs = chart.beatToSeconds(chart.totalBars * chart.beatsPerBar.toDouble()) - chart.startSeconds;
    final info = c.infoOf(song);
    return 'BPM ${chart.bpm.toStringAsFixed(1)} (dados ${info?.bpm?.toStringAsFixed(1) ?? '-'}, análise ${song.analysis?.bpm?.toStringAsFixed(1) ?? '-'}), '
        '${chart.totalBars} compassos = ${secs.round()} s, música ${song.seconds.round()} s, '
        'mudanças ${chart.tempoChanges.length}${chart.tempoChanges.isEmpty ? '' : ' (${[for (final ch in chart.tempoChanges) 'c${ch.bar + 1}=${ch.bpm.toStringAsFixed(1)}'].join(', ')})'}, '
        'início ${chart.startSeconds.toStringAsFixed(1)} s (análise ${song.analysis?.startSeconds?.toStringAsFixed(1) ?? '-'}), '
        'agora compasso ${(chart.secondsToBeat(c.positionSeconds()) / chart.beatsPerBar).floor() + 1} em ${c.positionSeconds().toStringAsFixed(1)} s';
  }

  /// Quantas músicas do app ainda têm a pasta no aparelho (diagnóstico do aviso "pasta sumiu").
  String _folders() {
    final songs = c.data.songs.values.toList();
    final missing = songs.where((x) => !Directory(x.folder).existsSync()).length;
    return missing == 0 ? 'todas as ${songs.length} existem' : '$missing de ${songs.length} sumiram';
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 160, child: Text(k, style: const TextStyle(color: PvColors.textDim))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: PvColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: PvColors.line),
        ),
        child: child,
      );
}
