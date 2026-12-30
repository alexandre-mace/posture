#!/bin/zsh
# Assemble Posture.app signée en local (ad hoc).
# --install la copie dans /Applications et la relance.
set -e
cd -- "${0:A:h}"
APP="build/Posture.app"
CONTENTS="$APP/Contents"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
swift build -c release --product Posture
cp .build/release/Posture "$CONTENTS/MacOS/Posture"
rm -rf build/AppIcon.iconset
swift Tools/make-icon.swift build/AppIcon.iconset
iconutil -c icns -o "$CONTENTS/Resources/AppIcon.icns" build/AppIcon.iconset

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Posture</string>
<key>CFBundleDisplayName</key><string>Posture</string>
<key>CFBundleIdentifier</key><string>local.posture</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>Posture</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
<key>NSCameraUsageDescription</key><string>Posture regarde ta position devant l'écran quelques secondes par minute. Aucune image n'est gardée.</string>
<key>NSMotionUsageDescription</key><string>Posture lit l'inclinaison de ta tête avec les AirPods, si tu choisis ce mode. Rien n'est gardé.</string>
<key>LSMinimumSystemVersion</key><string>14.4</string>
</dict></plist>
PLIST

# Exigence fixée sur l'identifiant : l'accès caméra survit aux recompilations.
codesign --force --sign - --identifier local.posture -r='designated => identifier "local.posture"' "$APP"
echo "$APP prête"

if [[ "$1" == "--install" ]]; then
  pkill -x Posture && sleep 1 || true
  rm -rf /Applications/Posture.app
  cp -R "$APP" /Applications/
  open /Applications/Posture.app
  echo "Installée dans /Applications et lancée"
fi
