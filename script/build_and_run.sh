#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
name=FaleMenos
bundle="$PWD/dist/$name.app"
mode="${1:-run}"
exe=FaleMenosHUD
default_assets="$PWD/.build/flare-large-mit"
if [[ -f "$PWD/.build/vsr-pt/manifest.json" ]]; then
  default_assets="$PWD/.build/vsr-pt"
fi
flare_assets="${SPEECHLESS_FLARE_DIR:-$default_assets}"
if [[ ! -f "$flare_assets/manifest.json" ]]; then
  echo "Prepare um leitor conforme as instruções do README.md." >&2
  exit 1
fi
# The English pack is pinned in this repository. A language pack, such as the
# Portuguese one from script/pack_portuguese.py, ships the digest list written
# beside its trained weights.
language="$(python3 -B -c 'import json,sys; print(json.load(open(sys.argv[1])).get("language","en"))' "$flare_assets/manifest.json")"
if [[ "$language" == pt ]]; then
  if [[ "$mode" == --release-layout ]]; then
    echo "VSR-PT é experimental e de uso não comercial. Escolha um pacote FLARE para distribuição." >&2
    exit 1
  fi
  bundle="$PWD/dist/pt/FaleMenos.app"
  assets_list=script/vsr-pt.sha256
  verify() { python3 -B script/convert_vsr_pt.py --verify --out "$1"; }
elif [[ "$language" == en ]]; then
  assets_list=script/flare.sha256
  verify() { python3 -B script/convert_flare.py --verify --out "$1"; }
else
  assets_list="${SPEECHLESS_FLARE_DIGESTS:?Set it to the .sha256 list written by script/pack_portuguese.py}"
  runtime="${SPEECHLESS_RUNTIME:-$HOME/Library/Application Support/FaleMenos/Runtime}"
  verify() { "$runtime/bin/python3" -B script/pack_portuguese.py verify --out "$1" --digests "$assets_list"; }
fi
verify "$flare_assets"
if [[ "$mode" == --standalone && "$language" != pt ]]; then
  echo "O pacote local independente exige o VSR-PT." >&2
  exit 1
fi
if [[ "$mode" == --package || "$mode" == --release-layout || "$mode" == --standalone ]]; then
  bundle="${2:?Provide a staging directory}/$name.app"
  [[ ! -e "$bundle" ]] || { echo "Staging bundle already exists" >&2; exit 1; }
else
  if [[ -d "$bundle/Contents/Resources/Runtime" ]]; then
    echo "Versão independente instalada. Use --standalone com uma pasta de preparação vazia." >&2
    exit 1
  fi
  # Stop only an earlier build launched from this checkout.
  while read -r pid; do
    [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
  done < <(ps -axo pid=,comm= | awk -v app="$bundle/Contents/MacOS/$exe" 'index($0, app) && substr($0, index($0,app)) == app {print $1}')
fi
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xswiftc -debug-prefix-map -Xswiftc "$PWD=."
binary="$(swift build -c release --show-bin-path)/$name"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources/Engine" .build/FaleMenos.iconset
cp "$binary" "$bundle/Contents/MacOS/$exe"
if [[ "$mode" == --release-layout ]]; then
  /usr/bin/strip -S "$bundle/Contents/MacOS/$exe"
fi
cp -R Engine/. "$bundle/Contents/Resources/Engine/"
mkdir -p "$bundle/Contents/Resources/FLARE"
for asset in $(awk '{print $2}' "$assets_list"); do
  cp "$flare_assets/$asset" "$bundle/Contents/Resources/FLARE/$asset"
done
verify "$bundle/Contents/Resources/FLARE"
find "$bundle/Contents/Resources/Engine" -type f \( -name '*.pyc' -o -name .DS_Store \) -delete
if [[ ! -f .build/FaleMenos.icns || script/Icon.swift -nt .build/FaleMenos.icns ]]; then
  swift script/Icon.swift .build/FaleMenos.iconset
  iconutil -c icns .build/FaleMenos.iconset -o .build/FaleMenos.icns
fi
cp .build/FaleMenos.icns "$bundle/Contents/Resources/"
cp Resources/Practice.plist "$bundle/Contents/Resources/"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FaleMenosHUD</string>
<key>LSUIElement</key><true/>
<key>CFBundleName</key><string>FaleMenos</string>
<key>CFBundleDisplayName</key><string>FaleMenos</string>
<key>CFBundleIdentifier</key><string>com.github.fonsecajr.falemenos</string>
<key>CFBundleIconFile</key><string>FaleMenos</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.13.2</string>
<key>FaleMenosDisplayVersion</key><string>0.13.2-research-preview</string>
<key>CFBundleVersion</key><string>24</string>
<key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>LSMultipleInstancesProhibited</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUseContinuityCameraDeviceType</key><true/>
<key>NSCameraUsageDescription</key><string>O FaleMenos lê seus lábios neste Mac. O teste livre e o ditado não são salvos.</string>
</dict></plist>
PLIST
if [[ "$language" == pt ]]; then
  plutil -replace CFBundleShortVersionString -string "0.13.4" "$bundle/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "26" "$bundle/Contents/Info.plist"
  plutil -replace FaleMenosDisplayVersion -string "0.13.4 · experimental" "$bundle/Contents/Info.plist"
  cat LICENSE THIRD_PARTY.md "$flare_assets/LICENSE" "$flare_assets/LICENSE.Punctuation" > "$bundle/Contents/Resources/Acknowledgements.txt"
fi
if [[ "$mode" == --release-layout ]]; then
  plutil -insert FaleMenosEmbeddedRuntime -bool true "$bundle/Contents/Info.plist"
  exit 0
fi
if [[ "$mode" == --standalone ]]; then
  runtime="${SPEECHLESS_RUNTIME:-$HOME/Library/Application Support/FaleMenos/Runtime}"
  "$runtime/bin/python3" -B script/embed_local.py "$bundle/Contents/Resources/Runtime"
  plutil -insert FaleMenosEmbeddedRuntime -bool true "$bundle/Contents/Info.plist"
  ./script/sign_local.sh "$bundle"
else
  xattr -cr "$bundle"
  codesign --force --timestamp=none --entitlements Resources/FaleMenos.entitlements --sign "${SPEECHLESS_SIGN_IDENTITY:-Apple Development}" "$bundle"
fi
python3 -B script/verify_camera.py "$bundle"
case "$mode" in
  --package|--standalone) codesign --verify --strict "$bundle" ;;
  run) /usr/bin/open -n "$bundle" ;;
  --debug) lldb -- "$bundle/Contents/MacOS/$exe" ;;
  --logs) /usr/bin/open -n "$bundle"; /usr/bin/log stream --info --predicate 'process == "FaleMenosHUD"' ;;
  --telemetry) /usr/bin/open -n "$bundle"; /usr/bin/log stream --info --predicate 'subsystem == "com.github.fonsecajr.falemenos"' ;;
  --verify) /usr/bin/open -n "$bundle"; sleep 2; pgrep -x "$exe" ;;
  --replay) /usr/bin/open -n "$bundle" --args --replay "$2" --check "$3" ;;
  *) exit 2 ;;
esac
