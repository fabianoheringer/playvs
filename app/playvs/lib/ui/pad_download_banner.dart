// Janela de progresso do download dos pads da nuvem (spec 0018): aparece enquanto baixa, mostra quantos já
// chegaram e pode ser fechada (o download segue ao fundo, para não travar o app no show). Se a internet cai
// no meio, diz quantos faltam e oferece tentar de novo.
import 'package:material_ui/material_ui.dart';

import '../storage/pad_cloud.dart';
import 'theme.dart';

class PadDownloadBanner extends StatelessWidget {
  const PadDownloadBanner({super.key, required this.sync, required this.onRetry});
  final PadSyncState sync;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sync,
        builder: (context, _) {
          if (!sync.visible) return const SizedBox.shrink();
          final failed = sync.failed.length;
          final downloading = sync.active;
          return Material(
            key: const Key('pad-download'),
            color: PvColors.surfaceHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(downloading ? Icons.cloud_download : Icons.cloud_off, size: 20, color: failed > 0 && !downloading ? PvColors.error : PvColors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        downloading
                            ? 'Baixando pads da nuvem: ${sync.done} de ${sync.total}'
                            : 'Não baixei $failed pad${failed == 1 ? '' : 's'} da nuvem',
                        key: const Key('pad-download-text'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      key: const Key('pad-download-close'),
                      tooltip: downloading ? 'Fechar (o download continua)' : 'Fechar',
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: sync.hide,
                    ),
                  ]),
                  if (downloading) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: sync.total == 0 ? null : sync.done / sync.total),
                    if (sync.current != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 8),
                        child: Text(sync.current!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: PvColors.textDim, fontSize: 12)),
                      ),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 4, right: 8),
                      child: Text(sync.error ?? 'Sem conexão? Os pads que já chegaram funcionam; o resto baixa quando você tentar de novo.',
                          style: const TextStyle(color: PvColors.textDim, fontSize: 12)),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(key: const Key('pad-download-retry'), onPressed: onRetry, child: const Text('Tentar de novo')),
                    ),
                  ],
                ]),
              ),
            ),
          );
        },
      );
}
