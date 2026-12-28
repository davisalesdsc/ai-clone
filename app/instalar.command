#!/bin/bash
# Primeira abertura: instala tudo dentro de UMA pasta, sem Homebrew.
set -eo pipefail
RES="$(cd "$(dirname "$0")" && pwd)"
D="${MEUCLONADOR_DADOS:-$HOME/Library/Application Support/MeuClonador}"
SEEDVC=51383efd921027683c89e5348211d93ff12ac2a8
mkdir -p "$D/bin" "$D/seed-vc"
livre=$(df -k "$D" | awk 'NR==2 {print int($4/1048576)}')
echo "Espaço livre: ${livre} GB. O app ocupa vários GB."
if [ "$livre" -lt 8 ]; then
  echo "Libere pelo menos 8 GB e abra o app de novo."; exit 1
fi
export UV_PYTHON_INSTALL_DIR="$D/python" UV_CACHE_DIR="$D/cache-instalacao"
[ -x "$D/bin/uv" ] || curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="$D/bin" sh
"$D/bin/uv" venv --allow-existing --python 3.10 --python-preference only-managed "$D/venv"
"$D/bin/uv" pip install --python "$D/venv/bin/python" -r "$RES/requirements.txt"
curl -LsSf "https://github.com/Plachtaa/seed-vc/archive/$SEEDVC.tar.gz" |
  tar xz --strip-components=1 -C "$D/seed-vc"
rm -rf "$D/seed-vc/examples"
ffmpeg=$("$D/venv/bin/python" -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')
ln -sf "$ffmpeg" "$D/bin/ffmpeg"
"$D/bin/ffmpeg" -version | head -1
rm -rf "$D/cache-instalacao"
cp "$RES/requirements.txt" "$D/instalado.txt"
echo "Instalado. Abrindo o app..."
[ -n "$MEUCLONADOR_DADOS" ] || open "$RES/../.."
