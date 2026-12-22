#!/bin/zsh
# 影片下載器：在這台 Mac 上編譯並安裝
#   ./install.sh            安裝或更新
#   ./install.sh uninstall  移除
set -e
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "${0:A:h}"

APP_NAME="影片下載器"
BUNDLE_ID="com.curtko.videodownloader"
if [[ -w /Applications ]]; then DEST="/Applications"; else DEST="$HOME/Applications"; fi

quit_app() {
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  sleep 0.5
}

if [[ "$1" == "uninstall" ]]; then
  quit_app
  for d in /Applications "$HOME/Applications"; do
    [[ -d "$d/$APP_NAME.app" ]] && rm -rf "$d/$APP_NAME.app" && echo "🗑  已移除 $d/$APP_NAME.app"
  done
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  echo "✅ 移除完成（yt-dlp 和 ffmpeg 沒有動，不需要的話可以執行 brew uninstall yt-dlp ffmpeg）"
  exit 0
fi

echo "========================================"
echo "  安裝 $APP_NAME.app"
echo "========================================"

# 1. 編譯工具
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "❌ 這台 Mac 還沒有 Xcode 命令列工具，正在開啟安裝視窗…"
  echo "   裝好之後，再執行一次 ./install.sh"
  xcode-select --install || true
  exit 1
fi

# 2. yt-dlp / ffmpeg
for tool in yt-dlp ffmpeg; do
  if ! command -v $tool >/dev/null 2>&1; then
    if command -v brew >/dev/null 2>&1; then
      echo "📦 安裝 $tool…"
      brew install $tool
    else
      echo "⚠️  找不到 $tool 和 Homebrew。App 還是會裝好，但下載前要先安裝：brew install yt-dlp ffmpeg"
    fi
  fi
done

# 3. 組合 App
BUILD=$(mktemp -d)
APP="$BUILD/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/download.sh Resources/probe.sh Resources/AppIcon.icns "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/download.sh" "$APP/Contents/Resources/probe.sh"

echo "🔨 編譯中（大約 30 秒）…"
xcrun swiftc -O -parse-as-library -swift-version 5 \
  -o "$APP/Contents/MacOS/VideoDownloader" Sources/App.swift

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

# 4. 安裝
mkdir -p "$DEST"
quit_app
rm -rf "$DEST/$APP_NAME.app"
mv "$APP" "$DEST/"
rm -rf "$BUILD"

# 更新圖示快取
touch "$DEST/$APP_NAME.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$APP_NAME.app" >/dev/null 2>&1 || true
# 清掉這個帳號的 Dock／圖示快取，換圖示後 Dock 才會更新（不需要密碼）
CDIR=$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null)
[[ -n "$CDIR" ]] && rm -rf "$CDIR/com.apple.dock.iconcache" "$CDIR/com.apple.iconservices" 2>/dev/null
killall Dock >/dev/null 2>&1 || true

echo ""
echo "✅ 安裝完成：$DEST/$APP_NAME.app"
echo "   可以在 Launchpad 或 Spotlight 搜尋「$APP_NAME」打開。"
open "$DEST/$APP_NAME.app"
