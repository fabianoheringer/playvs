// Defeito de 12-13/12/2026: fechar a janela não fechava a interface de áudio nem a ponte (o
// Flutter não chamava o onExitRequested por causa da janela escondida da JUCE), e o processo
// abortava ao sair (0xc0000409). Agora o runner pergunta pelo canal playvs/janela.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/platform/window_close.dart';

const _channel = MethodChannel('playvs/janela-teste');

/// Manda o pedido como o runner manda e devolve quando a resposta chega.
Future<Object?> _askToClose() {
  final reply = Completer<Object?>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall(kCloseRequest)),
    (data) => reply.complete(data == null ? null : const StandardMethodCodec().decodeEnvelope(data)),
  );
  return reply.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fechar a janela roda o fechamento inteiro antes de responder', () async {
    var closed = false;
    final gate = Completer<void>();
    installWindowCloseHandler(() async {
      await gate.future;
      closed = true;
    }, channel: _channel);

    var answered = false;
    final answer = _askToClose().then((v) {
      answered = true;
      return v;
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(answered, isFalse, reason: 'a janela não pode fechar com a ponte ainda aberta');
    gate.complete();
    expect(await answer, isTrue);
    expect(closed, isTrue);
  });

  test('fechamento travado não prende a janela: responde no prazo', () async {
    installWindowCloseHandler(() => Completer<void>().future,
        channel: _channel, limit: const Duration(milliseconds: 50));
    expect(await _askToClose(), isTrue);
  });

  test('erro no fechamento também deixa a janela fechar', () async {
    installWindowCloseHandler(() async => throw StateError('driver'), channel: _channel);
    expect(await _askToClose(), isTrue);
  });

  test('dois pedidos seguidos fecham uma vez só', () async {
    var runs = 0;
    installWindowCloseHandler(() async => runs++, channel: _channel);
    await Future.wait([_askToClose(), _askToClose()]);
    expect(runs, 1);
  });
}
