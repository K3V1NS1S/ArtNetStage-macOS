#!/bin/bash
# Compila ArtNet Stage SENZA Xcode, usando solo i Command Line Tools,
# e crea il bundle ArtNetStage.app nella stessa cartella dello script.
#
# Uso:   bash build_app.sh
#
# Icona: se accanto allo script c'è AppIcon.png (quadrata, consigliato 1024x1024),
# viene convertita in AppIcon.icns con `sips` + `iconutil` (strumenti di macOS) e inserita
# nel bundle. Senza AppIcon.png l'app viene creata con l'icona generica.
set -euo pipefail
cd "$(dirname "$0")"

APP="ArtNetStage.app"
NAME="ArtNetStage"
MIN_MACOS="13.0"

APP_VERSION="4.28"       # CFBundleShortVersionString (deve coincidere con AppInfo.version nel codice)
APP_BUILD="4.28"          # CFBundleVersion            (deve coincidere con AppInfo.build nel codice)
ICON_SRC="AppIcon.png"  # sorgente dell'icona, nella cartella principale del repository
ICON_NAME="AppIcon"     # nome del file .icns nel bundle = valore di CFBundleIconFile

if ! command -v swiftc >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Compilatore Swift non trovato."
    echo "Installa i Command Line Tools (molto più leggeri di Xcode) con:  xcode-select --install"
    echo "poi rilancia:  bash build_app.sh"
    exit 1
fi

# Converte un PNG quadrato in un file .icns con tutte le dimensioni richieste da macOS.
#   $1 = PNG sorgente   $2 = file .icns di destinazione
# Restituisce 0 se l'icona è stata creata, 1 altrimenti (il chiamante decide cosa fare).
make_icns() {
    local src="$1" dst="$2" tmp iconset w h spec px name

    if ! command -v sips >/dev/null 2>&1 || ! command -v iconutil >/dev/null 2>&1; then
        echo "  'sips' o 'iconutil' non trovati (servono macOS)."
        return 1
    fi

    w="$(sips -g pixelWidth "$src" 2>/dev/null | awk '/pixelWidth/ {print $2}')"
    h="$(sips -g pixelHeight "$src" 2>/dev/null | awk '/pixelHeight/ {print $2}')"
    if [ -z "$w" ] || [ -z "$h" ]; then
        echo "  '$src' non sembra un'immagine valida."
        return 1
    fi
    if [ "$w" != "$h" ]; then
        echo "  '$src' è ${w}x${h}: l'icona deve essere quadrata (consigliato 1024x1024)."
        return 1
    fi
    if [ "$w" -lt 1024 ]; then
        echo "  Avviso: '$src' è ${w}x${w}, le dimensioni grandi risulteranno sfocate (consigliato 1024x1024)."
    fi

    tmp="$(mktemp -d)"
    iconset="$tmp/$ICON_NAME.iconset"
    mkdir -p "$iconset"

    # Serie standard di un .iconset: "pixel nome-file"
    for spec in \
        "16 icon_16x16"      "32 icon_16x16@2x" \
        "32 icon_32x32"      "64 icon_32x32@2x" \
        "128 icon_128x128"   "256 icon_128x128@2x" \
        "256 icon_256x256"   "512 icon_256x256@2x" \
        "512 icon_512x512"   "1024 icon_512x512@2x"; do
        px="${spec%% *}"
        name="${spec#* }"
        if ! sips -z "$px" "$px" "$src" --out "$iconset/$name.png" >/dev/null 2>&1; then
            echo "  Ridimensionamento a ${px}px non riuscito."
            rm -rf "$tmp"
            return 1
        fi
    done

    if ! iconutil -c icns "$iconset" -o "$dst" >/dev/null 2>&1; then
        echo "  'iconutil' non è riuscito a creare il file .icns."
        rm -rf "$tmp"
        return 1
    fi

    rm -rf "$tmp"
    return 0
}

ARCH="$(uname -m)"          # arm64 oppure x86_64
echo "Architettura: $ARCH  ·  macOS minimo: $MIN_MACOS  ·  versione $APP_VERSION ($APP_BUILD)"
swiftc --version 2>&1 | head -1

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$NAME" -name '*.swift' | sort)
echo "File sorgente: ${#SOURCES[@]}"

compile_for() {   # $1 = architettura, $2 = file di output
    swiftc -O -wmo -parse-as-library \
        -module-name "$NAME" \
        -target "$1-apple-macosx${MIN_MACOS}" \
        "${SOURCES[@]}" \
        -o "$2"
}

echo "Compilo… (1-3 minuti, i warning sono normali)"
if [ "${UNIVERSAL:-0}" = "1" ]; then
    # Binario universale (Apple Silicon + Intel), usato dalla build su GitHub.
    compile_for arm64 "build_tmp_arm64"
    compile_for x86_64 "build_tmp_x86_64"
    lipo -create build_tmp_arm64 build_tmp_x86_64 -output "$APP/Contents/MacOS/$NAME"
    rm -f build_tmp_arm64 build_tmp_x86_64
else
    compile_for "$ARCH" "$APP/Contents/MacOS/$NAME"
fi

# Info.plist del bundle: parte dal file del progetto (tipo di file .artnetstage, permesso rete locale)…
if [ ! -f Info.plist ]; then
    echo "Info.plist non trovato accanto a build_app.sh."
    exit 1
