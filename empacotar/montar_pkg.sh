#!/bin/bash
# Roda em um Mac (ou no GitHub Actions): gera MeuClonador.pkg
set -e
cd "$(dirname "$0")/.."
RAIZ=$(mktemp -d)
C="$RAIZ/MeuClonador.app/Contents"
mkdir -p "$C/MacOS" "$C/Resources"
cp empacotar/Info.plist "$C/"
cp app/abrir.sh "$C/MacOS/MeuClonador"
cp app/janela.py app/motor.py app/requirements.txt app/instalar.command "$C/Resources/"
chmod 755 "$C/MacOS/MeuClonador" "$C/Resources/instalar.command"
# Sem "relocação": o app vai sempre para /Applications.
pkgbuild --analyze --root "$RAIZ" componentes.plist
plutil -replace 0.BundleIsRelocatable -bool NO componentes.plist
pkgbuild --root "$RAIZ" --component-plist componentes.plist --install-location /Applications \
  --identifier io.github.meuclonador --version 1.0 MeuClonador.pkg
