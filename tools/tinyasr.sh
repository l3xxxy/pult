#!/bin/sh
# Пересобирает Vendor/TinyASR.xcframework из исходников. Обычно не нужно: готовая библиотека лежит в репозитории.
# Нужны Rust и цели aarch64-apple-ios, aarch64-apple-ios-sim (rustup target add ...).
set -eu
cd "$(dirname "$0")/.."
commit=39021c5372df3d311c9968583c60331e03ab097b
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ -n "${TINYASR_SRC:-}" ]; then src=$TINYASR_SRC; else
  src=$work/src
  git init -q "$src"
  git -C "$src" fetch -q --depth 1 --filter=blob:none https://github.com/dkaraush/tinyasr.git "$commit"
  git -C "$src" sparse-checkout set --no-cone '/*' '!/models/' '!/web/'
  git -C "$src" checkout -q FETCH_HEAD
fi
export IPHONEOS_DEPLOYMENT_TARGET=17.0
mkdir -p "$work/include"
cp "$src/include/tinyasr.h" "$work/include/"
printf 'module TinyASR {\n  header "tinyasr.h"\n  export *\n}\n' > "$work/include/module.modulemap"
set --
for t in ios:iphoneos ios-sim:iphonesimulator; do
  target=aarch64-apple-${t%%:*}; sdk=${t##*:}
  CARGO_TARGET_DIR="$work/$target" cargo build -q --release --features c-api --target "$target" --manifest-path "$src/Cargo.toml"
  # один объект, наружу видны только функции tinyasr: меньше размер и нет чужих имён
  platform=ios; [ "$sdk" = iphonesimulator ] && platform=ios-simulator
  v=$(xcrun --sdk "$sdk" --show-sdk-version)
  mkdir "$work/$sdk"
  xcrun ld -r -arch arm64 -platform_version "$platform" 17.0 "$v" -exported_symbol '_tinyasr_*' \
    $(sed -nE 's/^[^/]*(uint32_t|void|int|float|const char \*|tinyasr_[a-z]+ \*)[ ]*(tinyasr_[a-z_]+)\(.*/-u _\2/p' "$src/include/tinyasr.h" | sort -u) \
    "$work/$target/$target/release/libtinyasr.a" -o "$work/$sdk/tinyasr.o"
  xcrun strip -S -x "$work/$sdk/tinyasr.o"
  xcrun libtool -static -o "$work/$sdk/libtinyasr.a" "$work/$sdk/tinyasr.o"
  set -- "$@" -library "$work/$sdk/libtinyasr.a" -headers "$work/include"
done
rm -rf Vendor/TinyASR.xcframework
mkdir -p Vendor
xcodebuild -create-xcframework "$@" -output Vendor/TinyASR.xcframework >/dev/null
cp "$src/LICENSE" Vendor/TinyASR-LICENSE
echo "Готово: Vendor/TinyASR.xcframework"