fi
PLIST="$APP/Contents/Info.plist"
cp Info.plist "$PLIST"

# …e riceve versione e icona in modo esplicito (plutil -replace aggiunge la chiave se manca).
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$PLIST"
plutil -replace CFBundleVersion -string "$APP_BUILD" "$PLIST"

# Icona dell'app: AppIcon.png → AppIcon.icns → Contents/Resources + CFBundleIconFile
echo "Icona…"
ICON_OK=0
if [ -f "$ICON_SRC" ]; then
    if make_icns "$ICON_SRC" "$APP/Contents/Resources/$ICON_NAME.icns"; then
        ICON_OK=1
        echo "  $ICON_SRC → Contents/Resources/$ICON_NAME.icns"
    else
        echo "  Continuo senza icona personalizzata."
    fi
else
    echo "  $ICON_SRC non trovato accanto a build_app.sh: uso l'icona generica."
fi

if [ "$ICON_OK" = "1" ]; then
    plutil -replace CFBundleIconFile -string "$ICON_NAME" "$PLIST"
else
    plutil -remove CFBundleIconFile "$PLIST" 2>/dev/null || true   # nessun riferimento a un file inesistente
fi

plutil -lint "$PLIST" >/dev/null || { echo "Info.plist del bundle non valido."; exit 1; }

# Modello 3D «Kevin» (OBJ + materiale + texture): copiato in Contents/Resources, da dove l'app lo carica con SCNScene(named:).
MODEL_DIR="Modelli3D"
echo "Modello 3D Kevin…"
for MODEL_FILE in kevin.obj kevin.mtl kevin_texture.png; do
    if [ -f "$MODEL_DIR/$MODEL_FILE" ]; then
        cp "$MODEL_DIR/$MODEL_FILE" "$APP/Contents/Resources/$MODEL_FILE"
        echo "  $MODEL_DIR/$MODEL_FILE → Contents/Resources/$MODEL_FILE"
    else
        echo "  ATTENZIONE: $MODEL_DIR/$MODEL_FILE non trovato: «Aggiungi Kevin» ripiegherà sulla sagoma del manichino."
    fi
done

# Verifica del bundle PRIMA della firma: eseguibile, Info.plist, versioni e risorse (icona, modello 3D) al loro posto.
echo "Verifica bundle…"
[ -x "$APP/Contents/MacOS/$NAME" ] || { echo "  ERRORE: eseguibile mancante in $APP/Contents/MacOS/$NAME"; exit 1; }
BUNDLE_SHORT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUNDLE_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
echo "  CFBundleShortVersionString = $BUNDLE_SHORT   ·   CFBundleVersion = $BUNDLE_BUILD"
if [ "$BUNDLE_SHORT" != "$APP_VERSION" ] || [ "$BUNDLE_BUILD" != "$APP_BUILD" ]; then
    echo "  ERRORE: le versioni nell'Info.plist del bundle non coincidono con $APP_VERSION / $APP_BUILD."
    exit 1
fi
if [ "$ICON_OK" = "1" ] && [ ! -f "$APP/Contents/Resources/$ICON_NAME.icns" ]; then
    echo "  ERRORE: $ICON_NAME.icns non è stato copiato in Contents/Resources."
    exit 1
fi
for MODEL_FILE in kevin.obj kevin.mtl kevin_texture.png; do
    if [ -f "$APP/Contents/Resources/$MODEL_FILE" ]; then
        echo "  Contents/Resources/$MODEL_FILE ✓"
    else
        echo "  ATTENZIONE: Contents/Resources/$MODEL_FILE assente."
    fi
done

# Aggiorna la data del bundle così il Finder rilegge subito l'icona (PRIMA della firma: dopo di lei non si tocca più nulla).
touch "$APP"

# Firma ad-hoc (nessun account sviluppatore necessario), eseguita SEMPRE sul bundle .app finale. Nessuna sandbox:
# non si applica entitlement. Va fatta DOPO aver inserito icona, Info.plist e risorse, e dopo `lipo` (che invalida la
# firma del binario): su Apple Silicon un binario senza firma valida viene terminato da macOS all'avvio.
# È l'ULTIMO passaggio che modifica il bundle: dopo restano solo controlli in sola lettura.
# Prima si tolgono gli attributi estesi (resource fork, quarantena, ...) che farebbero fallire la firma.
echo "Firma ad-hoc…"
xattr -cr "$APP" 2>/dev/null || true
if ! codesign --force --deep --sign - "$APP"; then
    echo "  Prima firma non riuscita: riprovo dopo aver ripulito il bundle…"
    xattr -cr "$APP" 2>/dev/null || true
    find "$APP" -name '.DS_Store' -delete 2>/dev/null || true
    codesign --force --deep --sign - "$APP" || {
        echo "ERRORE: codesign --force --deep --sign - non è riuscito. L'app potrebbe non aprirsi."
        exit 1
    }
fi
if codesign --verify --deep --strict "$APP" 2>/dev/null; then
    echo "  Firma ad-hoc verificata ✓"
else
    echo "  ATTENZIONE: la verifica della firma ha segnalato un problema (codesign --verify --deep --strict)."
fi

echo
echo "Fatto: $(pwd)/$APP"
echo "Avvio con:  open \"$APP\""
if [ "${NO_OPEN:-0}" != "1" ]; then
    open "$APP" || true
fi
