// "Enviar para a biblioteca" (spec 0010, R14 e R14a): entra no Dropbox (código colado do navegador,
// PKCE) e envia a pasta da música para Apps/PlayTracks. Nunca com a música tocando (R17).
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../model/app_data.dart';
import '../model/song_info.dart';
import '../model/store.dart';
import 'package:flutter/services.dart';

import '../storage/access_code.dart';
import '../storage/dropbox_auth.dart';
import '../storage/dropbox_storage.dart';
import '../storage/library_storage.dart';

/// O que a janela usa de fora; os testes trocam.
class LibraryDeps {
  LibraryDeps({DropboxSession? session, LibraryStorage Function(DropboxSession)? storage, Future<void> Function(Uri)? openUrl})
      : session = session ?? DropboxSession(DropboxTokenStore(defaultDataDir())),
        storage = storage ?? DropboxStorage.new,
        openUrl = openUrl ?? _openInBrowser;
  final DropboxSession session;
  final LibraryStorage Function(DropboxSession) storage;
  final Future<void> Function(Uri) openUrl;

  static LibraryDeps instance = LibraryDeps();
}

Future<void> _openInBrowser(Uri url) async {
  if (Platform.isWindows) {
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url.toString()]);
  } else if (Platform.isMacOS) {
    await Process.start('open', [url.toString()]);
  } else {
    await Process.start('xdg-open', [url.toString()]);
  }
}

Future<void> showLibraryDialog(BuildContext context, Song song, {required bool playing}) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _LibraryDialog(song, playing));

class _LibraryDialog extends StatefulWidget {
  const _LibraryDialog(this.song, this.playing);
  final Song song;
  final bool playing;
  @override
  State<_LibraryDialog> createState() => _LibraryDialogState();
}

class _LibraryDialogState extends State<_LibraryDialog> {
  final deps = LibraryDeps.instance;
  final _code = TextEditingController();
  final _access = TextEditingController();
  String? _generated;
  Pkce? _pkce;
  bool _busy = false;
  double? _progress;
  String? _message;
  bool _error = false;

  @override
  void dispose() {
    _code.dispose();
    _access.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) => setState(() {
        _message = m;
        _error = error;
        _busy = false;
        _progress = null;
      });

  Future<void> _startLogin() async {
    _pkce = Pkce.generate();
    try {
      await deps.openUrl(dropboxAuthorizeUrl(_pkce!));
      setState(() => _message = 'No navegador, permita o PlayTracks e copie o código que o Dropbox mostrar. Cole abaixo.');
    } catch (e) {
      _say('Não consegui abrir o navegador: $e', error: true);
    }
  }

