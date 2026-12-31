#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
compile() {
    local directory=$1
    shift
    mkdir -p "$directory"
    xcrun swiftc -swift-version 6 "$@" -parse-as-library -module-name PersonalAgentContracts \
        -emit-module -emit-module-path "$directory/PersonalAgentContracts.swiftmodule" \
        -emit-object Contracts/Tools/DotContracts.swift -o "$directory/DotContracts.o"
}
sources=(Adapters/Dot/DotsBridgeHTTPClient.swift DotOnly/DotSession.swift DotOnly/ProfileSync.swift)
compile "$out/host"
xcrun swiftc -swift-version 6 -parse-as-library -D DOT_FIXTURE -I "$out/host" "$out/host/DotContracts.o" \
    "${sources[@]}" Tests/DotOnly/Smoke.swift -o "$out/test"
python3 Tests/DotOnly/fixture.py "$out/test"

flags=(-sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios16.0 -O)
export SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
compile "$out/ios" "${flags[@]}"
app="$out/Payload/TutuDot.app"
mkdir -p "$app" build/dot-only
xcrun clang -isysroot "$SDKROOT" -target "arm64-apple-ios16.0" -std=c11 -O2 -c OrbitImport/Portrait.c -o "$out/portrait.o"
xcrun clang -isysroot "$SDKROOT" -target "arm64-apple-ios16.0" -std=c11 -O2 -c OrbitImport/Live.c -o "$out/live.o"
xcrun swiftc -swift-version 6 -parse-as-library "${flags[@]}" -D DOT_ONLY -import-objc-header OrbitImport/Portrait.h "$out/portrait.o" "$out/live.o" OrbitImport/OrbitPortrait.swift -D PERSONAL_AGENT_IOS26 \
    -I "$out/ios" "$out/ios/DotContracts.o" "${sources[@]}" DotOnly/DotApp.swift DotOnly/LocalAttachments.swift \
    App/Chat/{AvatarState,PlatformAppearance,TutuAvatar,TutuHeader}.swift \
    -o "$app/TutuDot"
python3 - "$app" <<'PY'
import pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
with (app/'Info.plist').open('wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='com.personalagent.tutudot', CFBundleName='TutuDot',
        CFBundleDisplayName='TUTU Dot', CFBundleExecutable='TutuDot', CFBundlePackageType='APPL',
        CFBundleVersion='7', CFBundleShortVersionString='1.6', NSCameraUsageDescription='仅在你选择相机时拍摄照片供本机预览。', CFBundleInfoDictionaryVersion='6.0',
        CFBundleSupportedPlatforms=['iPhoneOS'], UIDeviceFamily=[1,2], MinimumOSVersion='16.0',
        LSRequiresIPhoneOS=True, UILaunchScreen={}, UIApplicationSceneManifest={
        'UIApplicationSupportsMultipleScenes':False}, NSLocalNetworkUsageDescription='连接你配置的局域网 Dot 服务。'), f)
PY
plutil -lint "$app/Info.plist"
xcrun otool -L "$app/TutuDot" | tee "$out/deps"
xcrun lipo "$app/TutuDot" -verify_arch arm64
if grep -Ei 'libroot|substrate|ellekit|/var/jb|/private/preboot' "$out/deps" ||
    strings "$app/TutuDot" | grep -Ei 'agentd|agent-execd|/var/jb|roothide|rootless|FlashExecutor' > "$out/blocked"; then
    echo 'Unexpected privileged dependency'; exit 1
fi
if codesign -d "$app/TutuDot" 2>/dev/null; then codesign --remove-signature "$app/TutuDot"; fi
if codesign -d "$app/TutuDot" 2>/dev/null; then exit 1; fi
(cd "$out" && zip -qr TutuDot-1.6-iOS16-unsigned.ipa Payload)
unzip -t "$out/TutuDot-1.6-iOS16-unsigned.ipa"
cp "$out/TutuDot-1.6-iOS16-unsigned.ipa" build/dot-only/

python3 - "$out/TutuDot-1.6-iOS16-unsigned.ipa" <<'PY'
import hashlib, plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    prefix = "Payload/TutuDot.app/"
    assert sorted(i.filename for i in z.infolist() if not i.is_dir()) == [prefix+"Info.plist", prefix+"TutuDot"]
    info = plistlib.loads(z.read(prefix+"Info.plist"))
    assert info["NSCameraUsageDescription"] and info["MinimumOSVersion"] == "16.0"
    assert info["CFBundleShortVersionString"] == "1.6"
    assert b"--import-fixture" not in z.read(prefix+"TutuDot")
print("Generic IPA SHA256", hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())
PY
