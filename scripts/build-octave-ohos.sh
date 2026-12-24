#!/usr/bin/env bash
# Cross-build GNU Octave 11.3.0 core interpreter (liboctave + libinterp, no GUI)
# for aarch64-unknown-linux-ohos (musl) and package a reusable prefix.
#
# Everything (tarballs, LLVM Flang, flang runtime bundle) is downloaded on the
# CI runner.  Inputs (env):
#   OHOS_ROOT      dir with ohos-sdk/12/native (from setup_ohos_toolchain.py)
#   FLANG_DIR      dir containing extracted LLVM-21.1.8-Linux-X64 (bin/flang)
#   OHOS_FORT_LIB  dir with libflang_rt.runtime.a + libopenblas_lapack.a
set -uo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

ROOT="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
WORK="${WORK:-$ROOT/_work}"
DL="$WORK/dl"; SRC="$WORK/src"; LOGS="$WORK/logs"
mkdir -p "$DL" "$SRC" "$LOGS"

OHOS_ROOT="${OHOS_ROOT:-${RUNNER_TEMP:-/tmp}/ohostc}"
export OHOS_ROOT
export OHOS_BASE_SDK_HOME="$OHOS_ROOT/ohos-sdk"
export OHOS_NATIVE="$OHOS_ROOT/ohos-sdk/12/native"
export OHOS_LLVM="$OHOS_NATIVE/llvm/bin"
export OHOS_SYSROOT="$OHOS_NATIVE/sysroot"
export OHOS_CC="$OHOS_LLVM/aarch64-unknown-linux-ohos-clang"
export OHOS_CXX="$OHOS_LLVM/aarch64-unknown-linux-ohos-clang++"
export AR="$OHOS_LLVM/llvm-ar"
export RANLIB="$OHOS_LLVM/llvm-ranlib"
export NM="$OHOS_LLVM/llvm-nm"
export STRIP="$OHOS_LLVM/llvm-strip"
export READELF="$OHOS_LLVM/llvm-readelf"
export LD="$OHOS_LLVM/ld.lld"

FLANG_SEARCH="${FLANG_DIR:-${RUNNER_TEMP:-/tmp}/llvm}"
if [ -z "${OHOS_FLANG:-}" ]; then
  if [ -x "$FLANG_SEARCH/bin/flang" ]; then
    OHOS_FLANG="$FLANG_SEARCH/bin/flang"
  else
    # LLVM release tarballs ship flang as a symlink; -type f would miss it
    OHOS_FLANG="$(find "$FLANG_SEARCH" -maxdepth 4 \( -type f -o -type l \) -name 'flang' 2>/dev/null | head -1)"
  fi
fi
export OHOS_FLANG
export OHOS_FORT_LIB="${OHOS_FORT_LIB:-${RUNNER_TEMP:-/tmp}/flang/lib}"
JOBS="${JOBS:-$(nproc)}"
NJ=$(( JOBS > 6 ? 6 : JOBS ))
PREFIX="${PREFIX:-$WORK/prefix}"
STAGE="${STAGE:-$WORK/stage}"
OCT_PREFIX="/opt/octave"
OCTVER=11.3.0

fail() { echo "FATAL: $*"; exit 1; }
step() { echo; echo "===== [$1] $2 ====="; }

[ -x "$OHOS_CC" ] || fail "OHOS clang missing: $OHOS_CC"
[ -n "$OHOS_FLANG" ] && [ -x "$OHOS_FLANG" ] || fail "flang missing (FLANG_DIR=$FLANG_SEARCH)"
[ -f "$OHOS_FORT_LIB/libflang_rt.runtime.a" ] || { ls -la "$OHOS_FORT_LIB" 2>&1 | head; fail "flang runtime bundle missing in $OHOS_FORT_LIB"; }
echo "OHOS_NATIVE=$OHOS_NATIVE"
echo "FLANG=$OHOS_FLANG ($("$OHOS_FLANG" --version 2>&1 | head -1))"
echo "OHOS_FORT_LIB=$OHOS_FORT_LIB: $(ls "$OHOS_FORT_LIB" | tr '\n' ' ')"
"$OHOS_CC" --version | head -2
echo "JOBS=$JOBS (make -j$NJ)"

