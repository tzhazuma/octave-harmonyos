# GNU Octave 11.3.0 for OpenHarmony (arm64 / musl)

Real cross-build of the **GNU Octave 11.3.0 core interpreter** (`liboctave` + `libinterp`, no Qt GUI) for
`aarch64-unknown-linux-ohos` (OpenHarmony 5.0 / API 12, musl libc), wrapped in a C++ NAPI bridge
(`liboctave_bridge.so`) and driven from an ArkUI console workbench that evaluates Octave code and
plots the numeric result on a Canvas.

* **Signed HAP release**: <https://github.com/tzhazuma/octave-harmonyos/releases/tag/v11.3.0-ohos>
* **Cross-build prefix release** (reusable libs + headers + m-files): <https://github.com/tzhazuma/octave-harmonyos/releases/tag/octave-ohos-prefix-v1>

## What was built

| Piece | Detail |
|---|---|
| Upstream source | `https://ftp.gnu.org/gnu/octave/octave-11.3.0.tar.gz` (sha256 `cb589feb3cef84d134854683718c9c13e0b471ea916d0761be7a8c4e261a32d1`) — vanilla, no Octave patches |
| Target | `aarch64-unknown-linux-ohos`, musl (OpenHarmony SDK 5.0.0.71 Release / API 12, clang 15.0.4, ld.lld) |
| Fortran | LLVM/Flang 21.1.8 (host x86_64 prebuilt, `--target=aarch64-unknown-linux-ohos`) via `scripts/ohos-fc` / `scripts/ohos-f77` |
| BLAS / LAPACK | OpenBLAS 0.3.34 static from `tzhazuma/ohos-fortran-toolchain` release `flang-ohos-musl-v1` (has only OpenBLAS' C LAPACK subset) **plus reference LAPACK 3.12.0** (`SRC/*.f`, `*.f90`, `*.F90` + `INSTALL/{slamch,dlamch,sroundup_lwork}.f`) cross-compiled with Flang 21 for OHOS into `liblapack_ohos.a` |
| Other deps (static, cross-built) | zlib 1.3.1, PCRE2 10.44 (8/16/32-bit), FFTW 3.3.10 (double + `--enable-float` single), fast_float 6.1.6 (header-only) |
| Octave configure | `--host=aarch64-unknown-linux-ohos --prefix=/opt/octave --disable-gui --without-qt --without-x --disable-java --disable-openmp --disable-docs --disable-readline --without-fltk --disable-rapidjson --without-{openssl,curl,hdf5,sundials,spqr,amd,ccolamd,colamd,cholmod,cxsparse,umfpack,suitesparseconfig,freetype,fontconfig,opengl,magick,portaudio,sndfile,alsa,wayland-client,qrupdate,arpack,glpk,qhull_r} --enable-link-all-dependencies --enable-fortran-calling-convention=gfortran --with-blas=… --with-lapack=… --with-z=… --with-pcre2=… --with-fftw3=… --with-fftw3f=… --disable-fftw-threads` |
| Runtime root | `OCTAVE_HOME` / `OCTAVE_EXEC_HOME` point at the app `filesDir/octave` (relocatable; `--prefix=/opt/octave` is only the compile-time default) |

`liboctave.so` and `liboctinterp.so` statically embed zlib, PCRE2, FFTW3, OpenBLAS, reference LAPACK
and the Flang runtime, so at runtime only `libc.so` / `libc++_shared.so` are needed from outside.

## CI workflows

1. `.github/workflows/build-octave-deps.yml` — `workflow_dispatch` (300 min timeout). Downloads Octave,
   FFTW, zlib, PCRE2, fast_float, LAPACK 3.12 and LLVM Flang 21.1.8 **on the runner**; sets up the
   OpenHarmony SDK + command-line tools; cross-builds the deps, configures and builds Octave 11.3.0
   (`make -j6 -k` + `make -k install DESTDIR=…`), audits dynamic symbols of `liboctave.so` /
   `liboctinterp.so` (`scripts/audit_so.py`), packs `octave-ohos-prefix.tar.xz` and publishes it to
   release `octave-ohos-prefix-v1` with `SHA256SUMS.txt`.
2. `.github/workflows/build-octave-hap.yml` — `workflow_dispatch` (120 min timeout). Downloads the
   prefix release, stages headers + `liboctave.so.<soname>` / `liboctinterp.so.<soname>` +
   `libc++_shared.so` into `app/entry/libs/arm64-v8a`, zips `share/octave/11.3.0` (+ `oct/` DLD
   modules if built) into `rawfile/octave_runtime.zip`, builds the HAP with `hvigorw assembleHap`
   (CMake compiles `napi_init.cpp` against the Octave headers and links `liboctave`/`liboctinterp`
   with `RUNPATH=$ORIGIN`), signs with `hap-sign-tool.jar` and the public OpenHarmony debug materials
   (`scripts/ohos_sign.py`), runs `verify-app`, audits the NEEDED closure + Octave symbols with
   `scripts/check_needed.py`, and publishes `v11.3.0-ohos` with
   `octave-11.3.0-openharmony-arm64.hap` + `SHA256SUMS.txt`.

## NAPI bridge + ArkUI app

* `app/entry/src/main/cpp/napi_init.cpp` — `initBridge(filesDir)`, `eval(code)`, `reset()`, `version()`.
  `initBridge` sets `OCTAVE_HOME`/`HOME`/`TMPDIR`/`LD_LIBRARY_PATH`, constructs
  `octave::cli_application` + `octave::interpreter` and calls `initialize()`. `eval` calls the builtin
  `evalc` through `interpreter::feval` (so `octave_stdout`/`std::cerr` are captured), then converts the
  returned `octave_value` (real / complex / logical / string) to JSON `{ok, output, value, rows, cols,
  data[…], imag[…], truncated, elapsed_ms}` for real-time plotting.
* `app/entry/src/main/ets/pages/Index.ets` — ArkUI workbench: example chips (`2+2`, `A\b`, `eig`,
  `fft`, `magic(5)`, `det`, `sin/cos` plot, `exp*sin` decay, `stats`, `polyfit`, `cond(hilb(6))`),
  command input, scrollable console log (output + value + error + timing), a `Canvas` plot panel that
  draws the real numeric result (single vector or up to 6 matrix columns with auto-scaled axes/grid),
  a multi-line `.m` script editor with **Run Script**, recent-command chips, `clear` and
  `reset interp`. On first launch it unzips `rawfile/octave_runtime.zip` into `filesDir/octave` with
  `@ohos.zlib` and runs a `version` self-test.

## Verification performed

* CI: `verify-app success` on the signed HAP; `NEEDED_CLOSURE_OK` (every `NEEDED` of every `.so` in
  `libs/arm64-v8a` is bundled or an OpenHarmony system library); ELF64 AArch64 DYN for all libs;
  dynamic symbols `eval_string`, `interpreter`, `octave_value`, `dgesv_`, `dgetrf_`, `sgemm_` present.

RELEASE_VERIFICATION_PLACEHOLDER

## Honest limits

* **Not run on a physical device or emulator** (no OpenHarmony device available in this
  environment). Static verification only: signature, ELF64 AArch64 headers, `NEEDED` closure,
  symbol audit.
* **No Qt GUI** — the app is an ArkUI console + Canvas plot workbench around the real CLI interpreter;
  `--disable-gui --without-qt`.
* Disabled Octave features in this build: Java, OpenMP, HDF5, curl, OpenSSL, Sundials, SuiteSparse
  (UMFPACK/CHOLMOD/…), ARPACK, qrupdate, GLPK, Qhull, audio/portaudio/sndfile, Magick, readline,
  docs, rapidjson.
* The HAP is signed with the **public OpenHarmony debug materials** included in this repo
  (`signing/`); such a profile is for development/sideloading with the OpenHarmony public CA, not for
  AppGallery distribution.
* The reference LAPACK build duplicates the small set of routines also present in OpenBLAS'
  C LAPACK subset; `-Wl,--allow-multiple-definition` resolves that in favour of reference LAPACK.

## Repository layout

```
.github/workflows/build-octave-deps.yml   cross-build Octave core -> octave-ohos-prefix release
.github/workflows/build-octave-hap.yml    bridge + ArkUI -> signed .hap release
scripts/build-octave-ohos.sh              deps + Octave configure/make/install/package
scripts/ohos-fc, scripts/ohos-f77         Flang 21 + OHOS clang/lld Fortran drivers
scripts/audit_so.py                       dynamic symbol audit (missing providers)
scripts/check_needed.py                   HAP NEEDED closure + ELF/symbol audit
scripts/setup_ohos_toolchain.py           OHOS SDK + CLT downloader
scripts/ohos_sign.py                      offline HAP signing + verify-app
signing/                                  public OpenHarmony debug signing materials
app/                                      ArkUI app (NAPI bridge + workbench)
```
