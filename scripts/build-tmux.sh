#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

LIBEVENT_VERSION=2.1.12-stable
LIBEVENT_SHA256=92e6de1be9ec176428fd2367677e61ceffc2ee1cb119035037a27d346b0403bb
TMUX_VERSION=3.5a
TMUX_SHA256=16216bd0877170dfcc64157085ba9013610b12b082548c7c9542cc0103198951

OUT=build/vendor/tmux
LICENSES=build/vendor/licenses
STAMP=build/vendor/.tmux-build
LOG=build/vendor/tmux-build.log
BUILD_ID=$(shasum -a 256 scripts/build-tmux.sh)
if [[ -x $OUT && -f $LICENSES/tmux.txt && -f $LICENSES/libevent.txt && -f $STAMP && $(<"$STAMP") == "$BUILD_ID" ]]; then
  echo "tmux already built: $OUT"
  exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PREFIX=$WORK/prefix
export CFLAGS="-arch arm64 -mmacosx-version-min=14.0 -O2 -Werror=unguarded-availability-new"
export LDFLAGS="-arch arm64 -mmacosx-version-min=14.0"

fetch() {
  curl -sSLf -o "$WORK/$3" "$1"
  echo "$2  $WORK/$3" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $3" >&2; exit 1; }
}
fetch "https://github.com/libevent/libevent/releases/download/release-$LIBEVENT_VERSION/libevent-$LIBEVENT_VERSION.tar.gz" $LIBEVENT_SHA256 libevent.tgz
fetch "https://github.com/tmux/tmux/releases/download/$TMUX_VERSION/tmux-$TMUX_VERSION.tar.gz" $TMUX_SHA256 tmux.tgz

mkdir -p "$WORK/src"
tar -xzf "$WORK/libevent.tgz" -C "$WORK/src"
tar -xzf "$WORK/tmux.tgz" -C "$WORK/src"

build_failed() {
  grep -E '(^|[ :])(fatal )?error:' "$LOG" >&2 || tail -n 50 "$LOG" >&2
  echo "$1 build failed. Full log: $LOG" >&2
  exit 1
}

mkdir -p "$LICENSES"
echo "Building libevent…"
(cd "$WORK/src/libevent-$LIBEVENT_VERSION" &&
  ac_cv_func_pipe2=no \
  ./configure --prefix="$PREFIX" --disable-shared --enable-static --disable-openssl --disable-samples \
    --disable-libevent-regress --disable-debug-mode &&
  make -j"$(sysctl -n hw.ncpu)" && make install) >"$LOG" 2>&1 || build_failed libevent

echo "Building tmux…"
(cd "$WORK/src/tmux-$TMUX_VERSION" &&
  LIBEVENT_CFLAGS="-I$PREFIX/include" LIBEVENT_LIBS="$PREFIX/lib/libevent_core.a" \
  LIBNCURSES_CFLAGS="" LIBNCURSES_LIBS="-lncurses" \
  ./configure --prefix="$PREFIX" --disable-utf8proc &&
  make -j"$(sysctl -n hw.ncpu)") >>"$LOG" 2>&1 || build_failed tmux

strip "$WORK/src/tmux-$TMUX_VERSION/tmux"
cp "$WORK/src/tmux-$TMUX_VERSION/COPYING" $LICENSES/tmux.txt
cp "$WORK/src/libevent-$LIBEVENT_VERSION/LICENSE" $LICENSES/libevent.txt
mv "$WORK/src/tmux-$TMUX_VERSION/tmux" "$OUT"
echo "$BUILD_ID" > "$STAMP"
echo "Built $OUT (log: $LOG)"
otool -L "$OUT" | tail -n +2
