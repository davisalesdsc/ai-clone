"""Processo que o app deixa rodando: recebe pedidos em JSON pela entrada e responde pela saída."""
import json
import os
import sys
import time
import traceback

# A saída fica só para as respostas; qualquer print dos modelos vai para o log.
resposta = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
os.dup2(2, 1)


def responder(**dados):
    resposta.write(json.dumps(dados, ensure_ascii=False) + "\n")


import motor  # noqa: E402

if "--baixar" in sys.argv:
    # Internet instável: insiste; o que já baixou é aproveitado.
    for tentativa in range(1, 9):
        try:
            motor._modelo()
            motor._marca()
            sys.exit()
        except Exception:
            traceback.print_exc()
            time.sleep(5 * tentativa)
    sys.exit(1)

for linha in sys.stdin:
    pedido = json.loads(linha)
    try:
        if pedido.pop("so_emocao", False):
            responder(tipo="cor", **motor.colorir(**pedido))
            continue
        saida = motor.converter(progresso=lambda i, n: responder(tipo="passo", feito=i, total=n), **pedido)
        responder(tipo="fim", **saida)
    except Exception as e:
        traceback.print_exc()
        responder(tipo="erro", mensagem=str(e) or type(e).__name__)
