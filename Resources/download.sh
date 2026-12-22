#!/bin/zsh
# 影片下載器 App 的下載核心：download.sh <網址> <儲存資料夾> <瀏覽器|none> <畫質>
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PYTHONUNBUFFERED=1
setopt pipefail

url="$1"
SAVE_DIR="$2"
BROWSER="${3:-chrome}"
PLMODE="${5:-single}"     # single：只下載這一支｜playlist：整個清單｜first：清單第一支
case "$PLMODE" in
  playlist) pl_args=(--yes-playlist) ;;
  first)    pl_args=(--yes-playlist --playlist-items 1) ;;
  *)        pl_args=(--no-playlist) ;;
esac
QUALITY="${4:-original}"   # original，或短邊高度（2160、1080、720…）

for tool in yt-dlp ffmpeg ffprobe; do
  if ! command -v $tool >/dev/null 2>&1; then
    echo "❌ 找不到 $tool，請先在終端機執行：brew install yt-dlp ffmpeg"
    exit 127
  fi
done
mkdir -p "$SAVE_DIR"

tmp=$(mktemp)      # 下載完成的檔案清單
convert=1          # 是否把非 H.264 轉檔（Drive 原始檔不轉）

if [[ "$url" =~ '(drive|docs)\.google\.com|drive\.usercontent\.google\.com' ]]; then
  # ---------- Google Drive：直接下載原始檔 ----------
  convert=0
  id=$(print -r -- "$url" | sed -nE 's#.*/file/d/([^/?]+).*#\1#p')
  [[ -z "$id" ]] && id=$(print -r -- "$url" | sed -nE 's#.*[?&]id=([^&]+).*#\1#p')
  if [[ -z "$id" ]]; then
    echo "❌ 看不懂這個 Google Drive 連結，請用「共用 → 複製連結」的網址"
    exit 1
  fi

  echo "⬇️  從 Google Drive 下載原始檔：$id"
  part="$SAVE_DIR/.gdrive_$id.part"
  hdr=$(mktemp)
  curl -L --fail -D "$hdr" -o "$part" --progress-bar \
    "https://drive.usercontent.google.com/download?id=$id&export=download&confirm=t" 2>&1 \
    | tr -u '\r' '\n' \
    | sed -lnE 's/.*[[:space:]]([0-9]+([.][0-9]+)?)%$/[download] \1%/p'
  rc=$?

  ctype=$(grep -i '^content-type:' "$hdr" | tail -1 | tr -d '\r')
  if [[ $rc -ne 0 || "$ctype" == *text/html* || ! -s "$part" ]]; then
    rm -f "$part" "$hdr" "$tmp"
    echo "❌ 無法下載：檔案可能沒有公開分享。請在 Drive 把共用設定改成「知道連結的任何人」再試一次"
    exit 1
  fi

  # 從回應標頭取得原始檔名（支援中文）
  disp=$(grep -i '^content-disposition:' "$hdr" | tail -1 | tr -d '\r')
  fname=$(print -r -- "$disp" | sed -nE "s/.*filename\*=UTF-8''([^;]+).*/\1/p")
  if [[ -n "$fname" ]]; then
    fname=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.unquote(sys.argv[1]))' "$fname" 2>/dev/null || print -r -- "$fname")
  else
    fname=$(print -r -- "$disp" | sed -nE 's/.*filename="([^"]+)".*/\1/p')
  fi
  [[ -z "$fname" ]] && fname="gdrive_$id"
  fname=${fname//\//_}
  rm -f "$hdr"

  dest="$SAVE_DIR/$fname"
  if [[ -e "$dest" ]]; then   # 同名檔案不覆蓋，改成「檔名 (2).mp4」
    base="${dest%.*}"; ext="${dest##*.}"; n=2
    [[ "$base" == "$dest" ]] && ext=""
    while [[ -e "$base ($n)${ext:+.$ext}" ]]; do ((n++)); done
    dest="$base ($n)${ext:+.$ext}"
  fi
  mv "$part" "$dest"
  print -r -- "$dest" > "$tmp"

else
  # ---------- 影片網站：交給 yt-dlp ----------
  # Bilibili：拿掉 /zh-Hans/、/zh-Hant/ 這類語言路徑，yt-dlp 才認得
  url=$(print -r -- "$url" | sed -E 's#bilibili\.com/[a-zA-Z]{2}(-[a-zA-Z]+)?/video/#bilibili.com/video/#')

  # 畫質 → yt-dlp 的格式排序
  case "$QUALITY" in
    original)
      # 原始畫質＝最高畫質，保留網站原本的編碼，不轉檔
      fmt_args=(--merge-output-format "mp4/mkv"); convert=0 ;;
    [0-9]*)
      # 指定高度（短邊）：選這個高度以下最好的，優先 H.264，下載後不是 H.264 就轉檔
      fmt_args=(-S "res:$QUALITY,vcodec:h264,acodec:m4a" --merge-output-format mp4) ;;
    *)
      fmt_args=(--merge-output-format "mp4/mkv"); convert=0 ;;
  esac

  run_ytdlp() {
    yt-dlp --newline "${pl_args[@]}" "$@" \
      "${fmt_args[@]}" \
      -o "$SAVE_DIR/%(uploader)s_%(upload_date)s_%(id)s.%(ext)s" \
      --print-to-file after_move:filepath "$tmp" \
      "$url" 2>&1 | tee "$ylog"
  }

  ylog=$(mktemp)
  echo "⬇️  下載中：$url"
  if [[ "$BROWSER" != "none" ]]; then
    run_ytdlp --cookies-from-browser "$BROWSER"
    rc=$?
    # 讀不到瀏覽器登入資料（App 沒有權限）→ 改用未登入模式再試一次
    if [[ $rc -ne 0 ]] && grep -qiE 'cookies database|cookie.*(decrypt|copy|keyring|permission)|Operation not permitted' "$ylog"; then
      echo "⚠️  讀不到 $BROWSER 的登入資料，改用未登入模式重試…"
      echo "⚠️  想用登入狀態（IG、Bilibili 高畫質）：系統設定 → 隱私權與安全性 → 完整磁碟取用權限，加入「影片下載器」"
      : > "$tmp"
      run_ytdlp
      rc=$?
    fi
  else
    run_ytdlp
    rc=$?
  fi
  rm -f "$ylog"

  if [[ $rc -ne 0 || ! -s "$tmp" ]]; then
    echo "❌ 下載失敗。若一直失敗，在終端機執行：brew upgrade yt-dlp"
    rm -f "$tmp"
    exit 1
  fi
