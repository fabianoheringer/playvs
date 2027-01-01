# Spec 0020 — Guia sintética pelas seções

Status: **Aguardando aprovação do Fabiano** (voz do sistema escolhida por ele em 01/01/2027) · Pedido do Fabiano em 01/01/2027 · Relacionadas: 0004 (Montagem), 0006 (seções pela guia), 0014 (multi-BPM), 0016 (stems FLAC na nuvem)

## Objetivo
Algumas guias que vêm nas multitracks são ruins. Um botão na Montagem cria uma **guia sintética** (voz gerada por IA) a partir das seções da música: cada nome de seção é falado **um compasso antes** de a seção começar. A guia original **não é apagada**: a música passa a ter duas guias e só uma fica ativa (trocar uma pela outra é ligar/desligar).

## Requisitos
- **R1 (botão).** Montagem: "Criar guia sintética", ligado só com ao menos uma seção e BPM/compasso definidos. Sem seções, diz o motivo.
- **R2 (fala).** Uma fala por seção, com o nome dela ("Verso 2", "Refrão", "Ponte"). O texto vem do nome da seção; o idioma vem de uma opção (português por padrão). Seções repetidas com o mesmo nome reutilizam a mesma fala gerada.
- **R3 (tempo).** A fala começa no início do compasso anterior ao da seção (1ª seção no compasso 1: a fala entra na pré-contagem; sem pré-contagem, começa no tempo 0 e avisa). Usa o mapa de BPM da música (`tempoChanges`, spec 0014) para converter compasso em amostra. Fala mais longa que o compasso: acelera até 15%; se ainda não couber, termina junto com o início da seção, sem passar por cima da fala anterior.
- **R3a (contagem).** No início da música a voz **conta os tempos** do compasso logo antes da 1ª seção, um número por tempo do click ("Um, Dois, Três, Quatro" em 4/4; "Um, Dois, Três" em 3/4; em compasso de 6 pulsos, até "Seis"). O nome da 1ª seção vai para o compasso anterior ao da contagem. Se só cabe um compasso antes da música, o nome toma o tempo 1 ("Intro, Dois, Três, Quatro"). O começo de cada número cai no tempo (silêncio inicial aparado); se a fala é maior que o tempo ela é acelerada até 1,6x e, se ainda for maior, cortada com um fade, nunca por cima da seguinte. Se nem um compasso cabe (a música começa direto no compasso 1), não há contagem e o app avisa. Pedido do Fabiano em 01/01/2027.
- **R3a-1 (som da contagem).** A palavra da contagem **nunca é acelerada nem cortada** (a 1ª versão espremia e cortava, e o Fabiano ouviu "cortada e acelerada"). O começo dela cai no tempo (só o silêncio real das pontas é aparado) e a cauda soa por cima do número seguinte: as falas se somam. Se a palavra mais longa passa de 1,25x o tempo (BPM alto), a contagem é feita em **meio tempo**, como os músicos: "Um" no tempo 1 e "Dois" no 3 (em 6 pulsos, Um, Dois, Três nos tempos 1, 3 e 5), e o app avisa. Os números são pedidos ao Google **sem "!"**; os nomes de seção seguem com "!". O nome da seção, quando precisa caber no compasso, pode ser encurtado até 15% por compressão de tempo que não muda o tom (WSOLA), nunca por reamostragem. A guia nunca mistura vozes: ou tudo pelo site ou tudo pela voz do aparelho, e o diálogo avisa quando caiu para a do aparelho. Ainda não medido com áudio real do Google.
- **R3b (seção "Contagem").** Se a 1ª seção da cifra se chama "Contagem" (sem diferença de maiúscula ou acento), ela é o balizador: a voz conta no **último compasso dela**, terminando no início da seção seguinte; o nome da seção seguinte é falado no compasso anterior (ou toma o tempo 1 se a Contagem tem um só compasso). A própria "Contagem" não é falada. O começo dela é o "Início do 1º compasso" (`inicio:`) que já existe, sem segunda fonte de verdade: a música **passa a tocar a partir dali** (o áudio antes fica sem tocar, nada é apagado), no Palco, na Montagem (ao carregar) e no iPad, e seções e cifra continuam alinhadas porque os compassos da Contagem são compassos reais da grade. Para criar: na Montagem, toque a música, pare no ponto onde a contagem deve começar e use **Contagem aqui**. O app cria a seção com os compassos inteiros entre esse ponto e o compasso 1 de hoje, recua o "Início do 1º compasso" (`inicio:`) para o começo dela e avança as âncoras de mudança de BPM no mesmo tanto de compassos, então as outras seções, a cifra e as letras ficam no mesmo ponto do áudio. Só vale antes do compasso 1 e com áudio suficiente. **Tirar Contagem** (ou "Tirar" na própria seção) remove a seção e devolve o Início e as âncoras para onde estavam. Posição pedida explicitamente (clicar na Montagem) continua valendo, mesmo antes do Início. Sem a seção vale a contagem automática de R3a. Limite: numa sequência "Seguir" (transição sem pausa) as músicas depois da 1ª começam do começo dos arquivos, porque o motor avança sozinho.
- **R4 (stem).** O resultado é uma stem nova (papel `guide`, nome "Guia sintética"), 48 kHz, FLAC 24 bits como as demais (spec 0016), alinhada ao início da música. Vai para a biblioteca na nuvem como qualquer stem (sem cópia local duplicada).
- **R4a (ganho).** A guia sintética sai **+6 dB** sobre a fala normalizada (pedido do Fabiano, 01/01/2027), gravada no próprio WAV com limitador de joelho suave (linear até 0,7, teto em 0,99), sem distorção nos picos. Guias já criadas precisam de "Refazer" para pegar o ganho.
- **R5 (ativa).** Cada música guarda qual guia está ativa (`guideActive`: original ou sintética). A inativa fica muda no motor (ganho 0), sem sair do pacote. A troca aparece no Palco/Mixer e na Montagem; vale para a música toda.
- **R6 (refazer).** Mudou seção, nome, BPM ou compasso: a guia sintética fica marcada "desatualizada" e "Refazer" substitui a stem anterior (nunca acumula versões). Vozes já geradas são reaproveitadas quando o texto não mudou.
- **R7 (voz).** A voz é gerada **na hora, para qualquer nome de seção**, pelo Google Cloud Text-to-Speech (Chirp 3 HD, pt-BR), chamado pelo site (`POST /api/voz`): a chave do Google fica como segredo no servidor, nunca no app nem no repositório. A internet só é usada ao gerar; a stem fica em disco e o show não depende dela. Sem internet, sem conta ou com o site fora, a geração inteira usa a **voz do aparelho** (SAPI no Windows, AVSpeech no iOS), nunca misturando as duas (decisão do Fabiano em 01/01/2027: o pacote de falas prontas e a voz offline foram trocados por esta).
- **R7a (site).** `/api/voz` exige login, aceita texto de até 60 letras e vozes `pt-BR-Chirp3-HD-*`, guarda a fala em cache compartilhado (texto, voz e velocidade iguais não chamam o Google de novo) e limita a **300 falas novas por conta por dia** (erro `limite_diario`). Sem chave configurada responde `voz_nao_configurada`.
- **R8 (erros).** Sem voz nenhuma (site e aparelho): erro claro, nada é gravado e a guia atual continua ativa. Falha em uma fala: lista qual e não cria a stem pela metade.
- **R9 (motor).** Nenhuma mudança no callback: a guia sintética é só mais uma stem. Manifesto novo campo sobe `format`; pacotes antigos abrem sem o campo (guia original ativa).

