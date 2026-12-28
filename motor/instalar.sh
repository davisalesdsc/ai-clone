#!/bin/bash
# Chamado pelo app. Instala tudo em UMA pasta e informa o andamento:
#   @passo <porcentagem> <texto>     @erro <texto>
RES="$(cd "$(dirname "$0")" && pwd)"
D="${MEUCLONADOR_DADOS:-$HOME/Library/Application Support/MeuClonador}"
SEEDVC=51383efd921027683c89e5348211d93ff12ac2a8
mkdir -p "$D/bin" "$D/seed-vc" "$D/modelos" "$D/seed-vc/checkpoints"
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
if [ ! -x "$D/bin/uv" ]; then
  curl -LsSf --retry 6 --retry-delay 5 --retry-connrefused https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$D/bin" sh
  [ -x "$D/bin/uv" ] || falhou "Não consegui baixar o instalador. Confira a internet e tente de novo."
fi
"$D/bin/uv" venv --allow-existing --python 3.10 --python-preference only-managed "$D/venv" ||
  falhou "Não consegui preparar o ambiente. Confira a internet e tente de novo."
cd "$D"
etapa 4 34 900 cache-instalacao "Baixando o motor de áudio" \
  "$D/bin/uv" pip install --python "$D/venv/bin/python" -r "$RES/requirements.txt" ||
  falhou "Não consegui baixar o motor de áudio. Confira a internet e o espaço livre."
rm -rf "$D/cache-instalacao"
diga 34 "Baixando o conversor de voz"
curl -LsSf --retry 6 --retry-delay 5 --retry-connrefused "https://github.com/Plachtaa/seed-vc/archive/$SEEDVC.tar.gz" -o "$D/seed-vc.tar.gz" &&
  tar xzf "$D/seed-vc.tar.gz" --strip-components=1 -C "$D/seed-vc" ||
  falhou "Não consegui baixar o conversor de voz. Confira a internet e tente de novo."
rm -rf "$D/seed-vc.tar.gz" "$D/seed-vc/examples"
ffmpeg=$("$D/venv/bin/python" -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())') &&
  ln -sf "$ffmpeg" "$D/bin/ffmpeg" && "$D/bin/ffmpeg" -version | head -1 ||
  falhou "Faltou uma peça de áudio na instalação. Tente de novo."
cd "$D/seed-vc"
etapa 36 99 2170 "../modelos checkpoints" "Baixando os modelos de voz" \
  "$D/venv/bin/python" "$RES/servidor.py" --baixar ||
  falhou "Não consegui baixar os modelos de voz. Confira a internet e tente de novo."
# Sobras da versão anterior do app, que não são mais usadas.
for velho in checkpoints/models--Plachta--Seed-VC/snapshots/*/v2/ar_base.pth \
             checkpoints/models--Plachta--ASTRAL-quantization/snapshots/*/bsq32/bsq32_light.pth; do
  if [ -L "$velho" ]; then rm -f "$(dirname "$velho")/$(readlink "$velho")" "$velho"; fi
done
cp "$RES/requirements.txt" "$D/instalado.txt"
diga 100 "Pronto"
