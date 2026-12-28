#!/bin/bash
# Roda em um Mac com as ferramentas da Apple (ou no GitHub Actions): gera MeuClonador.pkg
set -e
cd "$(dirname "$0")/.."
RAIZ=$(mktemp -d)
C="$RAIZ/MeuClonador.app/Contents"
mkdir -p "$C/MacOS" "$C/Resources/motor"
cp empacotar/Info.plist "$C/"
cp motor/* "$C/Resources/motor/"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos12.0 \
  mac/Modelo.swift mac/Telas.swift mac/Principal.swift -o "$C/MacOS/MeuClonador"
I=$(mktemp -d)/Icone.iconset; mkdir "$I"
for t in 16 32 128 256 512; do
  sips -z $t $t mac/icone.png --out "$I/icon_${t}x${t}.png" >/dev/null
  sips -z $((t * 2)) $((t * 2)) mac/icone.png --out "$I/icon_${t}x${t}@2x.png" >/dev/null
done
iconutil -c icns "$I" -o "$C/Resources/Icone.icns"
codesign --force -s - "$RAIZ/MeuClonador.app"
# Sem "relocação": o app vai sempre para /Applications.
pkgbuild --analyze --root "$RAIZ" componentes.plist
plutil -replace 0.BundleIsRelocatable -bool NO componentes.plist
pkgbuild --root "$RAIZ" --component-plist componentes.plist --install-location /Applications \
  --identifier io.github.meuclonador --version 2.3 MeuClonador.pkg
