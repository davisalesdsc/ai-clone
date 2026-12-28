#!/bin/bash
# Executável do .app
RES="$(cd "$(dirname "$0")/../Resources" && pwd)"
D="$HOME/Library/Application Support/MeuClonador"
if ! cmp -s "$RES/requirements.txt" "$D/instalado.txt"; then
  exec open -a Terminal "$RES/instalar.command"
fi
export MEUCLONADOR_DADOS="$D" HF_HOME="$D/modelos" PATH="$D/bin:$PATH" PYTORCH_ENABLE_MPS_FALLBACK=1
cd "$D/seed-vc"
exec "$D/venv/bin/python" "$RES/janela.py" >>"$D/app.log" 2>&1
