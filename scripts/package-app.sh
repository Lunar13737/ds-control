#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
build_stamp="$(date -u +%Y%m%d%H%M%S)"
revision="$(git -C "$root" rev-parse --short HEAD)"
# Local editor settings and unrelated notes are not build inputs.
build_inputs=(Sources Drivers Vendor scripts ui assets locales browser-extension agent-skill docs/agent-setup.md VERSION Package.swift Package.resolved LICENSE THIRD_PARTY_NOTICES.md)
if ! git -C "$root" diff --quiet HEAD -- "${build_inputs[@]}" || [ -n "$(git -C "$root" ls-files --others --exclude-standard -- "${build_inputs[@]}")" ]; then revision="$revision-dirty"; fi
build_id="$build_stamp-$revision"
product_name="DS Control Wireless"
bundle_id="com.lunar13737.ds-control"
local_build=false
output=""
identity=""
identity_explicit=false
# Apple silicon only by default (CFG-REMIND, 2026-11-24): an x86_64 slice doubles the main binaries. --arch universal
# still builds both.
architectures="arm64"
with_ui=true
while [ "$#" -gt 0 ]; do
  case "$1" in
    --local) local_build=true; shift ;;
    --no-ui) with_ui=false; shift ;;
    --output|--identity|--arch)
      [ "$#" -ge 2 ] || { echo "缺少参数值：$1" >&2; exit 64; }
      case "$1" in
        --output) output="$2" ;;
        --identity) [[ "$2" != --* ]] || { echo "Missing signing identity." >&2; exit 64; }
                    identity="$2"; identity_explicit=true ;;
        --arch) architectures="$2" ;;
      esac
      shift 2 ;;
    *) echo "用法：$0 [--local] [--output 目录] [--identity 签名身份] [--arch arm64|universal] [--no-ui]" >&2; exit 64 ;;
  esac
done
case "$architectures" in universal|arm64) ;; *) echo "架构必须为 universal 或 arm64" >&2; exit 64;; esac
selection=()
if $local_build; then
  # A development build is a different TCC client. Never reuse the installed
  # bundle's identifier, an ad hoc signature, or the release directory.
  $with_ui || { echo "The local App requires the complete interface." >&2; exit 64; }
  product_name="DS Control"
  bundle_id="local.ds-control.unified"
  output="${output:-$root/dist/local-builds/$build_id}"
  selection+=(--local)