fetch() { # url name
  local url="$1" name="$2" f="$DL/$2"
  if [ -s "$f" ]; then echo "[fetch] cached $name $(wc -c < "$f")"; return 0; fi
  echo "[fetch] $name <- $url"
  rm -f "$f.part"
  if curl -fL --retry 5 --retry-delay 5 --retry-all-errors --connect-timeout 30 --max-time 1800 -o "$f.part" "$url"; then
    mv "$f.part" "$f"
    echo "[fetch] $name $(wc -c < "$f") bytes sha256=$(sha256sum "$f" | cut -d' ' -f1)"
    return 0
  fi
  rm -f "$f.part"
  return 1
}
fetch_first() { # name url...
  local name="$1"; shift
  local u
  for u in "$@"; do
    fetch "$u" "$name" && return 0
    echo "[fetch] mirror failed, trying next: $u"
  done
  return 1
}

# ---------------------------------------------------------------------------
step deps "download sources"
fetch_first "octave-${OCTVER}.tar.gz" \
  "https://ftp.gnu.org/gnu/octave/octave-${OCTVER}.tar.gz" \
  "https://ftpmirror.gnu.org/gnu/octave/octave-${OCTVER}.tar.gz" \
  "https://mirrors.huaweicloud.com/gnu/octave/octave-${OCTVER}.tar.gz" || fail "octave tarball download"
fetch_first "fftw-3.3.10.tar.gz" \
  "https://www.fftw.org/fftw-3.3.10.tar.gz" \
  "https://ftp.gnu.org/gnu/fftw/fftw-3.3.10.tar.gz" || fail "fftw download"
fetch_first "zlib-1.3.1.tar.gz" \
  "https://zlib.net/fossils/zlib-1.3.1.tar.gz" \
  "https://github.com/madler/zlib/releases/download/v1.3.1/zlib-1.3.1.tar.gz" || fail "zlib download"
fetch_first "pcre2-10.44.tar.gz" \
  "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.44/pcre2-10.44.tar.gz" || fail "pcre2 download"
fetch_first "fast_float-6.1.6.tar.gz" \
  "https://github.com/fastfloat/fast_float/archive/refs/tags/v6.1.6.tar.gz" || fail "fast_float download"
fetch_first "lapack-3.12.0.tar.gz" \
  "https://github.com/Reference-LAPACK/lapack/archive/refs/tags/v3.12.0.tar.gz" \
  "https://www.netlib.org/lapack/lapack-3.12.0.tgz" || fail "lapack download"

for f in "octave-${OCTVER}.tar.gz" fftw-3.3.10.tar.gz zlib-1.3.1.tar.gz pcre2-10.44.tar.gz fast_float-6.1.6.tar.gz lapack-3.12.0.tar.gz; do
  d="${f%.tar.gz}"
  if [ ! -d "$SRC/$d" ]; then
    echo "[untar] $f"
    tar -xf "$DL/$f" -C "$SRC" || fail "untar $f"
  fi
