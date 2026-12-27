#!/bin/sh
# Ставит распознавание речи на Mac: whisper.cpp из Homebrew и модели в ~/.pult/models.
# Прерванную загрузку продолжает с того же места.
set -eu
umask 077
command -v whisper-cli >/dev/null || brew install whisper-cpp
dir=~/.pult/models
mkdir -p "$dir"

get() { # имя, адрес, sha256
  [ -f "$dir/$1" ] && return
  echo "Скачиваю $1"
  curl -fL --retry 20 --retry-all-errors --retry-delay 2 --speed-time 30 --speed-limit 1000 -C - -o "$dir/$1.part" "$2"
  if [ "$(shasum -a 256 "$dir/$1.part" | cut -d' ' -f1)" != "$3" ]; then
    rm "$dir/$1.part"
    echo "Файл $1 повреждён, запустите ещё раз." >&2
    exit 1
  fi
  mv "$dir/$1.part" "$dir/$1"
}

get vad.bin https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin 29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf
get turbo.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
echo "Готово: можно диктовать."
