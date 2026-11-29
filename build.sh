#!/bin/sh
# usage: ./build.sh [release|test]
set -e
cd "$(dirname "$0")"
[ "$(uname -s)" = Darwin ] && exec tools/build-mac.sh "$@"
mkdir -p build/obj
ASFLAGS="--64 -I src -I build"
[ "$1" = release ] || ASFLAGS="$ASFLAGS -g"
tools/gen-assets.sh > build/assets.s.new
cmp -s build/assets.s.new build/assets.s || { mv build/assets.s.new build/assets.s; rm -f build/obj/build_assets.o; }
# incs(file): the files under src it includes, directly or through another include
incs() {
    for i in $(sed -n 's/^[[:space:]]*\.include[[:space:]]*"\([^"]*\)".*/\1/p' "$1"); do
        [ -f "src/$i" ] || continue
        echo "src/$i"
        incs "src/$i"
    done
}
objs=""
for s in $(find src -name "*.s" ! -path "src/mac/*" ! -path "src/win/*" | LC_ALL=C sort) build/assets.s; do
    o=build/obj/$(echo "$s" | sed 's|/|_|g; s|\.s$|.o|')
    stale=
    # assets.s only names the embedded files; their contents count too
    [ "$s" = build/assets.s ] && [ -f "$o" ] && [ -n "$(find runtime assets/fonts -newer "$o" -print -quit)" ] && stale=1
    for h in src/rhun.inc $(incs "$s"); do
        [ "$h" -nt "$o" ] && stale=1
    done
    if [ -n "$stale" ] || [ ! -f "$o" ] || [ "$s" -nt "$o" ]; then
        as $ASFLAGS -o "$o" "$s"
    fi
    objs="$objs $o"
done
LDFLAGS="-static -nostdlib --no-dynamic-linker -z noexecstack"
[ "$1" = release ] && LDFLAGS="$LDFLAGS -s"
ime=build/libime-dev
if [ -f "$ime/libPinyin.a" ] && [ "${RHUN_LIBIME:-1}" != 0 ]; then
    # Use private build headers and static dependencies when staged locally.
    ime_sysroot="$ime/sysroot/usr"
    # Keep the assembly implementations separate from the static C runtime.
    ld -r -o build/obj/rhun_asm.o $objs
    objcopy --redefine-sym main=rhun_main --redefine-sym _start=rhun_asm_start \
        --redefine-sym memcpy=rhun_memcpy --redefine-sym memmove=rhun_memmove \
        --redefine-sym memset=rhun_memset --redefine-sym strlen=rhun_strlen \
        --redefine-sym getenv=rhun_getenv build/obj/rhun_asm.o
    cc -O2 -Wall -Wextra -c runtime/ime/start.c -o build/obj/libime_start.o
    "${CXX:-c++}" -std=c++20 -O2 -Wall -Wextra -ffunction-sections -fdata-sections \
        -isystem "$ime_sysroot/include" \
        -isystem "$ime/fcitx-install/include/Fcitx5/Utils" -isystem "$ime/libime-1.1.5/src" \
        -isystem "$ime/ime-build/src/libime/core" -isystem "$ime/ime-build/src/libime/pinyin" \
        -c runtime/ime/libime.cpp -o build/obj/libime.o
    strip=
    [ "$1" = release ] && strip=-s
    "${CXX:-c++}" -static -no-pie -Wl,-z,noexecstack,--gc-sections $strip -o build/rhun \
        build/obj/libime_start.o build/obj/rhun_asm.o build/obj/libime.o "$ime/libPinyin.a" \
        -L"$ime_sysroot/lib/x86_64-linux-gnu" \
        -lboost_iostreams -lboost_regex -lzstd -lz -llzma -lbz2
else
    ld $LDFLAGS -o build/rhun $objs
fi
if [ "$1" = test ]; then
    lib=$(echo $objs | tr ' ' '\n' | grep -v 'src_main.o')
    for t in tests/*.s; do
        n=$(basename "$t" .s)
        as $ASFLAGS -o "build/obj/test_$n.o" "$t"
        ld $LDFLAGS -o "build/$n" "build/obj/test_$n.o" $lib
    done
    for t in tests/linux/*.s; do
        [ -f "$t" ] || continue
        n=$(basename "$t" .s)
        as $ASFLAGS -o "build/obj/test_linux_$n.o" "$t"
        ld $LDFLAGS -o "build/$n" "build/obj/test_linux_$n.o" $lib
    done
fi
