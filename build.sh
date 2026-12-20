#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${APP:-星芽.app}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>星芽</string>
<key>CFBundleDisplayName</key><string>星芽</string>
<key>CFBundleIdentifier</key><string>local.xingya.astra.bionic</string>
<key>CFBundleExecutable</key><string>XingyaLive</string>
<key>CFBundleIconFile</key><string>Star</string>
<key>CFBundleVersion</key><string>441</string>
<key>CFBundleShortVersionString</key><string>4.4.1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>在你开启听写或连续对话时，在本机识别中英文语音。连续对话会把识别出的对话文字发给语言模型。原始录音不保存。</string>
<key>NSCameraUsageDescription</key><string>在开启视觉、面对面或跟我学时，在本机识别人脸方位、手势和双臂动作。画面不保存、不外传。</string>
<key>NSAppleEventsUsageDescription</key><string>用于执行你明确发给星芽的 Mac 自动化任务。</string>
</dict></plist>
PLIST
res="$app/Contents/Resources"
mkdir -p "$res"/{Atlas,Osteology/Extras,HumanAtlas,Learning} QA/releaseBuild
cp Learning/{verified-v1,crown-v1,experience-v1}.json "$res/Learning/"
mkdir -p "$res/StarWriting"
cp StarWriting/{medians.xy,NOTICE.md,COPYING,convert.py} "$res/StarWriting/"
ditto StarWriting/APL "$res/StarWriting/APL"
cp HumanAtlas/{NOTICE.md,CC-BY-4.0.txt,HCP-Open-Access-Terms-2013.pdf,atlas.json} "$res/HumanAtlas/"
cp Star.icns Galaxy.png CircuitGhost-LICENSE.txt Skin/{Surface.png,Xingya.skin} FlyWire/{FAFB783.bin,FAFB783.json,NOTICE.txt} "$res"
cp Atlas/*.json Atlas/SOURCES.md "$res/Atlas/"
cp Osteology/{bones.mesh,meshes.json,sources.json,LICENSE-meshes.txt,README.md} "$res/Osteology/"
cp Osteology/Extras/{bones.mesh,meshes.json,sacrum.mesh,sacrum.json,*.md} "$res/Osteology/Extras/"
# Source archive can re-use the self-contained voice resources of its sibling app.
source="${RESOURCE_DIR:-../星芽.app/Contents/Resources}"
voice="${VOICE_DIR:-../Voice}"
asr="${ASR_DIR:-ASR}"
if [ ! -s "$voice/voices-v1.0.bin" ]; then voice="$source/Voice"; fi
if [ ! -d "$asr/lib" ]; then asr="$source/ASR"; fi
if [ ! -f "$voice/voices-v1.0.bin" ] || [ ! -d "$asr/lib" ]; then
    echo "Missing local speech resources. Set RESOURCE_DIR to the supplied 星芽.app/Contents/Resources." >&2
    exit 4
fi
if [ ! -s "$res/Voice/voices-v1.0.bin" ]; then ditto "$voice" "$res/Voice"; fi
if [ ! -d "$res/ASR/lib" ]; then ditto "$asr" "$res/ASR"; fi
cp Voice/speak.py Voice/viseme_map.py Voice/voice_chunks.py "$res/Voice/"
ditto Voice/Cache "$res/Voice/Cache"
# Same model plus an exposed internal duration output, no extra inference pass.
if [ -s Voice/kokoro-duration.onnx ]; then
    cp Voice/kokoro-duration.onnx "$res/Voice/kokoro-v1.0.int8.onnx"
fi
cp ASR/listen.py "$res/ASR/"
test -s "$res/Voice/voices-v1.0.bin"
test -d "$res/ASR/lib"
test -f "$res/Voice/kokoro-v1.0.int8.onnx"
test -s "$res/ASR/fast/tokens.txt"
test -s "$res/ASR/final/tokens.txt"
# An independent, sandboxed CPU-only short-dialogue worker. Reuse the
# distribution's signed helper when rebuilding the archived Swift sources.
language="${LANGUAGE_CONTENTS:-QA/localLanguage/LanguageKit/Contents}"
if [ ! -s "$language/Resources/LocalLanguage/Qwen3-0.6B-Q4_0.gguf" ] || [ ! -x "$language/MacOS/XingyaLanguage" ]; then
    language="$(dirname "$source")"
fi
model="$language/Resources/LocalLanguage/Qwen3-0.6B-Q4_0.gguf"
if [ ! -s "$model" ] || [ ! -x "$language/MacOS/XingyaLanguage" ]; then
    echo "Offline dialogue kit missing. Set RESOURCE_DIR to the supplied app's Contents/Resources." >&2
    exit 5
fi
if [ "$(shasum -a 256 "$model" | cut -d ' ' -f 1)" != da2572f16c06133561ce56accaa822216f2391ef4d37fba427801cd6736417d4 ]; then
    echo "Unexpected offline language model digest." >&2
    exit 6
fi
ditto "$language/Resources/LocalLanguage" "$res/LocalLanguage"
cp "$language/MacOS/XingyaLanguage" "$app/Contents/MacOS/XingyaLanguage"
codesign --force --sign - "$app/Contents/MacOS/XingyaLanguage"
if [ "${PREPARE_ONLY:-0}" = 1 ]; then exit 0; fi
clang++ -std=c++17 -O3 -Wall -c FlyWire/FlyModel.cpp -o QA/releaseBuild/fly.o
clang++ -std=c++17 -O3 -Wall -c Cortex/RegionalBrain.cpp -o QA/releaseBuild/brain.o
clang++ -std=c++17 -O3 -Wall -c Cortex/RewardTransfer.cpp -o QA/releaseBuild/transfer.o
clang++ -std=c++17 -O3 -Wall -c Cortex/RewardSynapses.cpp -o QA/releaseBuild/reward.o
clang++ -std=c++17 -O3 -Wall -c Cortex/Anticipation.cpp -o QA/releaseBuild/anticipation.o
clang++ -std=c++17 -O3 -Wall -c Cortex/TrainedIntent.cpp -o QA/releaseBuild/trained.o
swiftc -O -whole-module-optimization -DPATH_COMPILER -import-objc-header BrainBridge.h *.swift -Xlinker QA/releaseBuild/fly.o -Xlinker QA/releaseBuild/brain.o -Xlinker QA/releaseBuild/reward.o -Xlinker QA/releaseBuild/transfer.o -Xlinker QA/releaseBuild/trained.o -Xlinker QA/releaseBuild/anticipation.o -lc++ -o "$app/Contents/MacOS/XingyaLive"
swiftc -O -whole-module-optimization -DTRACE_SENDER -DPATH_COMPILER HandFormula.swift Motion.swift MotionRelay.swift StarRequest.swift Relay/main.swift -o "$app/Contents/MacOS/XingyaCue"
codesign --force --sign - "$app/Contents/MacOS/XingyaCue"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
plutil -lint "$app/Contents/Info.plist"
