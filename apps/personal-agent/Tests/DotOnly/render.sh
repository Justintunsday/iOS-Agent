#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
shots="$PWD/build/dot-render"
mkdir -p "$shots"
unzip -q build/dot-only/TutuDot-1.6-iOS16-unsigned.ipa -d "$out"
app="$out/Payload/TutuDot.app"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
export SDKROOT=$(xcrun --sdk iphonesimulator --show-sdk-path)
flags=(-swift-version 6 -parse-as-library -sdk "$SDKROOT" -target "$(uname -m)-apple-ios16.0-simulator" -O)
xcrun swiftc "${flags[@]}" -module-name PersonalAgentContracts -emit-module \
  -emit-module-path "$out/PersonalAgentContracts.swiftmodule" -emit-object Contracts/Tools/DotContracts.swift -o "$out/contracts.o"
xcrun clang -isysroot "$SDKROOT" -target "$(uname -m)-apple-ios16.0-simulator" -std=c11 -O2 -c OrbitImport/Portrait.c -o "$out/portrait.o"
xcrun clang -isysroot "$SDKROOT" -target "$(uname -m)-apple-ios16.0-simulator" -std=c11 -O2 -c OrbitImport/Live.c -o "$out/live.o"
xcrun swiftc "${flags[@]}" -D DOT_ONLY -D DOT_FIXTURE -import-objc-header OrbitImport/Portrait.h "$out/portrait.o" "$out/live.o" OrbitImport/OrbitPortrait.swift -D PERSONAL_AGENT_IOS26 -I "$out" "$out/contracts.o" \
  Adapters/Dot/DotsBridgeHTTPClient.swift DotOnly/{DotSession,ProfileSync,DotApp,LocalAttachments}.swift \
  App/Chat/{AvatarState,PlatformAppearance,TutuAvatar,TutuHeader}.swift -o "$app/TutuDot"
python3 OrbitImport/test_orbit.py --fixture "$app/TutuLocalPortrait.tutumesh"
codesign --force --sign - "$app"
unset SDKROOT
xcrun simctl list devices available -j > "$out/devices.json"
device=$(python3 - "$out/devices.json" <<'PY'
import json,sys
print(max((runtime,d['udid']) for runtime,devices in json.load(open(sys.argv[1]))['devices'].items()
          if 'iOS-26-' in runtime for d in devices if d['name']=='iPhone 17')[1])
PY
)
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
xcrun simctl ui "$device" appearance light
container=$(xcrun simctl get_app_container "$device" com.personalagent.tutudot data)
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
python3 OrbitImport/test_orbit.py --fixture "$container/Documents/probe.tutumesh"
python3 -m venv "$out/venv"
"$out/venv/bin/pip" install -q "Pillow<14"
wait_for_home() {
  for attempt in {1..30}; do
    sleep 3
    xcrun simctl io "$device" screenshot "$out/probe.png"
    if "$out/venv/bin/python" Tests/DotOnly/verify_frames.py "$out" --probe; then
      return
    fi
  done
  cp "$out/probe.png" "$shots/failed.png"
  echo "Home screen never rendered"
  return 1
}
xcrun simctl launch "$device" com.personalagent.tutudot --empty-account --import-fixture
wait_for_home
for n in 1 2 3 4 5; do
  xcrun simctl io "$device" screenshot "$shots/live$n.png"
  sleep 0.35
done
export docs="$container/Documents"
touch "$docs/freeze"
for n in {1..60}; do
  if [ -f "$docs/frozen" ]; then break; fi
  sleep 1
done
sleep 3
for n in 1 2; do
  xcrun simctl io "$device" screenshot "$shots/static$n.png"
  sleep 0.7
done

export device shots
cat > "$out/chat" <<'SH'
#!/bin/bash
set -eu
echo "$1" > "$docs/tmp-endpoint"
mv "$docs/tmp-endpoint" "$docs/endpoint"
for n in {1..110}; do
  if [ -f "$docs/replied" ]; then break; fi
  sleep 1
done
sleep 5
xcrun simctl io "$device" screenshot "$shots/chat.png"
xcrun simctl ui "$device" appearance dark
sleep 6
xcrun simctl io "$device" screenshot "$shots/dark.png"
test -f "$docs/replied"
wait_for_signal() {
  for n in {1..45}; do
    if [ -f "$docs/$1" ]; then return 0; fi
    sleep 1
  done
  return 1
}
xcrun simctl ui "$device" appearance light
touch "$docs/show-menu"
wait_for_signal menu-ready
sleep 5
xcrun simctl io "$device" screenshot "$shots/import-menu.png"
touch "$docs/show-preview"
wait_for_signal preview-ready
sleep 4
xcrun simctl io "$device" screenshot "$shots/local-preview.png"
touch "$docs/remove-preview"
wait_for_signal removed
SH
chmod +x "$out/chat"
python3 Tests/DotOnly/fixture.py "$out/chat" simulator
"$out/venv/bin/python" Tests/DotOnly/verify_frames.py "$shots" --chat
test -f "$docs/frozen"
"$out/venv/bin/python" Tests/DotOnly/verify_frames.py "$shots"

"$out/venv/bin/python" - "$shots" <<'PY'
from PIL import Image, ImageChops
from pathlib import Path
import sys
root = Path(sys.argv[1])
menu, preview = [Image.open(root/name).convert("RGB").resize((402,874)) for name in ("import-menu.png","local-preview.png")]
# Compare the lower left of the simulator, away from transcript, keyboard and home indicator.
box = (10,569,225,776)
delta = ImageChops.difference(menu,preview).crop(box)
changed = sum(max(p)>45 for p in delta.getdata())
print("Menu/preview changed pixels", changed)
assert changed > 200
for label,im in (("menu",menu),("preview",preview)):
    ink = sum(max(p)<140 for p in im.crop(box).getdata())
    print(label,"visible ink",ink)
    assert ink > 100
PY
