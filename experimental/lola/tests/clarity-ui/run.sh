# From experimental/lola, after the app build and synthetic fixture preparation.
set -eu
umask 077
ulimit -c 0
test -f web/dos.wav
app=out/ClarityCheck.app
test ! -e "$app"
test ! -L "$app"
codesign --verify --strict --deep out/Lola.app
cp -R out/Lola.app "$app"
sources=()
for source in src/*.swift src/Meeting/*.swift; do
    if [ "$source" != src/main.swift ]; then sources+=("$source"); fi
done
swiftc -D TESTING -D LOLA_CLARITY_TRIAL -O -whole-module-optimization \
    "${sources[@]}" tests/clarity-ui/main.swift out/{Hash,Root}.swift \
    out/{echo,silero,guard,bridge}.o -framework Accelerate -o out/ClarityCheck
mv out/ClarityCheck "$app/Contents/MacOS/Lola"
codesign -s - -f --options runtime --entitlements src/mic.plist "$app"
codesign --verify --strict --deep "$app"
/usr/bin/perl -e 'alarm 55; exec @ARGV' "$app/Contents/MacOS/Lola"