fi

# 轉成 H.264：超過 1080p 先用 Mac 的硬體加速（快很多），失敗再用軟體轉檔
to_h264() {
  local in="$1" out="$2" h="$3"
  if (( h > 1080 )); then
    local br=45M
    (( h <= 1440 )) && br=24M
    echo "⚡️ ${h}p 用硬體加速轉檔…"
    if ffmpeg -nostdin -v error -i "$in" \
         -c:v h264_videotoolbox -b:v $br -maxrate $br -profile:v high -pix_fmt yuv420p \
         -c:a aac -b:a 192k -movflags +faststart "$out"; then
      return 0
    fi
    echo "⚠️  硬體加速失敗，改用軟體轉檔（會比較久）…"
    rm -f "$out"
    ffmpeg -nostdin -v error -i "$in" \
      -c:v libx264 -crf 18 -preset veryfast -pix_fmt yuv420p \
      -c:a aac -b:a 192k -movflags +faststart "$out"
    return $?
  fi
  ffmpeg -nostdin -v error -i "$in" \
    -c:v libx264 -crf 18 -preset slow -pix_fmt yuv420p \
    -c:a aac -b:a 192k -movflags +faststart "$out"
}

# ---------- 後處理：不是 H.264 就轉檔 ----------
while IFS= read -r file; do
  [[ -f "$file" ]] || continue
  codec=$(ffprobe -v error -select_streams v:0 \
    -show_entries stream=codec_name -of csv=p=0 "$file" 2>/dev/null)

  if [[ $convert -eq 1 && -n "$codec" && "$codec" != "h264" ]]; then
    echo "🔄 偵測到 $codec，轉成 H.264…"
    out="${file%.*}_h264_tmp.mp4"
    height=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$file" 2>/dev/null)
    height=${height%%[^0-9]*}
    if to_h264 "$file" "$out" "${height:-0}"; then
      rm -f "$file"
      file="${file%.*}.mp4"
      mv "$out" "$file"
    else
      echo "⚠️  轉檔失敗，保留原檔"
      rm -f "$out"
    fi
  fi

  info=$(ffprobe -v error -select_streams v:0 \
    -show_entries stream=codec_name,width,height -of csv=p=0 "$file" 2>/dev/null)
  echo "INFO:$info"
  echo "FILE:$file"
  echo "✅ 完成${info:+（$info）}：${file:t}"
done < "$tmp"

rm -f "$tmp"
exit 0