done
ls -d "$SRC"/* | head -20

# FFTW 3.3.10 and older autotools config.sub files do not know the -ohos OS;
# reuse Octave 11.3.0's newer config.sub / config.guess so that
# --host=aarch64-unknown-linux-ohos is accepted by the dep builds.
for d in fftw-3.3.10 pcre2-10.44; do
  if [ -f "$SRC/$d/config.sub" ]; then
    cp -f "$SRC/octave-${OCTVER}/build-aux/config.sub" "$SRC/octave-${OCTVER}/build-aux/config.guess" "$SRC/$d/" || true
    echo "[config.sub] refreshed in $d"
  fi
done

# ---------------------------------------------------------------------------
step deps "zlib"
if [ ! -f "$PREFIX/lib/libz.a" ]; then
  (
    cd "$SRC/zlib-1.3.1" || exit 1
    CHOST=aarch64-unknown-linux-ohos CC="$OHOS_CC" CFLAGS="-O2 -fPIC" \
      ./configure --static --prefix="$PREFIX" > "$LOGS/zlib-cfg.log" 2>&1 || exit 1
    make -j"$NJ" libz.a > "$LOGS/zlib-make.log" 2>&1 || exit 1
    mkdir -p "$PREFIX/lib" "$PREFIX/include" || exit 1
    cp -f libz.a "$PREFIX/lib/" && cp -f zlib.h zconf.h "$PREFIX/include/"
  ) || { tail -20 "$LOGS/zlib-cfg.log" 2>/dev/null; tail -20 "$LOGS/zlib-make.log" 2>/dev/null; fail "zlib build"; }
fi
ls -la "$PREFIX/lib/libz.a" || fail "zlib missing"

step deps "pcre2"
if [ ! -f "$PREFIX/lib/libpcre2-8.a" ]; then
  (
    cd "$SRC/pcre2-10.44" || exit 1
    CC="$OHOS_CC" AR="$AR" RANLIB="$RANLIB" \
      ./configure --host=aarch64-unknown-linux-ohos --prefix="$PREFIX" \
        --disable-shared --enable-static --enable-pcre2-8 --enable-pcre2-16 --enable-pcre2-32 \
        --disable-pcre2grep --disable-pcre2test --disable-jit > "$LOGS/pcre2-cfg.log" 2>&1 || exit 1
    make -j"$NJ" > "$LOGS/pcre2-make.log" 2>&1 || exit 1
    make install >> "$LOGS/pcre2-make.log" 2>&1 || exit 1
    cp -f "$PREFIX/lib/libpcre2-8.a" "$PREFIX/lib/libpcre2.a"
  ) || { tail -20 "$LOGS/pcre2-cfg.log" 2>/dev/null; tail -20 "$LOGS/pcre2-make.log" 2>/dev/null; fail "pcre2 build"; }
fi
ls -la "$PREFIX/lib/libpcre2-8.a" || fail "pcre2 missing"

step deps "fftw (double + single)"
if [ ! -f "$PREFIX/lib/libfftw3.a" ]; then
  (
    cd "$SRC/fftw-3.3.10" || exit 1
    CC="$OHOS_CC" AR="$AR" RANLIB="$RANLIB" \
      ./configure --host=aarch64-unknown-linux-ohos --prefix="$PREFIX" \
        --enable-static --disable-shared --disable-fortran --enable-threads \
        CFLAGS="-O2 -fPIC" > "$LOGS/fftw-cfg.log" 2>&1 || exit 1
    make -j"$NJ" > "$LOGS/fftw-make.log" 2>&1 || exit 1
    make install >> "$LOGS/fftw-make.log" 2>&1 || exit 1
  ) || { tail -20 "$LOGS/fftw-cfg.log" 2>/dev/null; tail -20 "$LOGS/fftw-make.log" 2>/dev/null; fail "fftw(double) build"; }
fi
if [ ! -f "$PREFIX/lib/libfftw3f.a" ]; then
  # Octave requires both double (libfftw3) and single precision (libfftw3f)
  rm -rf "$SRC/fftw-float"
  mkdir -p "$SRC/fftw-float"
  tar -xf "$DL/fftw-3.3.10.tar.gz" -C "$SRC/fftw-float" --strip-components=1 || fail "untar fftw-float"
  cp -f "$SRC/octave-${OCTVER}/build-aux/config.sub" "$SRC/octave-${OCTVER}/build-aux/config.guess" "$SRC/fftw-float/" || true
  (
    cd "$SRC/fftw-float" || exit 1
    CC="$OHOS_CC" AR="$AR" RANLIB="$RANLIB" \
      ./configure --host=aarch64-unknown-linux-ohos --prefix="$PREFIX" \
        --enable-float --enable-static --disable-shared --disable-fortran --enable-threads \
        CFLAGS="-O2 -fPIC" > "$LOGS/fftwf-cfg.log" 2>&1 || exit 1
    make -j"$NJ" > "$LOGS/fftwf-make.log" 2>&1 || exit 1
    make install >> "$LOGS/fftwf-make.log" 2>&1 || exit 1
  ) || { tail -20 "$LOGS/fftwf-cfg.log" 2>/dev/null; tail -20 "$LOGS/fftwf-make.log" 2>/dev/null; fail "fftw(float) build"; }
fi
ls -la "$PREFIX/lib/libfftw3.a" "$PREFIX/lib/libfftw3f.a" || fail "fftw missing"

# ---------------------------------------------------------------------------
# The flang-ohos-musl-v1 OpenBLAS archive only carries OpenBLAS' own C LAPACK
# subset (getrf/getrs/potrf/trtri/trtrs/...); it has no eigen/svd/qr routines
# (cheev, dgeev, dgesvd, dgeqp3, ...).  Build the reference LAPACK 3.12.0
# Fortran sources with Flang 21 for OHOS and link it ahead of OpenBLAS.
step deps "reference LAPACK 3.12.0 (Flang cross, -fPIC)"
if [ ! -f "$PREFIX/lib/liblapack_ohos.a" ]; then
  LAPACK_SRC="$SRC/lapack-3.12.0/SRC"
  LAPACK_INST="$SRC/lapack-3.12.0/INSTALL"
  LAPACK_OBJ="$WORK/lapack-obj"
  LAPACK_MOD="$LAPACK_OBJ/mod"
  rm -rf "$LAPACK_OBJ"; mkdir -p "$LAPACK_MOD"
  : > "$LOGS/lapack-make.log"; : > "$LAPACK_OBJ/failed.txt"
  # Fortran 90 module providers first (la_constants, la_xisnan), then the rest
  for m in la_constants.f90 la_xisnan.F90; do
    "$ROOT/scripts/ohos-f77" -O2 -fPIC -J "$LAPACK_MOD" -I "$LAPACK_MOD" -c "$LAPACK_SRC/$m" -o "$LAPACK_OBJ/${m%.*}.o" >> "$LOGS/lapack-make.log" 2>&1 \
      || echo "$m" >> "$LAPACK_OBJ/failed.txt"
  done
  compile_lapack_one() {
    local f="$1" b
    b="$(basename "${f%.*}")"
    "$ROOT/scripts/ohos-f77" -O2 -fPIC -J "$LAPACK_MOD" -I "$LAPACK_MOD" -c "$f" -o "$LAPACK_OBJ/$b.o" > "$LAPACK_OBJ/$b.log" 2>&1 \
      || echo "$f" >> "$LAPACK_OBJ/failed.txt"
  }
  export -f compile_lapack_one
  export ROOT LAPACK_OBJ LAPACK_MOD
  # SRC/*.f + SRC/*.f90 + SRC/*.F90 (minus the two module files compiled above)
  ( ls "$LAPACK_SRC"/*.f "$LAPACK_SRC"/*.f90 "$LAPACK_SRC"/*.F90 2>/dev/null \
      | grep -v -E '/(la_constants\.f90|la_xisnan\.F90)$' ) \
    | xargs -P "$NJ" -I{} bash -c 'compile_lapack_one "$1"' _ {} || true
  # auxiliary routines that only ship in INSTALL/ (slamch/dlamch/sroundup_lwork/droundup_lwork)
  for f in slamch.f dlamch.f sroundup_lwork.f droundup_lwork.f; do
    compile_lapack_one "$LAPACK_INST/$f"
  done
  NFILES=$(( $(ls "$LAPACK_SRC"/*.f "$LAPACK_SRC"/*.f90 "$LAPACK_SRC"/*.F90 2>/dev/null | wc -l) + 4 ))
  NOBJ=$(ls "$LAPACK_OBJ"/*.o 2>/dev/null | wc -l)
  echo "lapack: compiled $NOBJ / $NFILES objects"
  if [ -s "$LAPACK_OBJ/failed.txt" ]; then
    echo "FAILED LAPACK files:"; head -20 "$LAPACK_OBJ/failed.txt"
    f1=$(head -1 "$LAPACK_OBJ/failed.txt"); b1="$(basename "${f1%.*}")"
    echo "--- $b1.log"; tail -30 "$LAPACK_OBJ/$b1.log"
    fail "lapack compilation failed ($(wc -l < "$LAPACK_OBJ/failed.txt") files)"
  fi
  [ "$NOBJ" -ge "$NFILES" ] || fail "lapack objects incomplete ($NOBJ/$NFILES)"
  "$AR" rcs "$PREFIX/lib/liblapack_ohos.a" "$LAPACK_OBJ"/*.o || fail "ar lapack"
fi
ls -la "$PREFIX/lib/liblapack_ohos.a" || fail "liblapack_ohos.a missing"

step deps "fast_float + openblas/flang-rt prefix"
mkdir -p "$PREFIX/include"
if [ ! -d "$PREFIX/include/fast_float" ]; then
  cp -r "$SRC/fast_float-6.1.6/include/fast_float" "$PREFIX/include/" || fail "fast_float copy"
fi
cp -f "$OHOS_FORT_LIB/libflang_rt.runtime.a" "$PREFIX/lib/" || fail "flang rt copy"
OB="$(find "$OHOS_FORT_LIB" -maxdepth 1 -name 'libopenblas*.a' | sort | head -1)"
[ -n "$OB" ] || fail "no libopenblas*.a in $OHOS_FORT_LIB"
cp -f "$OB" "$PREFIX/lib/libopenblas_lapack.a"
ls -la "$PREFIX/lib" | head -20

# ---------------------------------------------------------------------------
step configure "Octave $OCTVER (host aarch64-unknown-linux-ohos)"
OCTSRC="$SRC/octave-${OCTVER}"
chmod +x "$ROOT/scripts/ohos-fc" "$ROOT/scripts/ohos-f77" 2>/dev/null || true

BIN="$WORK/bin"; mkdir -p "$BIN"
export CCACHE_DIR="${CCACHE_DIR:-${RUNNER_TEMP:-/tmp}/ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-3G}"
export CCACHE_COMPRESS=1
export CCACHE_NOHASHDIR=1
export CCACHE_BASEDIR="$WORK"
cat > "$BIN/ohos-cc" <<EOF
#!/bin/sh
exec ccache "$OHOS_CC" "\$@"
EOF
cat > "$BIN/ohos-cxx" <<EOF
#!/bin/sh
exec ccache "$OHOS_CXX" "\$@"
EOF
chmod +x "$BIN/ohos-cc" "$BIN/ohos-cxx"
if command -v ccache >/dev/null 2>&1; then
  export CC="$BIN/ohos-cc" CXX="$BIN/ohos-cxx"
  ccache -s 2>/dev/null | head -5 || true
else
  export CC="$OHOS_CC" CXX="$OHOS_CXX"
fi
export FC="$ROOT/scripts/ohos-f77"
export F77="$ROOT/scripts/ohos-f77"
export FFLAGS="-O2 -fPIC"
export FCFLAGS="-O2 -fPIC"
export CFLAGS="-O2 -fPIC"
export CXXFLAGS="-O2 -fPIC"
export CPPFLAGS="-I$PREFIX/include"
export LDFLAGS="-L$PREFIX/lib -Wl,--allow-multiple-definition -Wl,--allow-shlib-undefined"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_PATH=""
# static OpenBLAS/LAPACK was built with Flang: every configure link probe that
# touches it (BLAS/LAPACK checks) needs the Flang runtime at the end of the line.
# liboctave.so also references compiler-rt helpers (__addtf3, __divdc3, ...) from
# long double / complex arithmetic; the OHOS clang driver does not pull those into
# shared libraries on its own, so list libclang_rt.builtins.a explicitly.
BUILTINS_A="$(ls "$OHOS_NATIVE"/llvm/lib/clang/*/lib/aarch64-linux-ohos/libclang_rt.builtins.a 2>/dev/null | head -1)"
[ -f "$BUILTINS_A" ] || fail "OHOS libclang_rt.builtins.a not found"
echo "BUILTINS_A=$BUILTINS_A"
export LIBS="-lflang_rt.runtime $BUILTINS_A"