fi
if $identity_explicit; then selection+=("$identity"); fi
identity="$(bash "$root/scripts/select-signing-identity.sh" "${selection[@]+"${selection[@]}"}")"
output="${output:-$root/dist/builds/$build_id}"
if $local_build; then
  [[ ! -L "$output" && "$output/" != *.app/* ]] || { echo "Unsafe local output." >&2; exit 1; }
  mkdir -p "$output"
  destination="$(cd "$output" && pwd -P)"
  case "$destination/" in
    /Applications/*|"$HOME"/Applications/*|*.app/*) echo "Use a new local build folder outside Applications." >&2; exit 1 ;;
  esac
  for name in "DS Control.app" symbols SIGNING.txt; do
    [[ ! -e "$destination/$name" && ! -L "$destination/$name" ]] || { echo "Preserving $destination/$name. Choose a new output folder." >&2; exit 1; }
  done
  # Publish a complete .app only after signing and verification. On failure
  # remove only the unique staging directory created by this invocation.
  staging="$(mktemp -d "$destination/.staging.XXXXXXXX")"
  trap 'rm -rf "${staging:?}"' EXIT
  output="$staging"
fi
if $with_ui; then
  required_node="$(tr -d '\r\n' < "$root/ui/.nvmrc")"
  if ! command -v node >/dev/null 2>&1 || [ "$(node --version)" != "v$required_node" ] || ! command -v npm >/dev/null 2>&1; then
    echo "打包界面需要 Node ${required_node} 和 npm。请使用 nvm install ${required_node}；仅显式 --no-ui 可跳过界面。" >&2
    exit 1
  fi
  (
    cd "$root/ui"
    [[ ! -L dist ]] || { echo "Refusing linked UI output." >&2; exit 1; }
    if $local_build && [[ -x node_modules/.bin/vite ]]; then
      npm ls --depth=0 >/dev/null
    else
      npm ci --no-fund --no-audit
    fi
    npm run typecheck
    if $local_build; then npm test -- --maxWorkers=3 src/xbox/SetupPanel.test.tsx src/rules/words.test.ts; fi
    npm run build
    test -s dist/index.html && test -s dist/xbox.html
  )
  if $local_build; then
    # A skipped WKWebView round trip must not pass as a working dashboard.
    (cd "$root" && swift test -j 5 --filter XboxTests) >"$output/onboarding.log" 2>&1 || {
      tail -100 "$output/onboarding.log" >&2; exit 1;
    }
    grep -E 'Test Case .*testBundledDashboardActivation.* passed ' "$output/onboarding.log" || {
      echo "No verified WebKit activation test." >&2; exit 1;
    }
  fi
else
  # Remove stale build assets so a later copy cannot silently restore window entries.
  rm -rf "$root/ui/dist"
fi
version="$(tr -d '\r\n' < "$root/VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION 无效" >&2; exit 64; }
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
app="$output/DS Control.app"
[[ ! -e "$app" && ! -L "$app" ]] || { echo "输出中已有 DS Control.app；请使用新的输出目录" >&2; exit 1; }
# Compiler and package caches are shared by every build (incremental, and about 1 GB less per build); only the
# App, the installer image and its record stay in the build directory.
cache="$root/dist/cache"
mkdir -p "$cache"
export CLANG_MODULE_CACHE_PATH="$cache/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache/swift-cache"
cd "$root"
build_flags=(--disable-sandbox)
if [ "${DS_CONTROL_BUILD_SYSTEM:-default}" = native ]; then build_flags+=(--build-system native); fi
archs=(arm64)
if [ "$architectures" = universal ]; then archs+=(x86_64); fi
binaries=(); helpers=()
for arch in "${archs[@]}"; do
  scratch="$cache/build-$arch"
  swift build -c release --product ds-pad --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security"
  bin_dir="$(swift build -c release --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security" --show-bin-path)"
  swift build -c release --product ds-control-audiod --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security"
  binaries+=("$bin_dir/ds-pad"); helpers+=("$bin_dir/ds-control-audiod")
done
mkdir -p "$app/Contents/MacOS"
if [ "${#binaries[@]}" -gt 1 ]; then
  lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/DS Control"
else
  cp "${binaries[0]}" "$app/Contents/MacOS/DS Control"
fi
chmod 755 "$app/Contents/MacOS/DS Control"
# Bluetooth audio ships inside the App (one DMG): the root helper, registered with SMAppService on first launch,
# and the HAL plug-in it installs into /Library/Audio/Plug-Ins/HAL.
lipo -create "${helpers[@]}" -output "$app/Contents/MacOS/ds-control-audiod"
chmod 755 "$app/Contents/MacOS/ds-control-audiod"
mkdir -p "$app/Contents/Library/Audio" "$app/Contents/Library/LaunchDaemons"
# The plug-in's build number follows its own sources, not the App build: the helper reinstalls it (and restarts
# coreaudiod, which stalls every audio app for a minute or two) only when the plug-in really changed.
# Its version is its own too: raising the App's VERSION must not reinstall an unchanged plug-in. Raise this only
# with a change to the plug-in. It is always universal, whatever --arch says: an arm64 App over a universal one (or the
# reverse) must not count as a new plug-in (AUDIO-FREEZE, 2026-11-20).
plugin_version="0.1.0"
plugin_stamp="$( { cat "$root"/Drivers/BluetoothAudio/plugin/* "$root"/Drivers/BluetoothAudio/shared/*.c \
  "$root"/Drivers/BluetoothAudio/shared/include/* "$root/scripts/build-audio-plugin.sh"; echo "$plugin_version universal"; } \
  | shasum -a 256 | cut -c1-16)"
bash "$root/scripts/build-audio-plugin.sh" "$app/Contents/Library/Audio" "$plugin_version" "$plugin_stamp" universal
cat > "$app/Contents/Library/LaunchDaemons/com.lunar13737.ds-control.audio.plist" <<'DAEMON'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.lunar13737.ds-control.audio</string>
<key>BundleProgram</key><string>Contents/MacOS/ds-control-audiod</string>
<key>MachServices</key><dict><key>com.lunar13737.ds-control.audio</key><true/></dict>
<key>RunAtLoad</key><true/>
<key>AssociatedBundleIdentifiers</key><array><string>com.lunar13737.ds-control</string></array>
</dict></plist>
DAEMON
plutil -lint "$app/Contents/Library/LaunchDaemons/com.lunar13737.ds-control.audio.plist"
# TSK-VIMIUM: Chrome's native messaging host, next to the App binary (DS Control writes the host manifests that
# point here on launch), and the browser extension to load unpacked from Resources. browser-extension/README.md.
web_hosts=()
for arch in "${archs[@]}"; do
  scratch="$cache/build-$arch"
  swift build -c release --product ds-control-web-host --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security"
  web_hosts+=("$(swift build -c release --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security" --show-bin-path)/ds-control-web-host")
done
lipo -create "${web_hosts[@]}" -output "$app/Contents/MacOS/ds-control-web-host"
chmod 755 "$app/Contents/MacOS/ds-control-web-host"
# The USB voice coils' output (Sources/ds-control-coils): a bundle of its own, because macOS decides which app takes the
# AirPods by bundle identifier, and one that plays and records at once takes them from the phone.
coils_app="$app/Contents/Helpers/DS Control Coils.app"
mkdir -p "$coils_app/Contents/MacOS"
coil_hosts=()
for arch in "${archs[@]}"; do
  scratch="$cache/build-$arch"
  swift build -c release --product ds-control-coils --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security"
  coil_hosts+=("$(swift build -c release --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security" --show-bin-path)/ds-control-coils")
done
lipo -create "${coil_hosts[@]}" -output "$coils_app/Contents/MacOS/ds-control-coils"
chmod 755 "$coils_app/Contents/MacOS/ds-control-coils"
cat > "$coils_app/Contents/Info.plist" <<COILS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.lunar13737.ds-control.coils</string>
<key>CFBundleName</key><string>DS Control Coils</string>
<key>CFBundleExecutable</key><string>ds-control-coils</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build_stamp</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
COILS
plutil -lint "$coils_app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
rm -rf "$app/Contents/Resources/browser-extension"
rsync -a --exclude tests "$root/browser-extension/" "$app/Contents/Resources/browser-extension/"
# AC-CLI: `dsctl`, the Agents' command line, next to the App binary (the Skill names it by absolute path), and the
# Skill's template, which the App fills in and copies into this Mac's Agents on launch.
dsctls=()
for arch in "${archs[@]}"; do
  scratch="$cache/build-$arch"
  swift build -c release --product dsctl --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security"
  dsctls+=("$(swift build -c release --arch "$arch" --disable-sandbox "${build_flags[@]}" --scratch-path "$scratch" --cache-path "$cache/spm-cache" --config-path "$cache/spm-config" --security-path "$cache/spm-security" --show-bin-path)/dsctl")
done
lipo -create "${dsctls[@]}" -output "$app/Contents/MacOS/dsctl"
chmod 755 "$app/Contents/MacOS/dsctl"
rm -rf "$app/Contents/Resources/agent-skill"
rsync -a "$root/agent-skill/" "$app/Contents/Resources/agent-skill/"
# The setup guide the first-run guide hands to the user's own Agent.
cp "$root/docs/agent-setup.md" "$app/Contents/Resources/agent-setup.md"
# AC-COVER B1 (supplement §四 1): what this package's Agent tool can do goes into Info.plist; a package that would take
# away what the installed App has stops here (scripts/check-tool-capabilities.sh; DS_ALLOW_TOOL_LOSS=1 to go on).
tool_capabilities=$("$root/scripts/check-tool-capabilities.sh" "$app" "${DS_INSTALLED_APP:-/Applications/DS Control.app}")
tool_capabilities_plist=""
while IFS= read -r capability; do
  if [ -n "$capability" ]; then tool_capabilities_plist+="<string>$capability</string>"; fi
done <<< "$tool_capabilities"
mkdir -p "$app/Contents/Resources"
cp "$root/assets/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
# TASTE-903: the menu bar template image (scripts/generate-app-icon.swift; AppMenu.statusImage), 18 pt with @2x.
cp "$root/assets/MenuBarIcon.png" "$root/assets/MenuBarIcon@2x.png" "$app/Contents/Resources/"
# TSK-REMIND: the reminder clips (made offline by scripts/generate-reminder-voices.py; Kokoro-82M, Apache-2.0).
ditto "$root/assets/reminders" "$app/Contents/Resources/reminders"
# UNIFY: the dictionary the app reads its text from (Sources/ds-pad/Localization.swift); the page bundles its own copy.
rm -rf "$app/Contents/Resources/locales"
mkdir -p "$app/Contents/Resources/locales"
cp "$root"/locales/*.json "$app/Contents/Resources/locales/"
# XboxDesk is linked into ds-pad. Its native overlay dictionaries live in
# Bundle.main next to the UI directory. No additional .app or executable.
cp "$root"/Sources/XboxDesk/{Assistant,HUD,Overlays}.json "$app/Contents/Resources/"
rm -rf "$app/Contents/Resources/input-icons"   # KEY-ICONS: a second copy, for the hint bars the App drew itself
# The license texts that go with every copy, with or without the interface (scripts/check-package-licenses.mjs checks them).
cp "$root/LICENSE" "$app/Contents/Resources/DS-Control-MIT.txt"
cp "$root/Vendor/opus/COPYING" "$app/Contents/Resources/Opus-COPYING.txt"
cp "$root/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
if $with_ui; then
  ditto "$root/ui/dist" "$app/Contents/Resources/ui"
  cp "$root/ui/LICENSE" "$app/Contents/Resources/UI-LICENSE.txt"
  # Preserve installed package notices, including scoped and transitive packages.
  mkdir -p "$app/Contents/Resources/licenses"
  while IFS= read -r -d '' notice; do
    relative="${notice#"$root/ui/node_modules/"}"
    mkdir -p "$app/Contents/Resources/licenses/$(dirname "$relative")"
    cp "$notice" "$app/Contents/Resources/licenses/$relative"
  done < <(find "$root/ui/node_modules" -type f \( -iname 'license*' -o -iname 'notice*' -o -iname 'copying*' \) -print0)
  node "$root/scripts/check-package-licenses.mjs" mac "$app/Contents/Resources"
else
  rm -rf "$app/Contents/Resources/ui"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>DSControlLocalBuild</key><$local_build/>
<key>CFBundleName</key><string>$product_name</string>
<key>CFBundleDisplayName</key><string>$product_name</string>
<key>CFBundleExecutable</key><string>DS Control</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build_stamp</string>
<key>DSControlBuild</key><string>$version / $build_id</string>
<key>DSControlToolCapabilities</key><array>$tool_capabilities_plist</array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSBonjourServices</key><array><string>_ds-control._tcp</string></array>
</dict></plist>
PLIST
swift "$root/scripts/package-localizations.swift" "$app/Contents"
plutil -lint "$app/Contents/Info.plist" "$app/Contents/Resources/"*.lproj/InfoPlist.strings
# Local symbols (Swift's thunks, outlined copies, metadata accessors) are about 40% of each executable and nothing reads
# them at run time (CFG-REMIND, 2026-11-24). Keep the unstripped executables beside the build to symbolicate crash
# reports (`atos -o symbols/<name>`), then ship them stripped of local symbols.
mkdir -p "$output/symbols"
for executable in "DS Control" ds-control-audiod ds-control-web-host dsctl; do
  cp "$app/Contents/MacOS/$executable" "$output/symbols/$executable"
  strip -x "$app/Contents/MacOS/$executable"
done
cp "$coils_app/Contents/MacOS/ds-control-coils" "$output/symbols/ds-control-coils"
strip -x "$coils_app/Contents/MacOS/ds-control-coils"
# Nothing in the App may name this computer's folders: the path has the user's name in it.
if leaks="$(LC_ALL=C grep -rlaF -e "$root/" -e "$HOME/" "$app/Contents")"; then
  echo "these files have a path of this computer in them:" >&2; echo "$leaks" >&2; exit 1
fi
sign_flags=(--force --sign "$identity" --timestamp=none)
if [ "$identity" != - ]; then
  cat > "$output/audio-entitlements.plist" <<'ENTITLEMENTS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
ENTITLEMENTS
  sign_flags+=(--options runtime --entitlements "$output/audio-entitlements.plist")
fi
# Inside out: the plug-in and the helper (its own identifier, which the App pins) before the App.
codesign --force --sign "$identity" --timestamp=none "$app/Contents/Library/Audio/DSControlAudio.driver"
helper_flags=(--force --sign "$identity" --timestamp=none --identifier com.lunar13737.ds-control.audiod)
if [ "$identity" != - ]; then helper_flags+=(--options runtime); fi
codesign "${helper_flags[@]}" "$app/Contents/MacOS/ds-control-audiod"
web_host_flags=(--force --sign "$identity" --timestamp=none --identifier com.lunar13737.ds-control.web-host)   # TSK-VIMIUM
if [ "$identity" != - ]; then web_host_flags+=(--options runtime); fi
codesign "${web_host_flags[@]}" "$app/Contents/MacOS/ds-control-web-host"
dsctl_flags=(--force --sign "$identity" --timestamp=none --identifier com.lunar13737.ds-control.dsctl)   # AC-CLI
if [ "$identity" != - ]; then dsctl_flags+=(--options runtime); fi
codesign "${dsctl_flags[@]}" "$app/Contents/MacOS/dsctl"
coils_flags=(--force --sign "$identity" --timestamp=none)
if [ "$identity" != - ]; then coils_flags+=(--options runtime); fi
codesign "${coils_flags[@]}" "$coils_app"
codesign "${sign_flags[@]}" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
# Maintainer 2026-11-23: DS Control never depends on an Apple signing certificate. A signed build must carry only
# its own self-signed certificate, pinned by hash in the designated requirement.
if [ "$identity" != - ]; then
  for signed in "$app" "$app/Contents/MacOS/ds-control-audiod" "$app/Contents/Library/Audio/DSControlAudio.driver"; do
    if codesign -dvv "$signed" 2>&1 | grep -q '^Authority=.*Apple'; then
      echo "签名链里有苹果证书：$signed；DS Control 只用自己的自签名证书（见 docs/INSTALL.md）" >&2; exit 1
    fi
    codesign -d -r- "$signed" 2>&1 | grep -q 'certificate leaf = H"' || {
      echo "designated requirement 没有按证书哈希固定：$signed" >&2; exit 1; }
  done
fi
lipo -info "$app/Contents/MacOS/DS Control" "$app/Contents/MacOS/ds-control-audiod"
if $local_build; then
  # Same designated requirement across rebuilds, regardless of changes in
  # code or resources. Actual permission grants are tested by the running App.
  bash "$root/scripts/test-local-package.sh" "$app" "$identity" "$architectures" > "$output/SIGNING.txt"
  cat "$output/SIGNING.txt"
  mv -n "$output/symbols" "$output/SIGNING.txt" "$destination/"
  mv -n "$app" "$destination/"
  [[ ! -e "$app" ]] || { echo "Destination changed during build. No App replaced." >&2; exit 1; }
  printf 'App: %s/DS Control.app\n' "$destination"
  exit 0
fi
# The window of the DMG: the App, the Applications folder, and a picture that says to drag one onto the other.
# DS_Store is that window as Finder saved it (scripts/dmg-window.sh); it finds the
# picture by the volume's name, so the name stays the same for every version.
volume="DS Control"
stage="$(mktemp -d "$output/install.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/DS Control.app"
ln -s /Applications "$stage/Applications"
mkdir "$stage/.background"
cp "$root/assets/dmg/background.tiff" "$stage/.background/background.tiff"
cp "$root/assets/dmg/DS_Store" "$stage/.DS_Store"
package="$output/DS-Control-Wireless-$version.dmg"
if command -v hdiutil >/dev/null 2>&1 && hdiutil create -volname "$volume" -srcfolder "$stage" -format UDZO -ov "$package"; then
  :
elif command -v diskutil >/dev/null 2>&1 && diskutil image create from --format UDZO --volumeName "$volume" "$stage" "$package"; then
  echo "已通过系统新版 diskutil 镜像接口生成 DMG。"
else
  echo "系统镜像接口不可用（原因见上方），改为 ZIP；解压后把 DS Control 拖进「应用程序」。"
  rm -f "$package"
  package="$output/DS-Control-Wireless-$version.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$package"
fi
# Publish one unambiguous entry only after both bundle validation and packaging succeed.
release="$root/dist/releases/$build_id"
mkdir -p "$release"
cp "$package" "$release/$(basename "$package")"
shasum -a 256 "$package" | awk '{print $1}' > "$release/SHA256.txt"
cat > "$release/BUILD.txt" <<BUILD
$product_name $version
构建：$build_id
架构：$architectures
请安装本目录中的 $(basename "$package")；其他 dist 子目录是历史构建。
打开 DMG，把 DS Control 拖进「应用程序」。
BUILD
if [ -e "$root/dist/latest" ] && [ ! -L "$root/dist/latest" ]; then
  echo "dist/latest 必须是最新版链接；保留现有目录，未改写入口。" >&2; exit 1
fi
ln -s "releases/$build_id" "$root/dist/.latest-$build_id"
mv -fh "$root/dist/.latest-$build_id" "$root/dist/latest"
rm -f "$output/audio-entitlements.plist"
# Older build directories are history: the newest few stay for direct installs; every DMG stays in dist/releases.
keep_builds="${DS_CONTROL_KEEP_BUILDS:-3}"
if [ -d "$root/dist/builds" ]; then
  ls -1t "$root/dist/builds" | tail -n +"$((keep_builds + 1))" | while read -r old; do rm -rf "${root:?}/dist/builds/${old:?}"; done
fi
echo "唯一推荐安装包：$root/dist/latest/$(basename "$package")"
ls -lh "$package" "$app/Contents/MacOS/DS Control"