## Critérios de aceite (viram testes antes do código)
- A1. Dado seções nos compassos 1, 9, 17 a 120 BPM 4/4, as falas começam nas amostras dos compassos 8 e 16 (e pré-contagem para a 1ª), com tolerância de 1 amostra.
- A2. Com `tempoChanges` no meio da música, as posições seguem o mapa de BPM.
- A3. Fala maior que um compasso é acelerada até 15% e nunca invade a fala anterior.
- A4. Dois nomes iguais geram a voz uma vez só (contador do gerador falso).
- A5. Trocar a guia ativa muda só o ganho das duas stems; as duas continuam no pacote; pacote antigo abre com a original ativa.
- A11. Ganho: fala de 0,2 sai em ~0,4 (+6 dB) e nenhum pico passa de 1,0.
- A12. Contagem: com 4 compassos livres a 120 BPM 4/4 os números caem em 6,0, 6,5, 7,0 e 7,5 s e o nome em 4,0 s; com 1 compasso livre o nome toma o tempo 1; em 3/4 são três números; sem espaço não há contagem e há aviso; a 240 BPM, com fala de 0,5 s, a contagem vira meio tempo (Um no tempo 1, Dois no 3) com as falas inteiras; a 120 BPM com fala de 0,6 s os quatro números saem inteiros, no tempo e somados.
- A13. Seção "Contagem" com 2 compassos: nome da seção seguinte no 1º e "Um…Quatro" no 2º; com 1 compasso "Intro, Dois, Três, Quatro"; carregar a música começa no Início da cifra; uma Contagem sozinha não vale.
- A13b. "Contagem aqui" a 6,2 s com compasso 1 em 10 s e compasso de 2 s cria 2 compassos, Início em 6,0 s, Intro e Verso no mesmo segundo de antes e âncora de BPM deslocada; "Tirar Contagem" devolve Início 10 s e a âncora original; ponto depois do compasso 1 ou sem áudio antes dá erro.
- A14. Comprimir a fala do nome (senoide de 440 Hz, 10%) continua a 440 Hz, sem subir o tom.
- A6. Refazer substitui a stem anterior (uma só guia sintética); editar seção marca "desatualizada".
- A9. Site: cache (2ª fala igual não chama o Google), limite diário por conta, texto e voz inválidos recusados, Google fora do ar devolve 502 sem guardar nada.
- A10. App: o pedido leva o token da conta; sem o site, a geração usa a voz do aparelho inteira; falha do site no meio da geração é erro.
- A7. Gerador falso com erro: nada gravado, guia ativa inalterada.
- A8. Checklist de tempo real sem mudança; ABI e cabeçalho C passam.

