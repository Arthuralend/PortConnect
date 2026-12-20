#!/usr/bin/env bash
# Packs build/PortConnect.app into build/PortConnect.dmg (drag-to-Applications layout).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="$REPO/build/PortConnect.app"
DMG="$REPO/build/PortConnect.dmg"
[[ -d "$APP" ]] || "$REPO/scripts/build_app.sh"

STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Как установить.txt" <<'TXT'
1. Перетащите PortConnect в папку Applications.
2. Первый запуск: правый клик по PortConnect → «Открыть» → «Открыть»
   (приложение не подписано сертификатом Apple Developer).
   Если macOS всё равно не пускает, выполните в Терминале:
     xattr -dr com.apple.quarantine /Applications/PortConnect.app
3. В приложении установите Rosetta 2 (если попросит) и скачайте Wine (Game Porting Toolkit).
4. Создайте бутылку и установите Steam во вкладке «Магазины».
TXT
rm -f "$DMG"
hdiutil create -volname "PortConnect" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
echo "DMG: $DMG"
