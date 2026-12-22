#!/bin/zsh
# 讀取影片資訊（不下載）：probe.sh <網址> <瀏覽器|none> [count]
# count：只列清單裡有哪些影片（算支數）
# 輸出 yt-dlp 的 JSON，App 從裡面整理出可選的畫質
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

url="$1"
BROWSER="${2:-chrome}"
if [[ "$3" == "count" ]]; then
  mode=(--flat-playlist -J)
else
  mode=(--no-playlist --playlist-items 1 -j)
fi
command -v yt-dlp >/dev/null 2>&1 || exit 127

# Bilibili：拿掉 /zh-Hans/ 這類語言路徑
url=$(print -r -- "$url" | sed -E 's#bilibili\.com/[a-zA-Z]{2}(-[a-zA-Z]+)?/video/#bilibili.com/video/#')

if [[ "$BROWSER" != "none" ]]; then
  if out=$(yt-dlp "${mode[@]}" --no-warnings --cookies-from-browser "$BROWSER" "$url" 2>/dev/null) && [[ -n "$out" ]]; then
    print -r -- "$out"
    exit 0
  fi
fi
yt-dlp "${mode[@]}" --no-warnings "$url" 2>/dev/null