## Fora do escopo
- Dar um compasso de contagem a músicas que começam direto no compasso 1 (ver R3b: o usuário cria a seção Contagem com o Início marcado; fazer isso sozinho exige mexer em todas as stems ou no motor; ver a análise de custo na thread de 01/01/2027).
- Contagem ("1, 2, 3, 4") e fala de troca de acorde ou letra.
- Clonar a voz da guia original.
- Várias vozes ou idiomas por música (v1: um idioma por geração).
- Gerar em tempo real durante o show.

## Decisões
- **Voz do Google pelo site** (Fabiano, 01/01/2027), com a voz do aparelho como reserva. As vozes do sistema soaram desanimadas e Piper, Kokoro e espeak-ng foram descartados (voz fraca; espeak-ng é GPL).
- Custo: Chirp 3 HD sai a US$ 30 por milhão de caracteres, com 1 milhão grátis por mês; uma música leva umas 100 letras. Cache e limite diário seguram o gasto.
- **A conferir antes de publicar:** os termos do Google para embutir o áudio gerado num app vendido (não consegui ler a cláusula) e o nome exato das vozes pt-BR do Chirp 3 HD (a página só lista nomes, o padrão `pt-BR-Chirp3-HD-Aoede` é o formato documentado).
- **Voz única:** Aoede (`pt-BR-Chirp3-HD-Aoede`), escolhida pelo Fabiano em 01/01/2027 após ouvir as amostras; o diálogo não oferece outras vozes nem deixa escolher a do aparelho.
- Animação: o Chirp 3 HD não tem controle de emoção; o app acrescenta "!" ao nome ("Refrão!") e usa velocidade 1,1.
- Guia ativa: campo `syntheticGuideActive` em `Song` (dados do app, não no manifesto). A que não está ativa fica no pacote com ganho mudo no mix; pacote sem o campo abre com a sintética ativa, se existir.
- Desatualizada: assinatura (sha1) das falas e tempos gravada em `playvs-48k/guia-sintetica.assinatura`.
- Testes com voz real só em aparelho e no site publicado; a CI usa voz falsa.
- Para ligar: criar o projeto no Google Cloud, ativar a Cloud Text-to-Speech API, criar uma chave de API restrita a essa API e cadastrá-la como segredo `GOOGLE_TTS_KEY` do Worker (`wrangler secret put GOOGLE_TTS_KEY`), nunca no chat nem no repositório; rodar a migração 0007 (o fluxo "Web publicar" já aplica).
