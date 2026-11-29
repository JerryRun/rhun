#!/bin/sh
# Prepare the static LibIME archive used by build.sh on Linux x86-64.
set -eu
cd "$(dirname "$0")/.."
work="$PWD/build/libime-dev"
mkdir -p "$work"

archive() {
    file="$work/$1.tar.gz"
    url=$2
    digest=$3
    if [ ! -f "$file" ]; then
        curl -fsSL "$url" -o "$file.part"
        printf '%s  %s\n' "$digest" "$file.part" | sha256sum -c
        mv "$file.part" "$file"
    else
        printf '%s  %s\n' "$digest" "$file" | sha256sum -c
    fi
}

archive fcitx5 https://codeload.github.com/fcitx/fcitx5/tar.gz/refs/tags/5.1.7 \
    01f76b523401e877da21766eb2c72605bc098e5f738474dd66beb6e4f8678a5a
archive libime https://codeload.github.com/fcitx/libime/tar.gz/refs/tags/1.1.5 \
    623d3b5a251748127cacb6332d9d0964aeed55df2fda207c96d34e5e1fb45fc7
archive kenlm https://codeload.github.com/kpu/kenlm/tar.gz/bcd4af619a2fa45f5876d8855f7876cc09f663af \
    3da18de8ef3593557b3978689d1d69dbacaaf6e993d823defd3f5ec43f9371f4
tar -xf "$work/fcitx5.tar.gz" -C "$work"
tar -xf "$work/libime.tar.gz" -C "$work"
tar -xf "$work/kenlm.tar.gz" --strip-components=1 -C "$work/libime-1.1.5/src/libime/core/kenlm"

# Build only the upstream library targets. Their object files also work in a
# static archive, so rhun keeps its Linux ABI on systems with no glibc loader.
cmake -G Ninja -S "$work/fcitx5-5.1.7" -B "$work/fcitx-build" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$work/fcitx-install" \
    -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_CXX_FLAGS="-ffunction-sections -fdata-sections ${CXXFLAGS:-}" \
    -DENABLE_TEST=OFF -DENABLE_ENCHANT=OFF -DENABLE_X11=OFF -DENABLE_WAYLAND=OFF \
    -DENABLE_DBUS=OFF -DENABLE_SERVER=OFF -DENABLE_KEYBOARD=OFF -DUSE_SYSTEMD=OFF \
    -DENABLE_XDGAUTOSTART=OFF -DENABLE_EMOJI=OFF -DENABLE_LIBUUID=OFF
cmake --build "$work/fcitx-build" --target Fcitx5Utils --parallel "${RHUN_IME_JOBS:-4}"
cmake -P "$work/fcitx-build/src/lib/fcitx-utils/cmake_install.cmake"

cmake -G Ninja -S "$work/libime-1.1.5" -B "$work/ime-build" \
    -DCMAKE_BUILD_TYPE=Release -DENABLE_TEST=OFF -DENABLE_DATA=OFF \
    -DCMAKE_CXX_FLAGS="-ffunction-sections -fdata-sections ${CXXFLAGS:-}" \
    -DFcitx5Utils_DIR="$work/fcitx-install/lib/cmake/Fcitx5Utils"
cmake --build "$work/ime-build" --target IMEPinyin --parallel "${RHUN_IME_JOBS:-4}"

# Use paths relative to the archive so GNU ar's MRI script accepts spaces in
# the checkout's parent directory.
cd "$work"
{
    printf 'create libPinyin.a.new\n'
    for object in fcitx-build/src/lib/fcitx-utils/CMakeFiles/Fcitx5Utils.dir/*.o \
        ime-build/src/libime/core/CMakeFiles/IMECore.dir/*.o \
        ime-build/src/libime/pinyin/CMakeFiles/IMEPinyin.dir/*.o; do
        printf 'addmod %s\n' "$object"
    done
    printf 'addlib ime-build/src/libime/core/libkenlm.a\nsave\nend\n'
} | "${AR:-/usr/bin/ar}" -M
mv libPinyin.a.new libPinyin.a
