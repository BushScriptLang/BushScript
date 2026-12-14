#!/bin/bash
set -e
cd "$(dirname "$0")"

QJS="${QJS:-/usr/local/quickjs}"

esbuild main.js --bundle --format=esm --minify --external:qjs:std --external:qjs:os --outfile=bsh.js

"$QJS/build/qjsc" -e -s -s -m -o bsh.c \
    -D std/bfs.js -D std/math.js -D std/str-utils.js -D std/json.js -D std/array.js -D std/dict.js \
    bsh.js

gcc -O2 -ffunction-sections -fdata-sections bsh.c \
    -I"$QJS" -L"$QJS/build" -lqjs-libc -lqjs -lm -lpthread \
    -static -Wl,--gc-sections -s -o bsh

rm -f bsh.c