  Future<void> _finishLogin() async {
    if (_pkce == null || _code.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await deps.session.signIn(_code.text, _pkce!);
      _code.clear();
      _say('Dropbox conectado.');
    } on DropboxException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui entrar: $e', error: true);
    }
  }

  Future<void> _useAccessCode() async {
    final code = decodeAccessCode(_access.text);
    if (code == null) {
      _say('Código inválido. Cole o código inteiro, começando com ${kAccessCodePrefix.replaceAll('.', '')}.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await deps.session.signInWithCode(code);
      _access.clear();
      _say('Dropbox conectado com o código.');
    } on DropboxException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui usar o código: $e', error: true);
    }
  }

  Future<void> _revoke() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revogar o acesso de todos?'),
        content: const Text('Todos os códigos de acesso e este aparelho deixam de funcionar. Depois você entra de novo e gera um código novo para quem continuar testando.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('library-revoke-yes'), onPressed: () => Navigator.pop(context, true), child: const Text('Revogar')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await deps.session.revokeAll();
      _generated = null;
      _say('Acesso revogado. Entre de novo para gerar outro código.');
    } on DropboxException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui revogar: $e', error: true);
    }
  }

  Future<void> _send() async {
    final info = readSongInfoSafe(widget.song.folder);
    if (info == null) {
      _say('Preencha os "Dados da música" e salve antes de enviar.', error: true);
      return;
    }
    setState(() {
      _busy = true;
      _progress = 0;
      _message = 'Enviando...';
    });
    try {
      await deps.storage(deps.session).upload(widget.song.folder, onProgress: (done, total) {
        if (mounted) setState(() => _progress = total == 0 ? 1 : done / total);
      });
      _say('Pronto: "${widget.song.title}" está na biblioteca (Apps/PlayTracks).');
    } on DropboxException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('O envio parou: $e. O que já subiu não é enviado de novo.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = deps.session.signedIn;
    return AlertDialog(
      title: const Text('Biblioteca (Dropbox)'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.playing)
            const Text('Pare a música antes: o PlayTracks não usa a rede com a música tocando.',
                key: Key('library-playing')),
          if (!widget.playing && !signedIn) ...[
            const Text('Entre no Dropbox uma vez. O app só enxerga a pasta Apps/PlayTracks.'),
            const SizedBox(height: 8),
            OutlinedButton(key: const Key('library-open'), onPressed: _busy ? null : _startLogin, child: const Text('Abrir o Dropbox no navegador')),
            const SizedBox(height: 12),
            const Text('Ou, se você recebeu um código de acesso do dono da biblioteca:'),
            TextField(
              key: const Key('library-access-code'),
              controller: _access,
              decoration: const InputDecoration(labelText: 'Código de acesso (PTK1...)'),
              onSubmitted: (_) => _useAccessCode(),
            ),
            const SizedBox(height: 8),
            OutlinedButton(key: const Key('library-use-code'), onPressed: _busy ? null : _useAccessCode, child: const Text('Usar o código')),
            if (_pkce != null) ...[
              const SizedBox(height: 8),
              TextField(
                key: const Key('library-code'),
                controller: _code,
                decoration: const InputDecoration(labelText: 'Código do Dropbox'),
                onSubmitted: (_) => _finishLogin(),
              ),
              const SizedBox(height: 8),
              FilledButton(key: const Key('library-login'), onPressed: _busy ? null : _finishLogin, child: const Text('Entrar')),
            ],
          ],
          if (!widget.playing && signedIn) ...[
            Text('Enviar "${widget.song.title}" para a biblioteca.'),
            const SizedBox(height: 8),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('library-make-code'),
              onPressed: _busy ? null : () => setState(() => _generated = deps.session.makeAccessCode()),
              child: const Text('Gerar código de acesso para testadores'),
            ),
            if (_generated != null) ...[
              const SizedBox(height: 8),
              const Text('Quem tiver este código lê e grava na sua pasta Apps/PlayTracks. Mande só por mensagem privada.'),
              SelectableText(_generated!, key: const Key('library-generated')),
              TextButton(
                key: const Key('library-copy-code'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _generated!));
                  _say('Código copiado.');
                },
                child: const Text('Copiar'),
              ),
            ],
            if (_progress != null) LinearProgressIndicator(key: const Key('library-progress'), value: _progress),
          ],
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(_message!, key: const Key('library-message'), style: TextStyle(color: _error ? const Color(0xFFE5484D) : null)),
          ],
        ])),
      ),
      actions: [
        if (signedIn && !_busy)
          TextButton(
            key: const Key('library-logout'),
            onPressed: () => setState(() {
              deps.session.signOut();
              _message = 'Saiu do Dropbox. O que já foi baixado continua no disco.';
            }),
            child: const Text('Sair do Dropbox'),
          ),
        if (signedIn && !_busy)
          TextButton(key: const Key('library-revoke'), onPressed: _revoke, child: const Text('Revogar acesso de todos')),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Fechar')),
        if (signedIn && !widget.playing)
          FilledButton(key: const Key('library-send'), onPressed: _busy ? null : _send, child: const Text('Enviar')),
      ],
    );
  }
}

/// Lê os dados da música sem lançar: nulo se faltam ou estão ilegíveis.
SongInfo? readSongInfoSafe(String folder) {
  try {
    return readSongInfo(folder);
  } on FormatException {
    return null;
  }
}