(
  cd "$OCTSRC" || exit 1
  ./configure \
    --host=aarch64-unknown-linux-ohos \
    --build=x86_64-linux-gnu \
    --prefix="$OCT_PREFIX" \
    --disable-gui --without-qt --without-x --disable-java --disable-openmp \
    --disable-docs --disable-readline --without-fltk --disable-rapidjson \
    --with-blas="-L$PREFIX/lib -lopenblas_lapack" \
    --with-lapack="$PREFIX/lib/liblapack_ohos.a -L$PREFIX/lib -lopenblas_lapack" \
    --with-z="$PREFIX/lib/libz.a" \
    --with-pcre2="$PREFIX/lib/libpcre2-8.a" \
    --with-fftw3="$PREFIX/lib/libfftw3.a" \
    --with-fftw3f="$PREFIX/lib/libfftw3f.a" \
    --disable-fftw-threads \
    --without-openssl --without-curl --without-hdf5 --without-sundials \
    --without-spqr --without-amd --without-ccolamd --without-colamd --without-cholmod \
    --without-cxsparse --without-umfpack --without-suitesparseconfig \
    --without-freetype --without-fontconfig --without-opengl --without-magick \
    --without-portaudio --without-sndfile --without-alsa --without-wayland-client \
    --without-qrupdate --without-arpack --without-glpk --without-qhull_r \
    --enable-link-all-dependencies \
    --enable-fortran-calling-convention=gfortran \
    ac_cv_f77_libs="-L$PREFIX/lib -lflang_rt.runtime" \
    ac_cv_func_dlopen=yes \
    > "$LOGS/octave-cfg.log" 2>&1
)
cfg_rc=$?
echo "CONFIGURE_RC=$cfg_rc"
grep -E "^(BLAS libraries|LAPACK libraries|Fortran compiler|Fortran libraries|PCRE2|FFTW3|ZLIB|Build Octave|C\+\+ compiler|C compiler|Fortran integer|Default print|Warning)" "$LOGS/octave-cfg.log" | tail -30
if [ $cfg_rc -ne 0 ]; then
  echo "---- octave-cfg.log tail ----"
  tail -40 "$LOGS/octave-cfg.log"
  echo "---- config.log errors ----"
  grep -n -i "error\|cannot\|failed\|required" "$OCTSRC/config.log" 2>/dev/null | tail -25
  fail "octave configure failed"
