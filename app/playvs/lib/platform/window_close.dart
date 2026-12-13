// Fechar a janela (Windows): o runner segura o WM_CLOSE e pergunta aqui antes de fechar, para a
// interface de áudio e a ponte fecharem direito e os ajustes pendentes serem gravados.
//
// Por que não o AppLifecycleListener.onExitRequested: o Flutter só pergunta ao app quando acha que
// a janela dele é a última do processo, e a linha de mensagens da JUCE (na ponte) tem uma janela
// escondida. Com ela, o Flutter fechava direto, a ponte nunca parava e o processo abortava ao
// descarregar a DLL (fechamento por erro 0xc0000409, 12-13/12/2026).
import 'dart:async';

import 'package:flutter/services.dart';

/// Canal com o runner do Windows (windows/runner/flutter_window.cpp).
const MethodChannel kWindowChannel = MethodChannel('playvs/janela');

/// Nome do pedido que o runner manda quando o usuário fecha a janela.
const String kCloseRequest = 'pedidoDeFechar';

/// Quanto o app espera o fechamento antes de deixar a janela fechar assim mesmo. O runner tem um
/// prazo próprio, maior, caso o Dart nem responda.
const Duration kCloseLimit = Duration(seconds: 6);

/// Responde aos pedidos de fechar a janela: roda [shutdown] (com prazo [limit]) e só então
/// devolve, e o runner fecha a janela. Erro ou prazo estourado também devolvem: a janela fecha.
void installWindowCloseHandler(
  Future<void> Function() shutdown, {
  MethodChannel channel = kWindowChannel,
  Duration limit = kCloseLimit,
}) {
  Future<void>? running;
  channel.setMethodCallHandler((call) async {
    if (call.method != kCloseRequest) throw MissingPluginException('playvs/janela: ${call.method}');
    running ??= shutdown();
    try {
      await running!.timeout(limit);
    } catch (_) {
      // Fecha assim mesmo: travar a janela aberta é pior que um fechamento sem limpeza.
    }
    return true;
  });
}
