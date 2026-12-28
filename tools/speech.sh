#!/bin/sh
# Скачивает модель речи TinyASR (русский, английский, украинский) в Pult/Models, оттуда она попадает в приложение.
# Прерванную загрузку продолжает с того же места.
set -eu
cd "$(dirname "$0")/.."
dir=Pult/Models
mkdir -p "$dir"

get() { # имя, sha256 архива
  [ -f "$dir/$1" ] && return
  echo "Скачиваю $1"
  part=$dir/.$1.gz
  curl -fL --retry 20 --retry-all-errors --retry-delay 2 --speed-time 30 --speed-limit 1000 -C - -o "$part" \
    "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/$1.gz"
  if [ "$(shasum -a 256 "$part" | cut -d' ' -f1)" != "$2" ]; then
    rm "$part"
    echo "Файл $1 повреждён или обновился на сервере, запустите ещё раз." >&2
    exit 1
  fi
  gunzip -c "$part" > "$dir/.$1" && mv "$dir/.$1" "$dir/$1" && rm "$part"
}

get en-ru-uk.tzf 5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53
get silero_vad.onnx 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13
