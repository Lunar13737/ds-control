#!/bin/bash
# Local trial only. No signing identity, installers, drivers, launch agents or original app required.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd -P)"
out="$(dirname "$root")/artifacts"
dest="$out/Xbox Desk.app"
id=local.ds-control.xbox-desk

[[ ! -L "$out" && ! -L "$dest" ]] || { echo "Refusing linked build destination." >&2; exit 1; }
mkdir -p "$out"
if [[ -e "$dest" ]]; then
    [[ -f "$dest/Contents/Resources/.xbox-local" &&
       "$(cat "$dest/Contents/Resources/.xbox-local")" == "$id" &&
       "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == "$id" ]] ||
        { echo "Preserving unrecognized app at $dest." >&2; exit 1; }
fi

# Prefer a pinned, project-local toolchain when present. Never change the user's npm configuration.
if [[ -x "$out/toolchain/node_modules/.bin/node" ]]; then
    export PATH="$out/toolchain/node_modules/.bin:$PATH"
fi
(
    cd ui
    if [[ ! -x node_modules/.bin/vite ]]; then npm ci --no-audit --no-fund; fi
    [[ ! -L dist-xbox ]] || { echo "Refusing linked UI output." >&2; exit 1; }
    node_modules/.bin/vite build --config vite.xbox.config.ts
    test -s dist-xbox/xbox.html
)
swift build -c debug --product XboxDesk
swift build -c debug --product dsctl
bin="$(swift build -c debug --show-bin-path)"

work="$(mktemp -d "$out/.xbox-build.XXXXXX")"
trap 'if [[ ! -e "$work/previous.app" ]]; then rm -rf "$work"; fi' EXIT
app="$work/Xbox Desk.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"/{en,zh-Hans}.lproj
install -m 755 "$bin/XboxDesk" "$app/Contents/MacOS/XboxDesk"
cp -R ui/dist-xbox "$resources/ui"
cp LICENSE THIRD_PARTY_NOTICES.md "$resources/"
for resource in Sources/XboxDesk/*.json; do
    if [[ -f "$resource" ]]; then cp "$resource" "$resources/"; fi
done
printf '%s\n' "$id" > "$resources/.xbox-local"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Xbox Desk</string>
<key>CFBundleDisplayName</key><string>Xbox Desk</string>
<key>CFBundleExecutable</key><string>XboxDesk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSMultipleInstancesProhibited</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Use the current microphone for dictation and your selected input for local voice memos.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Transcribe dictation on this Mac while you use the View button.</string>
</dict></plist>
PLIST
cat > "$resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "Use the current microphone for dictation and your selected input for local voice memos.";
"NSSpeechRecognitionUsageDescription" = "Transcribe dictation on this Mac while you use the View button.";
STRINGS
cat > "$resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "听写使用当前麦克风，随手记通过你选择的麦克风在本机录音。";
"NSSpeechRecognitionUsageDescription" = "使用 View 键听写时，在这台 Mac 上将语音转成文字。";
STRINGS
plutil -lint "$app/Contents/Info.plist" "$resources"/*.lproj/InfoPlist.strings
swift scripts/xbox/Icon.swift "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$resources/AppIcon.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"

# A failed build leaves the existing trial intact. Roll back a failed final rename.
if [[ -e "$dest" ]]; then mv "$dest" "$work/previous.app"; fi
if ! mv "$app" "$dest"; then
    if [[ -d "$work/previous.app" && ! -e "$dest" ]]; then mv "$work/previous.app" "$dest"; fi
    exit 1
fi
if [[ -d "$work/previous.app" ]]; then rm -rf "$work/previous.app"; fi
printf 'App: %s\nCLI: %s/dsctl --controller xbox\n' "$dest" "$bin"