fi

# ---------------------------------------------------------------------------
step make "make -j$NJ (core libs; -k so a late DLD module cannot hide lib failures)"
( cd "$OCTSRC" && make -j"$NJ" -k > "$LOGS/octave-make.log" 2>&1 )
make_rc=$?
echo "MAKE_RC=$make_rc"
grep -E "error:|Error [0-9]+|\*\*\* \[" "$LOGS/octave-make.log" | head -40
shopt -s nullglob
lo=( "$OCTSRC"/liboctave/.libs/liboctave.so* )
li=( "$OCTSRC"/libinterp/.libs/liboctinterp.so* )
echo "liboctave: ${lo[*]}"
echo "libinterp: ${li[*]}"
if [ ${#lo[@]} -eq 0 ] || [ ${#li[@]} -eq 0 ]; then
  echo "---- octave-make.log tail ----"
  tail -60 "$LOGS/octave-make.log"
  fail "core shared libraries were not built"
fi
ls -la "$OCTSRC"/liboctave/.libs/liboctave.so* "$OCTSRC"/libinterp/.libs/liboctinterp.so* | head -10

# ---------------------------------------------------------------------------
step install "make install DESTDIR=$STAGE"
rm -rf "$STAGE"
( cd "$OCTSRC" && make -k install DESTDIR="$STAGE" > "$LOGS/octave-install.log" 2>&1 )
echo "INSTALL_RC=$?"
I="$STAGE$OCT_PREFIX"
[ -d "$I/share/octave/$OCTVER/m" ] || { tail -40 "$LOGS/octave-install.log"; fail "installed m-files missing"; }
[ -e "$I/lib/octave/$OCTVER/liboctinterp.so" ] || { ls -la "$I/lib/octave/$OCTVER/" 2>&1 | head -20; fail "installed liboctinterp.so missing"; }
[ -e "$I/lib/octave/$OCTVER/liboctave.so" ] || fail "installed liboctave.so missing"
echo "== staged tree =="
find "$I" -maxdepth 3 -type d | sort | head -40
echo "== octave lib dir =="
ls -la "$I/lib/octave/$OCTVER/" | head -30
echo "== bin =="
ls -la "$I/bin" 2>/dev/null | head -10
echo "== include =="
ls "$I/include" 2>/dev/null | head -5; ls "$I/include/octave-$OCTVER/octave" 2>/dev/null | head -10
echo "== oct modules =="
ls "$I/lib/octave/$OCTVER/oct" 2>/dev/null | head; du -sh "$I/share/octave/$OCTVER/m" "$I/lib/octave/$OCTVER" 2>/dev/null

# ---------------------------------------------------------------------------
step audit "dynamic symbol audit of liboctave.so / liboctinterp.so"
LIBCXX_SHARED=""
for c in "$OHOS_LLVM/../lib/aarch64-linux-ohos/c++/libc++_shared.so" \
         "$OHOS_NATIVE/llvm/lib/aarch64-linux-ohos/c++/libc++_shared.so"; do
  [ -f "$c" ] && LIBCXX_SHARED="$c" && break
done
echo "LIBCXX_SHARED=${LIBCXX_SHARED:-NOT_FOUND}"
set +e
python3 "$ROOT/scripts/audit_so.py" --nm "$NM" \
  --lib "$I/lib/octave/$OCTVER/liboctave.so" \
  --lib "$I/lib/octave/$OCTVER/liboctinterp.so" \
  --system-lib "$OHOS_SYSROOT/usr/lib/aarch64-linux-ohos/libc.so" \
  ${LIBCXX_SHARED:+--system-lib "$LIBCXX_SHARED"} \
  --json "$WORK/audit_so.json" | tee "$WORK/audit_so.log" | tail -30
audit_rc=$?
echo "AUDIT_RC=$audit_rc"

# ---------------------------------------------------------------------------
step package "stage prefix tarball"
PKG="$WORK/pkg/octave-ohos"
rm -rf "$WORK/pkg"; mkdir -p "$PKG/tools/lib" "$PKG/opt"
cp -a "$STAGE$OCT_PREFIX" "$PKG/opt/octave" || fail "copy installed tree"
mkdir -p "$PKG/tools/lib"
cp -f "$PREFIX/lib/libopenblas_lapack.a" "$PREFIX/lib/libflang_rt.runtime.a" "$PKG/tools/lib/"
# shrink: drop static archives/libtool files, strip debug (dynamic symbols kept)
find "$PKG/opt/octave" \( -name '*.a' -o -name '*.la' \) -delete 2>/dev/null
find "$PKG/opt/octave" -name '*.so*' -type f -exec "$STRIP" --strip-unneeded {} + 2>/dev/null || true
# provenance
{
  echo "GNU Octave ${OCTVER} cross-build for aarch64-unknown-linux-ohos (musl)"
  echo "octave source sha256: $(sha256sum "$DL/octave-${OCTVER}.tar.gz" | cut -d' ' -f1)"
  echo "flang: $("$OHOS_FLANG" --version 2>&1 | head -1)"
  echo "openblas_lapack.a sha256: $(sha256sum "$PREFIX/lib/libopenblas_lapack.a" | cut -d' ' -f1)"
  echo "libflang_rt.runtime.a sha256: $(sha256sum "$PREFIX/lib/libflang_rt.runtime.a" | cut -d' ' -f1)"
  echo "configure log summary:"
  grep -E "^[[:space:]]*(BLAS libraries|LAPACK libraries|Fortran compiler|PCRE2|FFTW3|ZLIB)" "$LOGS/octave-cfg.log" | tail -12 || true
  echo "NEEDED / SONAME:"
  for s in "$PKG"/opt/octave/lib/octave/${OCTVER}/liboctave.so "$PKG"/opt/octave/lib/octave/${OCTVER}/liboctinterp.so; do
    echo "--- $(basename "$s")"
    "$READELF" -d "$s" | grep -E "NEEDED|SONAME|RUNPATH|RPATH" || true
  done
} > "$PKG/BUILD-INFO.txt" 2>&1
head -30 "$PKG/BUILD-INFO.txt" || true

DIST="$WORK/dist"; mkdir -p "$DIST"
TAR="$DIST/octave-ohos-prefix.tar.xz"
# -T0: multi-threaded xz; -3: fast preset (prefix is ~50-70 MB)
( cd "$WORK/pkg" && tar -I 'xz -T0 -3' -cf "$TAR" octave-ohos ) || fail "tar prefix"
ls -la "$TAR" || true
( cd "$DIST" && sha256sum octave-ohos-prefix.tar.xz | tee octave-ohos-prefix.tar.xz.sha256 ) || true
echo "PREFIX_TARBALL=$TAR"
echo "BUILD_SCRIPT_DONE rc=${audit_rc:-0}"
exit ${audit_rc:-0}
