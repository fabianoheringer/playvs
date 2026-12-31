# Spec 0019 — Tom do áudio ao adicionar na setlist

Status: Rascunho, aguardando aprovação do Fabiano · Pedido em 31/12/2026 · Relacionada: 0015 (R13), 0016 (FLAC)

## Objetivo
Ao adicionar uma música na setlist, escolher o tom (−6 a +6 semitons). O app prepara uma versão do áudio nesse tom antes do show; no show toca arquivos prontos. Hoje o tom da setlist (`SetlistEntry.transpose`) muda só cifra e pads, e o áudio fica no original.

## Requisitos
- **R1 (escolha).** Ao adicionar (e depois, no item), o botão de tom mostra o tom de destino. Mudar abre "Preparar tom" e converte.
- **R2 (preparo fora do show).** A conversão roda fora do callback e fora do tempo real, com barra de progresso e cancelamento. Altera altura sem mudar andamento nem duração.
- **R3 (o que muda).** Stems melódicos e voz mudam de tom. Bateria, click e guia ficam como estão (detecção por papel do canal).
- **R4 (cache local).** A versão fica em disco no aparelho (FLAC 24 bits), por música e semitons; não vai para a biblioteca da nuvem nem duplica a original. Apagar o item da setlist libera o espaço se nenhum outro item usa.
- **R5 (palco).** O item só toca com a versão pronta. Sem ela (ou arquivo corrompido), o app avisa antes do show e na lista marca "tom não preparado"; nunca converte no palco. Tocar em tom 0 usa o original.
- **R6 (cifra e pad).** Cifra e pad seguem o mesmo tom (já seguem); com áudio transposto, pad e banda ficam no mesmo tom.
- **R7 (motor).** Sem mudança no motor nem no checklist de tempo real: o motor carrega os arquivos já convertidos como qualquer música.
- **R8 (dados).** Campo novo por item da setlist guarda o estado do preparo; `format` sobe e pacotes antigos continuam abrindo.

## Critérios de aceite (viram testes antes do código)
- A1. Teste: converter +2 e −2 mantém a duração (±1 amostra) e a taxa de 48 kHz.
- A2. Teste: tom detectado de um sinal senoidal de 440 Hz sobe para a frequência esperada (±10 cents).
- A3. Teste: bateria, click e guia saem idênticos ao original.
- A4. Teste: item sem versão pronta é marcado "não preparado" e o Palco recusa iniciá-lo com aviso claro.
- A5. Teste: arquivo convertido corrompido ou cancelamento no meio não deixa versão parcial.
- A6. Teste: trocar o tom reaproveita a versão em cache quando ela existe.
- A7. Escuta cega do Fabiano com uma música dele em +2 e −3 aprova a qualidade (portão antes de seguir para a UI).

## Fora do escopo
- Mudar o tom com a música tocando.
- Mudar o andamento.
- Passar de ±6 semitons.
- Guardar a versão convertida na nuvem.

## Pontos em aberto
- **Método (decidir no teste de qualidade):** SoundTouch (LGPL, ligado dinamicamente) ou outro; Rubber Band está fora por ser GPL (0015). Rodar no aparelho (Windows e iPad) ou só no Windows com cópia para o iPad: decidir após medir tempo de conversão.
- Limite de espaço em disco no iPad.

## Etapas
1. Teste de qualidade: converter uma música dele em +2 e −3 e ele ouve (A7).
2. Núcleo de conversão e cache (A1 a A3, A5, A6).
3. Interface na setlist e aviso no Palco (A4).
