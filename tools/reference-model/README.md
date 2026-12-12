# Modelo de referência (spec 0002, A7)

`playvs_model.py` refaz em Python puro, sem usar o código do motor, a renderização offline:
lê o `poc-manifest.json` e os WAVs, soma estéreo em mono como (E+D)/2, aplica o `gainDb` do
manifesto e as trocas de ganho com rampa linear de 64 amostras (na amostra `N + k` o ganho é
`de + (para - de) * k / 64`, para `k` de 0 a 64), soma os stems por bus na ordem do manifesto,
limita a ±1 e compara com a saída do motor.

O CTest roda isto depois do `playvs_a7_render`, que gera 30 s do conjunto de teste, renderiza
com blocos de 64, 128 e 256 amostras e grava `motor.f32` e `comandos.json`. A tolerância é
0,00001; hoje a saída sai idêntica amostra por amostra no Linux.

Só usa a biblioteca padrão do Python 3.
