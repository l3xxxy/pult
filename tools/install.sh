#!/bin/sh
# Собирает Пульт и ставит на iPhone: tools/install.sh
# Запускать в терминале на самом Mac: по SSH macOS не даёт ключ подписи.
set -eu
cd "$(dirname "$0")/.."
if [ -n "${SSH_CONNECTION:-}" ] && [ -z "${PULT_FORCE:-}" ]; then
  echo "Это вход по SSH. Откройте терминал на самом Mac и запустите там." >&2
  exit 1
fi
list=$(mktemp)
trap 'rm -f "$list"' EXIT
team=${PULT_TEAM:-$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | sed -nE 's/.*teamID = "?([A-Z0-9]+)"?;.*/\1/p' | head -1)}
[ -n "$team" ] || { echo "Войдите в Apple ID: Xcode, Settings, Accounts." >&2; exit 1; }
xcrun devicectl list devices --json-output "$list" >/dev/null
phone=$(plutil -convert json -o - "$list" | python3 -c '
import json, sys
for d in json.load(sys.stdin)["result"]["devices"]:
    h = d["hardwareProperties"]
    if h.get("reality") == "physical" and h.get("platform") == "iOS":
        print(h["udid"]); break')
[ -n "$phone" ] || { echo "iPhone не найден. Подключите его кабелем и разблокируйте." >&2; exit 1; }

tools/speech.sh
echo "Собираю, это может занять несколько минут…"
mkdir -p build
# Metal исключён: терминал рисует без него, а отдельный компонент Xcode не нужен
xcodebuild -project Pult.xcodeproj -scheme Pult -configuration Release -destination "id=$phone" \
  -derivedDataPath build/device -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" \
  'EXCLUDED_SOURCE_FILE_NAMES=*.metal' build > build/device.log 2>&1 || {
  grep -E "error:|errSec" build/device.log | cut -c1-300 | sort -u | head -5 >&2
  echo "Не собралось. Подробности в build/device.log" >&2
  exit 1
}
xcrun devicectl device install app --device "$phone" build/device/Build/Products/Release-iphoneos/Pult.app >/dev/null
echo "Готово: новая версия на телефоне."
