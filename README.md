# GNU Octave 11.3.0 for OpenHarmony (arm64 / musl)

Real cross-build of the **GNU Octave 11.3.0 core interpreter** (`liboctave` + `libinterp`, no Qt GUI)
for `aarch64-unknown-linux-ohos` (OpenHarmony 5.0 / API 12, musl libc), wrapped in a C++ NAPI bridge
(`liboctave_bridge.so`) and driven from an ArkUI console workbench that evaluates Octave code and plots
the numeric result on a Canvas.

## Releases

| Release | Asset | Size | SHA-256 |
|---|---|---|---|
| [`v11.3.0-ohos`](https://github.com/tzhazuma/octave-harmonyos/releases/tag/v11.3.0-ohos) (signed HAP) | `octave-11.3.0-openharmony-arm64.hap` | 50,220,047 bytes | `a7db5d3d734a592aa656dc92c5c0d06b4944c6212f3c817cce21e97be12fb0f9` |
| [`v11.3.0-ohos`](https://github.com/tzhazuma/octave-harmonyos/releases/tag/v11.3.0-ohos) | `SHA256SUMS.txt` | 102 bytes | `d0de262ca4c4eb30e0ac828814d0a9af83ab13d4f50f6d360a57e3dcae754fce` |
| [`octave-ohos-prefix-v1`](https://github.com/tzhazuma/octave-harmonyos/releases/tag/octave-ohos-prefix-v1) (cross-build prefix) | `octave-ohos-prefix.tar.xz` | 17,288,736 bytes | `82442190052eac9a481680b6693db7bbdc293191b9e48d37ac03816bd61b5b0f` |
| [`octave-ohos-prefix-v1`](https://github.com/tzhazuma/octave-harmonyos/releases/tag/octave-ohos-prefix-v1) | `SHA256SUMS.txt` | 92 bytes | `41f7409a58a7f950dfe30b528f5d5b99567b6878e8180f04ab77905758a5f76b` |

* HAP package: `org.gnu.octave.harmonyos`, `versionName` `11.3.0`, `versionCode` `110300`, min API 12.
* HAP contents (13 entries): `ets/modules.abc`, `module.json`, `resources.index`, `pack.info`,
  `resources/rawfile/octave_runtime.zip` (10,341,419 bytes) and
  `libs/arm64-v8a/{liboctave_bridge.so (76,520), liboctinterp.so.15 (16,956,016), liboctave.so.13 (21,065,184), libc++_shared.so (1,262,104)}`.
* Prefix tarball (`octave-ohos/`): `opt/octave/` installed tree (69 MB uncompressed: `lib/octave/11.3.0`
  with `liboctave.so.13.0.2`, `liboctinterp.so.15.0.1`, `liboctmex.so`, 13 `.oct` DLD modules,
  `share/octave/11.3.0/{m,etc,doc,data,fonts,imagelib}`, 787 headers in `include/octave-11.3.0/octave`,
  `bin/octave-cli`), `tools/lib/{libopenblas_lapack.a, libflang_rt.runtime.a}`, `BUILD-INFO.txt`.

## What was built

| Piece | Detail |
|---|---|
| Upstream source | `https://ftp.gnu.org/gnu/octave/octave-11.3.0.tar.gz` (sha256 `cb589feb3cef84d134854683718c9c13e0b471ea916d0761be7a8c4e261a32d1`) — vanilla, no Octave patches |
| Target | `aarch64-unknown-linux-ohos`, musl (OpenHarmony SDK 5.0.0.71 Release / API 12, clang 15.0.4, ld.lld) |
| Fortran | LLVM/Flang 21.1.8 (host x86_64 prebuilt, llvm-project `2078da43e25a4623cab2d0d60decddf709aaea28`, `--target=aarch64-unknown-linux-ohos`) via `scripts/ohos-fc` / `scripts/ohos-f77` |
| Flang runtime | `libflang_rt.runtime.a` from `tzhazuma/ohos-fortran-toolchain` release `flang-ohos-musl-v1` (sha256 `a3732fdaef41047788559f04ef5dd46b9c572dd76475617ca209c2cca49c5768`) |
| BLAS/LAPACK | OpenBLAS 0.3.34 (ARMV8 static, sha256 `56118f008e78cba94b07e708cc580e6216471fdb88d996c79478ad36c5f14abb`) from the same bundle — it carries only OpenBLAS' C LAPACK subset (getrf/getrs/potrf/trtri/trtrs/…) and **no eigensolvers** — plus **reference LAPACK 3.12.0** (`SRC/*.f`, `SRC/*.f90`, `SRC/*.F90` = la_constants/la_xisnan/lassq/lartg/gedmd, and `INSTALL/{slamch,dlamch,sroundup_lwork,droundup_lwork}.f`; 2,051 objects) cross-compiled with Flang 21 for OHOS into `liblapack_ohos.a` (12.9 MB) and linked ahead of OpenBLAS with `-Wl,--allow-multiple-definition` |
| Other deps (static, cross-built on the runner) | zlib 1.3.1, PCRE2 10.44 (8/16/32-bit, UTF), FFTW 3.3.10 (double **and** `--enable-float` single precision `libfftw3f.a`), fast_float 6.1.6 (header-only; OHOS libc++ `std::from_chars` for double is not detected, so Octave uses fast_float) |
| Compiler-rt helpers | `libclang_rt.builtins.a` from the OHOS clang 15 resource dir is added explicitly to `LIBS` so `__addtf3`, `__divdc3`, `__multf3`, `__powidf2`, … (long double / complex helpers used by liboctave) are embedded in `liboctave.so` |
| Octave configure | `--host=aarch64-unknown-linux-ohos --prefix=/opt/octave --disable-gui --without-qt --without-x --disable-java --disable-openmp --disable-docs --disable-readline --without-fltk --disable-rapidjson --without-{openssl,curl,hdf5,sundials,spqr,amd,ccolamd,colamd,cholmod,cxsparse,umfpack,suitesparseconfig,freetype,fontconfig,opengl,magick,portaudio,sndfile,alsa,wayland-client,qrupdate,arpack,glpk,qhull_r} --enable-link-all-dependencies --enable-fortran-calling-convention=gfortran --with-blas=… --with-lapack=… --with-z=… --with-pcre2=… --with-fftw3=… --with-fftw3f=… --disable-fftw-threads ac_cv_f77_libs=… ac_cv_func_dlopen=yes` |
| Autotools tweaks | FFTW 3.3.10 / PCRE2 `config.sub` refreshed from Octave's newer `build-aux/` so `--host=aarch64-unknown-linux-ohos` is accepted; `ohos-f77` strips `-fexceptions` / `-fvisibility=hidden` that Octave's configure injects and LLVM Flang rejects |
| Runtime root | `OCTAVE_HOME` / `OCTAVE_EXEC_HOME` point at `<filesDir>/octave` (relocatable; `/opt/octave` is only the compile-time default) |

`liboctave.so.13` and `liboctinterp.so.15` statically embed zlib, PCRE2, FFTW3/FFTW3F, OpenBLAS, reference
LAPACK, the Flang runtime and compiler-rt builtins. Their only `NEEDED` entries are `libc.so` and
`libc++_shared.so`.

## CI workflows

1. `.github/workflows/build-octave-deps.yml` — `workflow_dispatch` (300 min timeout). Restores the OHOS
   SDK + CLT and LLVM Flang 21.1.8 caches and a **fixed-key Octave prefix cache**
   (`octave-ohos-prefix-v11-3-0`, path `_work/pkg/octave-ohos`) so a rebuild is skipped when the prefix
   is cached. On a cache miss it downloads Octave 11.3.0, FFTW, zlib, PCRE2, fast_float, LAPACK 3.12 and
   the Flang runtime bundle on the runner, cross-builds the deps + LAPACK, configures and builds Octave
   (`make -j6 -k` + `make -k install DESTDIR=…`, ccache-backed), audits dynamic symbols of
   `liboctave.so` / `liboctinterp.so` with `scripts/audit_so.py` (`AUDIT_OK missing=0`), packs
   `octave-ohos-prefix.tar.xz` (multi-threaded xz), publishes `octave-ohos-prefix-v1` with
   `SHA256SUMS.txt`, and uploads logs + tarball as artifacts. The last run (`51654781175`) succeeded.
2. `.github/workflows/build-octave-hap.yml` — `workflow_dispatch` (120 min timeout). Downloads the
   prefix release (verifying `SHA256SUMS.txt`), stages headers + `liboctave.so.13` / `liboctinterp.so.15`
   / `libc++_shared.so` into `app/entry/libs/arm64-v8a`, zips `share/octave/11.3.0` + `lib/octave/11.3.0/oct`
   into `rawfile/octave_runtime.zip`, runs a direct clang++ bridge compile/link smoke test, builds the
   HAP with `hvigorw assembleHap` (CMake compiles `napi_init.cpp` against the Octave headers and links
   `liboctinterp`/`liboctave` via link options with `RUNPATH=$ORIGIN`), signs with `hap-sign-tool.jar` +
   the public OpenHarmony debug materials (`scripts/ohos_sign.py`, `verify-app success`), audits the
   packaged libs with `scripts/check_needed.py` (`NEEDED_CLOSURE_OK`, required symbols found), and
   publishes `v11.3.0-ohos` with the HAP + `SHA256SUMS.txt`. The last run (`51660903149`) succeeded.

## NAPI bridge + ArkUI app

* `app/entry/src/main/cpp/napi_init.cpp` — exports `initBridge(filesDir)`, `eval(code)`, `reset()`,
  `version()`. `initBridge` sets `OCTAVE_HOME`/`OCTAVE_EXEC_HOME`/`HOME`/`TMPDIR`/`LD_LIBRARY_PATH`,
  constructs `octave::cli_application` + `octave::interpreter` with
  `--no-gui --quiet --no-history --no-window-system --no-line-editing --no-init-all` and calls
  `interpreter::initialize()`. `eval` calls the builtin `evalc` through `interpreter::feval`
  (capturing `octave_stdout` / `std::cerr`), catches `octave::execution_exception`, and converts the
  returned `octave_value` (real / complex / logical / string) to JSON
  `{ok, kind, output, value, error, rows, cols, complex, truncated, has_matrix, data[…], imag[…], elapsed_ms}`.
* `app/entry/src/main/ets/pages/Index.ets` — ArkUI workbench: horizontal example chips (`2+2`, `A\b`
  solve, `eig([2 1; 1 2])`, `fft`, `magic(5)`, `det(magic(4))`, `sin/cos` plot, `exp*sin` decay, stats,
  `polyfit`, `cond(hilb(6))`, `sqrt(2), pi`), command input with Run, scrollable console (echoed
  command, captured output, `= value`, red error, timing/size meta), a `Canvas` plot panel that draws
  the real numeric result (single vector or up to 6 matrix columns, auto-scaled y axis, grid, zero line,
  point count), a multi-line `.m` script editor with **Run Script**, recent-command chips, `clear` and
  `reset interp`. On first launch it unzips `rawfile/octave_runtime.zip` into `filesDir/octave` using
  `@ohos.resourceManager` + `@ohos.file.fs` + `@ohos.zlib` (marker check `share/octave/11.3.0/m/version.m`)
  and runs a `version` self-test through the real interpreter.

## Verification performed

CI (run `51660903149`): `SIGNED_AND_VERIFIED_OK` (`verify-app success`), `NEEDED_CLOSURE_OK`
(0 missing `NEEDED`), required symbols `eval_string`, `interpreter`, `octave_value`, `dgetrf_`,
`dgesvd_`, `sgemm_` found, all 4 libs `ELF64` + `AArch64` + `DYN`.

Local re-verification of the **published** asset (downloaded back from the `v11.3.0-ohos` release via
`curl -C -` through the proxy, Java 21 `hap-sign-tool.jar` from the local OHOS SDK 12):

```
downloaded octave-11.3.0-openharmony-arm64.hap: 50220047 bytes (api size 50220047)
local sha256 : a7db5d3d734a592aa656dc92c5c0d06b4944c6212f3c817cce21e97be12fb0f9
api digest   : a7db5d3d734a592aa656dc92c5c0d06b4944c6212f3c817cce21e97be12fb0f9
SHA256SUMS.txt: a7db5d3d734a592aa656dc92c5c0d06b4944c6212f3c817cce21e97be12fb0f9  octave-11.3.0-openharmony-arm64.hap
SHA256_OK size=50220047 digest=… sums=ok
verify-app success
hap entries: 13; ets/modules.abc True; module.json True; resources.index True
libs/arm64-v8a: libc++_shared.so, liboctave.so.13, liboctave_bridge.so, liboctinterp.so.15
module: entry  bundle: org.gnu.octave.harmonyos  versionName: 11.3.0  versionCode: 110300
rawfile: resources/rawfile/octave_runtime.zip 10341419 bytes
ELF64_AARCH64 OK (4/4 libs)
NEEDED closure:
  libc++_shared.so     NEEDED=[libc.so]
  liboctave.so.13      NEEDED=[libc++_shared.so, libc.so]
  liboctinterp.so.15   NEEDED=[liboctave.so.13, libc++_shared.so, libc.so]
  liboctave_bridge.so  NEEDED=[liboctinterp.so.15, liboctave.so.13, libace_napi.z.so, libhilog_ndk.z.so, libc++_shared.so, libc.so]  RUNPATH=$ORIGIN
  -> 0 missing (everything bundled in libs/arm64-v8a or an OpenHarmony system library)
real Octave / LAPACK symbols in the dynamic symbol tables:
  eval_string, interpreter, octave_value, dgetrf_, dgesvd_, dgeqp3_, cheev_, sgemm_, dgemm_ : FOUND
  liboctave.so.13    23645 dynamic defined symbols (10896 octave-ish, 27 BLAS/LAPACK)
  liboctinterp.so.15 12780 dynamic defined symbols (12367 octave-ish)
  liboctave_bridge.so   39 dynamic defined symbols (NAPI module registration)
  libc++_shared.so    2357 dynamic defined symbols
  TOTAL 38821; FINAL_RESULT PASS
```

## Honest limits

* **Not run on a physical device or emulator** — no OpenHarmony device was available in this
  environment. Everything above is static verification: signature (`verify-app`), ELF64 AArch64 headers,
  `NEEDED` closure, dynamic-symbol audit, and a link-time smoke compile of the NAPI bridge. The first
  launch self-test (`version`) and the ArkUI flows are untested at runtime.
* **No Qt GUI** — `--disable-gui --without-qt`; the app is an ArkUI console + Canvas workbench around
  the real non-interactive interpreter.
* Disabled Octave features in this build: Java, OpenMP, HDF5, curl, OpenSSL, Sundials, SuiteSparse
  (UMFPACK/CHOLMOD/…), ARPACK, qrupdate, GLPK, Qhull, Magick, audio/portaudio/sndfile, readline, docs,
  rapidjson. (`fft`, `eig`, `svd`, `\`, `lu`, `qr`, `chol`, `det`, `cond`, `polyfit`, `mean/std`, `magic`
  etc. are core builtins and do not depend on the disabled libraries.)
* The runtime zip bundles the 13 optional `.oct` DLD modules (`fftw.oct`, `__ode15__.oct`, `__glpk__.oct`,
  `convhulln.oct`, audio, fltk/gnuplot init) plus `oct/` `PKG_ADD`; most correspond to disabled features.
  Loading a `.oct` via `dlopen` on device also depends on musl resolving `liboctave.so.13` /
  `liboctinterp.so.15` for a module whose own `RUNPATH` is the compile-time `/opt/octave/…` (the bridge
  sets `LD_LIBRARY_PATH` to its own directory after process start; musl may have already parsed the
  environment). Builtin core functions do not use `dlopen`.
* `liboctinterp.so.15` carries a harmless `RUNPATH=/opt/octave/lib/octave/11.3.0` (libtool); the bridge's
  `RUNPATH=$ORIGIN` and its direct `NEEDED` on both Octave libs make the closure self-contained.
* The reference LAPACK build duplicates the small set of routines also present in OpenBLAS' C LAPACK
  subset; `-Wl,--allow-multiple-definition` resolves that in favour of reference LAPACK. `dgesv_` is
  not exported in the dynamic symbol table (it is resolved statically inside `liboctave.so.13`);
  exported LAPACK/BLAS symbols such as `dgetrf_`, `dgesvd_`, `dgeqp3_`, `cheev_`, `sgemm_`, `dgemm_`
  are present and were used for the symbol audit.
* The HAP is signed with the **public OpenHarmony debug materials** included in this repo (`signing/`);
  that profile is for development/sideloading with the OpenHarmony public CA, not for AppGallery
  distribution.
* M-file / runtime data: `octave_runtime.zip` (10.3 MB) contains the whole installed `share/octave/11.3.0`
  tree (m-files 8.8 MB, etc 7.9 MB, doc 5.6 MB, fonts 2.8 MB) plus `oct/` (360 KB); it is extracted on
  first launch.

## Repository layout

```
.github/workflows/build-octave-deps.yml   cross-build Octave core -> octave-ohos-prefix release (+ fixed-key prefix cache)
.github/workflows/build-octave-hap.yml    bridge + ArkUI -> signed .hap release v11.3.0-ohos
scripts/build-octave-ohos.sh              deps + LAPACK + Octave configure/make/install/audit/package
scripts/ohos-fc, scripts/ohos-f77         Flang 21 + OHOS clang/lld Fortran drivers (strip gfortran-only flags)
scripts/audit_so.py                       dynamic symbol audit (non-weak undefined symbols vs providers)
scripts/check_needed.py                   HAP NEEDED closure + ELF + symbol audit
scripts/setup_ohos_toolchain.py           OHOS SDK 5.0.0.71 + command-line-tools downloader
scripts/ohos_sign.py                      offline HAP signing + verify-app (hap-sign-tool.jar)
signing/                                  public OpenHarmony debug signing materials
app/                                      ArkUI app (napi_init.cpp, CMakeLists.txt, Index.ets, module config)
```
