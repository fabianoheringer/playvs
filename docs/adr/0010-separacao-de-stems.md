# ADR-010 – Separação de stems por IA (HT-Demucs em GPU sob demanda)

Status: Proposto (28/12/2026; decide o Fabiano ao aprovar o PR). Spec: 0014 (Rascunho).

## Contexto
O Fabiano quer gerar stems a partir de áudio/vídeo de músicas (estilo Moises.ai e Harmony AI Studio).
Workers da Cloudflare não rodam o modelo; o app Windows pode, mas devagar sem GPU. Custo deve ficar perto de zero na validação.

## Decisão
- Modelo v1: HT-Demucs (4 stems) e `htdemucs_6s` (6 stems), licença MIT, via `audio-separator` (MIT).
- Execução v1: função em GPU sob demanda (Modal, cobrança por segundo), chamada pela API do site (Cloudflare Worker) com fila, cota por conta e teto mensal de gasto.
- Áudio de entrada apagado ao fim do trabalho; saída WAV 48 kHz/24 bits entra na biblioteca única da nuvem (0013).
- Link do YouTube: não roda em servidor. Se aprovado, só no app Windows, na máquina do usuário (fase 2).
- Mudar o tom: no mesmo trabalho; biblioteca de licença permissiva (SoundTouch LGPL ou reamostragem), nunca Rubber Band GPL. Limites de cota e gasto configuráveis, desligados por padrão.
- Contrato de API independente do fornecedor, para trocar de nuvem ou rodar local (ONNX) depois.

## Alternativas
- Só local (ONNX no Windows): custo zero, mas lento sem GPU e mais código; fica como fase 3.
- VPS com GPU fixa: paga parada; só com volume.
- Serviço de terceiros por API (LALAL.AI etc.): menos trabalho, mas custo por minuto e dependência de termos alheios.
- RoFormer como padrão: melhor voz, porém licença dos pesos varia e é mais lento; fica como perfil opcional.

## Consequências
- Um fornecedor a mais (Modal); custo estimado ≈ US$ 0,005–0,03 por música, dentro do crédito grátis na validação (a medir).
- Áudio de terceiros trafega pela nuvem: exige termo de uso, retenção curta e consulta jurídica antes de abrir a mais usuários.
- Qualidade aproximada (vazamento; guitarra/piano do 6s fracos) deve ser dita ao usuário.
- Sem impacto no motor de áudio ou no tempo real.
