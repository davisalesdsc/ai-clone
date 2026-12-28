#!/bin/bash
# Chamado pelo app. Instala tudo em UMA pasta e informa o andamento:
#   @passo <porcentagem> <texto>     @erro <texto>
RES="$(cd "$(dirname "$0")" && pwd)"
D="${MEUCLONADOR_DADOS:-$HOME/Library/Application Support/MeuClonador}"
mkdir -p "$D/bin" "$D/modelos"
exec 3>&1 >"$D/instalacao.log" 2>&1
export UV_PYTHON_INSTALL_DIR="$D/python" UV_CACHE_DIR="$D/cache-instalacao" UV_LINK_MODE=clone
export HF_HUB_DOWNLOAD_TIMEOUT=60 HF_HUB_ETAG_TIMEOUT=60 UV_HTTP_TIMEOUT=120
export MEUCLONADOR_DADOS="$D" HF_HOME="$D/modelos" PATH="$D/bin:$PATH" PYTORCH_ENABLE_MPS_FALLBACK=1

filho=""; vigia=""
trap '[ -n "$filho" ] && kill $filho; [ -n "$vigia" ] && kill $vigia; exit 1' TERM INT
diga() { echo "@passo $1 $2" >&3; }
falhou() { [ -n "$vigia" ] && kill $vigia; echo "@erro $1" >&3; exit 1; }
# etapa <de> <até> <MB esperados> <pasta vigiada> <texto> <comando...>: barra pelo que já baixou
etapa() {
  local de=$1 ate=$2 mb=$3 pasta=$4 texto=$5; shift 5
  diga "$de" "$texto"
  ( while sleep 1; do
      tem=$(du -skc $pasta 2>/dev/null | awk 'END {print int($1/1024)}')
      p=$((de + (ate - de) * tem / mb)); [ $p -gt $ate ] && p=$ate
      echo "@passo $p $texto" >&3
    done ) & vigia=$!
  "$@" & filho=$!
  wait $filho; local r=$?
  kill $vigia; wait $vigia 2>/dev/null; vigia=""; filho=""
  return $r
}

diga 0 "Preparando"
# O motor anterior (Seed-VC) não é mais usado: sai antes, para abrir espaço para o novo.
rm -rf "$D/seed-vc" "$D/modelos/hub/models--facebook--hubert-large-ll60k" \
  "$D/modelos/hub/models--openai--whisper-small" "$D"/modelos/hub/models--nvidia--bigvgan*
if [ ! -x "$D/bin/uv" ]; then
  curl -LsSf --retry 6 --retry-delay 5 --retry-connrefused https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$D/bin" sh
  [ -x "$D/bin/uv" ] || falhou "Não consegui baixar o instalador. Confira a internet e tente de novo."
fi
"$D/bin/uv" venv --allow-existing --python 3.10 --python-preference only-managed "$D/venv" ||
  falhou "Não consegui preparar o ambiente. Confira a internet e tente de novo."
cd "$D"
etapa 4 42 900 cache-instalacao "Baixando o motor de áudio" \
  "$D/bin/uv" pip install --python "$D/venv/bin/python" -r "$RES/requirements.txt" &&
  etapa 42 45 60 cache-instalacao "Baixando o conversor de voz" \
  "$D/bin/uv" pip install --python "$D/venv/bin/python" --no-deps -r "$RES/requirements-sem-extras.txt" ||
  falhou "Não consegui baixar o motor de áudio. Confira a internet e o espaço livre."
rm -rf "$D/cache-instalacao"
ffmpeg=$("$D/venv/bin/python" -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())') &&
  ln -sf "$ffmpeg" "$D/bin/ffmpeg" && "$D/bin/ffmpeg" -version | head -1 ||
  falhou "Faltou uma peça de áudio na instalação. Tente de novo."
etapa 46 99 1060 modelos "Baixando o modelo de voz" \
  "$D/venv/bin/python" "$RES/servidor.py" --baixar ||
  falhou "Não consegui baixar o modelo de voz. Confira a internet e tente de novo."
cp "$RES/requirements.txt" "$D/instalado.txt"
diga 100 "Pronto"
