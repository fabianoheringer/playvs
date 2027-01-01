# Anexo da spec 0015 — Viabilidade, custos, benefícios e riscos

Data: 28/12/2026. Números de preço vêm das páginas públicas citadas; tempos de GPU são **estimativas
a medir** no critério A1 (nenhum benchmark foi rodado ainda).

## 1. O que os concorrentes fazem
- **Moises.ai:** separa voz/bateria/baixo/guitarra/piano/cordas etc., ajusta andamento e tom, detecta acordes, tem player para ensaio e (em 2026) o "AI Studio" com DAW. Plano grátis com poucos envios por mês; o preço dos planos pagos só aparece logado ([fonte](https://aisotools.com/pricing/moises)).
- **Harmony AI Studio:** referência indicada pelo Fabiano. Não achei página pública confiável com preços ou lista de recursos nesta pesquisa; **pedir ao Fabiano capturas/lista dos recursos que ele mais gosta** para fechar o escopo.
- **Outros:** LALAL.AI, StemSplit, Suno (stems avançados). Preços por minuto/plano mensal ([lalal.ai/pricing](https://lalal.ai/pricing)).
- **Diferença do PlayTracks:** o resultado cai direto no fluxo de palco (Montagem, seções, cifra, setlist, player offline). Os concorrentes não são feitos para tocar ao vivo.

## 2. Tecnologia (viável)
| Opção | Licença | Stems | Observação |
|---|---|---|---|
| HT-Demucs (4 stems) e `htdemucs_6s` | MIT | voz, bateria, baixo, outros (+ guitarra, piano no 6s) | Padrão aberto; guitarra/piano do 6s são mais fracos |
| BS-/Mel-Band RoFormer (via `audio-separator`, MIT) | pesos variam por modelo: **checar um a um** | voz/instrumental de alta qualidade | Melhor SDR em voz, mais lento (4–6× com overlap alto) |
| ONNX de HT-Demucs 6s | MIT, 258 MB (136 MB fp16) | 6 | CPU de um M4 Pro: ~0,2× tempo real; GPU ≥5× mais rápido ([fonte](https://huggingface.co/StemSplitio/htdemucs-6s-onnx)) |

`audio-separator` (MIT) roda Demucs, MDX e RoFormer em CUDA, Apple Silicon e CPU ([PyPI](https://pypi.org/project/audio-separator/)). Recomendação: **HT-Demucs 6s como v1** (MIT, 6 stems, previsível), RoFormer só para um perfil "melhor voz" depois de conferir a licença dos pesos.

## 3. Onde rodar
| Caminho | Prós | Contras |
|---|---|---|
| **A. GPU sob demanda (Modal)** | Paga por segundo; US$ 30/mês grátis no plano Starter; sem servidor para cuidar | Áudio sai do PC do usuário; Workers da Cloudflare não rodam o modelo, então é um 2º fornecedor; cold start de dezenas de segundos |
| B. Local no Windows (ONNX) | Custo zero, offline, privacidade | Sem GPU a separação leva minutos; modelo de 136–258 MB para baixar; mais código (onnxruntime por FFI) |
| C. VPS com GPU fixa (RunPod etc.) | Previsível em volume alto | Paga parada; manutenção |

Recomendação: **A na v1**, B como fase 3 (mesmo contrato de API), C só se o volume justificar.

## 4. Custo estimado (caminho A)
Preços Modal por segundo ([modal.com/pricing](https://modal.com/pricing)): T4 US$ 0,000150; L4 0,000206; A10 0,000275; L40S 0,000553.
Premissa **a medir**: música de 4 min leva 20–60 s de GPU (L4/A10) mais 10–30 s de cold start.

| Cenário | Segundos GPU | Custo por música | 
|---|---|---|
| Otimista (L4, 25 s, quente) | 25 | ≈ US$ 0,005 |
| Provável (L4, 60 s com cold start) | 60 | ≈ US$ 0,012 |
| Pessimista (A10, 120 s, RoFormer) | 120 | ≈ US$ 0,033 |

- Com US$ 30 grátis/mês: de ~900 a ~6.000 músicas por mês antes de pagar algo. Para poucos usuários em validação, **custo ≈ US$ 0**.
- Armazenamento: Dropbox do Fabiano (12 TB livres); 6 stems WAV 48/24 de 4 min ≈ 400–500 MB por música (decisão v1: WAV 48/24 como na spec R6; FLAC é opção a medir na fase 0).
- Banda/transferência: 4 min de áudio original (~5–40 MB) sobe; ~500 MB de stems descem para o app, uma vez.
- Pagar por gasto: R9 impõe teto mensal; o pior caso fica limitado pelo teto.

## 5. Benefícios
- Fecha o maior atrito do músico: hoje precisa de stems prontos (comprados ou feitos em outro app). Qualquer música vira "track" tocável com a banda ao vivo.
- Reaproveita Montagem, seções, cifra, letra e acordes pelo áudio (0008) sobre os stems gerados.
- Diferencial frente ao Moises: foco em palco e setlist, offline no show.
- Pode virar plano pago do site no futuro (a cota por conta já existe).

## 6. Riscos
- **Direitos autorais (alto).** Separar uma música alheia gera obra derivada; uso pessoal de ensaio é o caso defensável, uso em show público pode exigir licença (no Brasil, ECAD cobre a execução; a separação em si é zona cinzenta). Mitigar com termo de uso, nada público, nada compartilhado entre contas, apagar o original. **Consultar advogado antes de abrir a mais gente.**
- **Link do YouTube (alto).** Os termos do YouTube proíbem baixar conteúdo; extrair áudio é "zona cinzenta" para uso pessoal ([resumo](https://stemsplit.io/blog/extract-audio-from-youtube)). Rodar `yt-dlp` em servidor também costuma ser bloqueado por detecção de robô e expõe o PlayTracks como o infrator. Por isso R2 é só no PC do usuário, fase 2, opcional. Nota: o PlayTracks não deve disfarçar o app de navegador (lição do Cifra Club, spec 0007).
- **Qualidade.** Vazamento entre stems; guitarra e piano do modelo 6s são fracos; bateria e baixo bons, voz boa. Prometer "aproximado" (R12).
- **Cold start e fila.** Pico de pedidos; mitigar com fila por usuário e estimativa honesta.
- **Fornecedor.** Modal muda preço ou limites; manter o contrato de API simples para trocar (RunPod, Replicate) ou ir ao caminho B.
- **Privacidade (LGPD).** Áudio do usuário sai do PC; termo, retenção curta, exclusão com a conta (0012 R4).
- **Impacto no motor:** nenhum. Tudo acontece fora do callback de áudio; os stems entram como arquivos comuns (CLAUDE.md, checklist de tempo real não se aplica).

## 7. Plano em fases
| Fase | Entrega | Esforço (estimativa) |
|---|---|---|
| 0 | Medir: rodar HT-Demucs 6s em 5 músicas na GPU e no PC do Fabiano (tempo, SDR/soma, escuta cega) | 1–2 dias |
| 1 | Backend: worker Modal + endpoint na API (fila, cota, teto), site e app "Gerar stems" por arquivo | 2–3 semanas |
| 2 | Link do YouTube no app Windows (se aprovado) | 3–5 dias |
| 3 | Separação local no Windows (ONNX) | 2–3 semanas |
| 4 | Perfil "melhor voz" (RoFormer), "sem voz/sem bateria" refinado | 1 semana |

## 7b. Medição real na máquina do Fabiano (28/12/2026)
RTX 5060 Ti 16 GB (Ryzen 5800X3D, 32 GB, Windows, sempre ligada), driver 621.24, torch 2.11.0+cu128, `audio-separator` 0.47.0, áudio **sintético** de 240 s (serve para tempo, não para qualidade):

| Modelo | Execução | Separar 240 s | Pico VRAM | Stems |
|---|---|---|---|---|
| htdemucs | fria | 46,5 s (inclui aquecimento) | 781 MB | 4 |
| htdemucs | quente | 12,4 s | 783 MB | 4 |
| htdemucs_6s | fria | 12,7 s | 734 MB | 6 |
| htdemucs_6s | quente | 13,1 s | 734 MB | 6 |

Cerca de 13 s para 4 min de música (~18× tempo real) e < 1 GB de VRAM: **A1 (≤ 90 s) passa com folga**. Custo marginal: zero (energia). Armadilhas encontradas: (1) `pip install audio-separator[gpu]` troca o torch por uma versão **CPU**; o setup precisa reinstalar `torch==2.11.0+cu128` com `--force-reinstall --no-deps` (a causa provável da espera do bench no Modal); (2) `onnxruntime-gpu` pede CUDA 13, então modelos ONNX caem para CPU (não afeta Demucs, que roda no PyTorch); (3) a placa Blackwell exige PyTorch com CUDA ≥ 12.8; (4) o download do torch precisou de `--default-timeout 300 --retries 10`. Ainda falta a qualidade (escuta cega, A9/A13) com músicas reais.

## 8. Mudar o tom (R13)
Viável no mesmo trabalho da GPU/CPU da nuvem. Bibliotecas: **Rubber Band** é GPL (só com licença comercial paga), então fora; **SoundTouch** é LGPL (aceitável ligada dinamicamente) e o **librosa/pyrubberband** dependem do Rubber Band. Opção a testar na fase 0: SoundTouch e reamostragem com compensação de tempo (`ffmpeg atempo` + `asetrate`), comparando em escuta cega. Gatilho de revisão do custo: se o crédito grátis do Modal acabar ou o preço da GPU subir mais de 50%, rever o ADR-010. Custo: segundos de CPU por stem, desprezível frente à separação. Melhor qualidade: mudar o tom por stem (voz separada soa melhor que a mixagem inteira), vantagem do fluxo de stems sobre o Moises em músicas já mixadas.

## 9. Origem do custo (esclarecimento)
O custo estimado é de **processamento em GPU por música** (Modal, por segundo), não de licença: Demucs e `audio-separator` são MIT, grátis. O custo de licença é zero; o que pode custar é Rubber Band (GPL) se escolhido, por isso fica de fora.

## 10. Recomendação
Aprovar a fase 0 e a fase 1 por arquivo (sem YouTube), com o ADR-010 aceito. Decidir o link do YouTube só depois de ver a qualidade e de consultar um advogado sobre o uso em show.
