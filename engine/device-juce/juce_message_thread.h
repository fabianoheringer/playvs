// Linha de mensagens da JUCE para quem não é um programa JUCE (a ponte do app, spec 0004).
// A JUCE fica só aqui na camada de dispositivo; quem chama não inclui a JUCE.
#pragma once
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace playvs::juce_device {

// Cria a linha, inicia a JUCE nela e roda o laço de mensagens. Volta quando a linha está pronta.
// false se já estava rodando.
bool startMessageThread();
// Para o laço e espera a linha terminar (as tarefas já postadas rodam antes).
void stopMessageThread();
// true entre startMessageThread e stopMessageThread.
bool messageThreadRunning();
// Põe a tarefa na fila da linha de mensagens e volta na hora. false se a linha não roda.
bool postToMessageThread(std::function<void()> task);

// Nomes dos aparelhos de saída de um tipo PV_DEVICE_*; *defaultIndex recebe o padrão ou -1.
// Chamar na linha de mensagens.
std::vector<std::string> listDevices(int32_t type, int32_t* defaultIndex);

}  // namespace playvs::juce_device
