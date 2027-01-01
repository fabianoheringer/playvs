# Spec 0020 — Guia sintética pelas seções

Status: **Aguardando aprovação do Fabiano** (voz do sistema escolhida por ele em 01/01/2027) · Pedido do Fabiano em 01/01/2027 · Relacionadas: 0004 (Montagem), 0006 (seções pela guia), 0014 (multi-BPM), 0016 (stems FLAC na nuvem)

## Objetivo
Algumas guias que vêm nas multitracks são ruins. Um botão na Montagem cria uma **guia sintética** (voz gerada por IA) a partir das seções da música: cada nome de seção é falado **um compasso antes** de a seção começar. A guia original **não é apagada**: a música passa a ter duas guias e só uma fica ativa (trocar uma pela outra é ligar/desligar).

## Requisitos
- **R1 (botão).** Montagem: "Criar guia sintética", ligado só com ao menos uma seção e BPM/compasso definidos. Sem seções, diz o motivo.
- **R2 (fala).** Uma fala por seção, com o nome dela ("Verso 2", "Refrão", "Ponte"). O texto vem do nome da seção; o idioma vem de uma opção (português por padrão). Seções repetidas com o mesmo nome reutilizam a mesma fala gerada.
- **R3 (tempo).** A fala começa no início do compasso anterior ao da seção (1ª seção no compasso 1: a fala entra na pré-contagem; sem pré-contagem, começa no tempo 0 e avisa). Usa o mapa de BPM da música (`tempoChanges`, spec 0014) para converter compasso em amostra. Fala mais longa que o compasso: acelera até 15%; se ainda não couber, termina junto com o início da seção, sem passar por cima da fala anterior.
- **R4 (stem).** O resultado é uma stem nova (papel `guide`, nome "Guia sintética"), 48 kHz, FLAC 24 bits como as demais (spec 0016), alinhada ao início da música. Vai para a biblioteca na nuvem como qualquer stem (sem cópia local duplicada).
- **R5 (ativa).** Cada música guarda qual guia está ativa (`guideActive`: original ou sintética). A inativa fica muda no motor (ganho 0), sem sair do pacote. A troca aparece no Palco/Mixer e na Montagem; vale para a música toda.
- **R6 (refazer).** Mudou seção, nome, BPM ou compasso: a guia sintética fica marcada "desatualizada" e "Refazer" substitui a stem anterior (nunca acumula versões). Vozes já geradas são reaproveitadas quando o texto não mudou.
- **R7 (offline).** A voz é gerada no aparelho, sem internet (decisão do Fabiano em 01/01/2027: "pode ser offline, não precisa ser tão natural, contanto que fique bem inteligível"). Idioma: português do Brasil. A stem fica em disco como qualquer outra.
- **R8 (erros).** Voz indisponível no aparelho: erro claro, nada é gravado e a guia atual continua ativa. Falha em uma fala: lista qual e não cria a stem pela metade.
- **R9 (motor).** Nenhuma mudança no callback: a guia sintética é só mais uma stem. Manifesto novo campo sobe `format`; pacotes antigos abrem sem o campo (guia original ativa).

## Critérios de aceite (viram testes antes do código)
- A1. Dado seções nos compassos 1, 9, 17 a 120 BPM 4/4, as falas começam nas amostras dos compassos 8 e 16 (e pré-contagem para a 1ª), com tolerância de 1 amostra.
- A2. Com `tempoChanges` no meio da música, as posições seguem o mapa de BPM.
- A3. Fala maior que um compasso é acelerada até 15% e nunca invade a fala anterior.
- A4. Dois nomes iguais geram a voz uma vez só (contador do gerador falso).
- A5. Trocar a guia ativa muda só o ganho das duas stems; as duas continuam no pacote; pacote antigo abre com a original ativa.
- A6. Refazer substitui a stem anterior (uma só guia sintética); editar seção marca "desatualizada".
- A7. Gerador falso com erro: nada gravado, guia ativa inalterada.
- A8. Checklist de tempo real sem mudança; ABI e cabeçalho C passam.

## Fora do escopo
- Contagem ("1, 2, 3, 4") e fala de troca de acorde ou letra.
- Clonar a voz da guia original.
- Várias vozes ou idiomas por música (v1: um idioma por geração).
- Gerar em tempo real durante o show.

## Decisões
- Voz **offline** e idioma **português do Brasil** (Fabiano, 01/01/2027). Inteligível vale mais que natural.
- Motor: **vozes do sistema** (Windows SAPI, iOS AVSpeechSynthesizer), escolha do Fabiano em 01/01/2027. Descartados: eSpeak NG embutido (GPL) e falas pré-gravadas (só nomes padrão). Sem voz pt-BR instalada, o app explica onde instalar.
- Guia ativa: campo `syntheticGuideActive` em `Song` (dados do app, não no manifesto). A guia que não está ativa fica no pacote com ganho mudo no mix; pacote sem o campo abre com a sintética ativa, se existir.
- Desatualizada: assinatura (sha1) das falas e tempos gravada em `playvs-48k/guia-sintetica.assinatura`.
- Testes de voz real (SAPI, AVSpeech) só em aparelho; a CI testa com voz falsa.
