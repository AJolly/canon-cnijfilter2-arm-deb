#!/usr/bin/env bash
set -euo pipefail

# Reproducible repackager for Canon's official cnijfilter2 (5.20-1, amd64)
# CUPS filter pipeline so it runs on ARM Linux (arm64/armhf) via qemu-user.
#
# There are NO source code modifications — Canon does not publish source for
# libcnbpcnclapicom2.so. This script only:
#   1. Downloads Canon's official cnijfilter2 tarball and verifies SHA256.
#   2. Bundles required x86_64 shared libraries into /usr/lib/bjlib2/x86_64.
#   3. Patches ELF INTERP/RPATH with patchelf to use those bundled libraries.
#   4. Builds an Architecture: all .deb for CUPS + qemu-user.

CANON_URL="${CANON_URL:-http://gdlp01.c-wss.com/gds/2/0100006902/01/cnijfilter2-5.20-1-deb.tar.gz}"
CANON_SHA256="bec7bb37ce410ea1418a52526f9f7c0e0626979819ce6f7992ef245b37da7dd3"
CANON_TARBALL="cnijfilter2-5.20-1-deb.tar.gz"
CANON_DEB_REL="cnijfilter2-5.20-1-deb/packages/cnijfilter2_5.20-1_amd64.deb"

PKG_NAME="canon-mg7700-cnijfilter2-qemu"
PKG_VER="5.20-2"
LIBDIR="/usr/lib/bjlib2/x86_64"
INTERP="$LIBDIR/ld-linux-x86-64.so.2"

INCLUDE_ALL_PPDS=0
CLEAN=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --all-ppds    Include all 18 PPDs from Canon's cnijfilter2 5.20 archive
                (default: only canonmg7700.ppd and canonmg7500.ppd).
  --clean       Remove ./build and ./dist before building.
  -h, --help    Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all-ppds) INCLUDE_ALL_PPDS=1; shift ;;
    --clean) CLEAN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DL_DIR="$BUILD_DIR/downloads"
EXTRACTED="$BUILD_DIR/extracted"
CUPSIMG_DIR="$BUILD_DIR/cupsimage"
STAGE="$BUILD_DIR/${PKG_NAME}_${PKG_VER}_all"
DIST_DIR="$ROOT_DIR/dist"
OUT_DEB="$DIST_DIR/${PKG_NAME}_${PKG_VER}_all.deb"

if [[ "$CLEAN" -eq 1 ]]; then
  rm -rf "$BUILD_DIR" "$DIST_DIR"
fi

# --- Preflight checks ---
if [[ "$(uname -m)" != "x86_64" ]]; then
  echo "ERROR: This build script must run on an x86_64 Debian/Ubuntu host (detected: $(uname -m))." >&2
  exit 1
fi

for tool in curl tar dpkg-deb patchelf readelf ldd sha256sum apt-get python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: Missing required tool: $tool" >&2
    exit 1
  fi
done

mkdir -p "$DL_DIR" "$DIST_DIR"
rm -rf "$EXTRACTED" "$CUPSIMG_DIR" "$STAGE"

# --- 1. Download & verify Canon cnijfilter2 tarball ---
if [[ ! -f "$DL_DIR/$CANON_TARBALL" ]]; then
  echo "[1/6] Downloading Canon cnijfilter2 5.20-1..."
  curl -fSL -o "$DL_DIR/$CANON_TARBALL" "$CANON_URL"
else
  echo "[1/6] Using cached $DL_DIR/$CANON_TARBALL"
fi

echo "[2/6] Verifying SHA256 checksum of $CANON_TARBALL..."
echo "$CANON_SHA256  $DL_DIR/$CANON_TARBALL" | sha256sum -c -

# --- 2. Extract Canon amd64 .deb & download libcupsimage2t64 (amd64) ---
echo "[3/6] Extracting Canon amd64 driver and fetching libcupsimage2t64..."
tar -xzf "$DL_DIR/$CANON_TARBALL" -C "$BUILD_DIR" "$CANON_DEB_REL"
mkdir -p "$EXTRACTED" "$CUPSIMG_DIR"
dpkg-deb -x "$BUILD_DIR/$CANON_DEB_REL" "$EXTRACTED"

if ! ls "$DL_DIR"/libcupsimage2t64_*_amd64.deb >/dev/null 2>&1; then
  (cd "$DL_DIR" && apt-get download libcupsimage2t64:amd64)
fi
CUPSIMG_DEB="$(ls -1 "$DL_DIR"/libcupsimage2t64_*_amd64.deb | tail -n 1)"
dpkg-deb -x "$CUPSIMG_DEB" "$CUPSIMG_DIR"

# --- 3. Stage package contents ---
echo "[4/6] Staging binaries, PPDs, and bundling x86_64 shared libraries..."
mkdir -p \
  "$STAGE/DEBIAN" \
  "$STAGE$LIBDIR" \
  "$STAGE/usr/bin" \
  "$STAGE/usr/lib/cups/filter" \
  "$STAGE/usr/share/cmdtocanonij2" \
  "$STAGE/usr/share/ppd/canon-cnijfilter2" \
  "$STAGE/usr/share/doc/$PKG_NAME"

# CUPS filters and helper binaries invoked by canonmg7700.ppd
cp -a "$EXTRACTED/usr/lib/cups/filter/rastertocanonij" "$STAGE/usr/lib/cups/filter/"
cp -a "$EXTRACTED/usr/lib/cups/filter/cmdtocanonij2"   "$STAGE/usr/lib/cups/filter/"
cp -a "$EXTRACTED/usr/bin/tocanonij"                   "$STAGE/usr/bin/"
cp -a "$EXTRACTED/usr/bin/tocnpwg"                     "$STAGE/usr/bin/"
chmod 0755 "$STAGE/usr/lib/cups/filter/"* "$STAGE/usr/bin/"*

# Canon proprietary shared library (+ SONAME symlink expected by dlopen)
cp -a "$EXTRACTED/usr/lib/libcnbpcnclapicom2.so.5.0.0" "$STAGE$LIBDIR/"
ln -sf libcnbpcnclapicom2.so.5.0.0 "$STAGE$LIBDIR/libcnbpcnclapicom2.so"

# Maintenance utility data files
cp -a "$EXTRACTED/usr/share/cmdtocanonij2/"* "$STAGE/usr/share/cmdtocanonij2/"

# PPDs
if [[ "$INCLUDE_ALL_PPDS" -eq 1 ]]; then
  echo "      Including all 18 PPDs from Canon archive."
  cp -a "$EXTRACTED/usr/share/ppd/"*.ppd "$STAGE/usr/share/ppd/canon-cnijfilter2/"
else
  echo "      Including canonmg7700.ppd and canonmg7500.ppd."
  cp -a "$EXTRACTED/usr/share/ppd/canonmg7700.ppd" "$STAGE/usr/share/ppd/canon-cnijfilter2/"
  cp -a "$EXTRACTED/usr/share/ppd/canonmg7500.ppd" "$STAGE/usr/share/ppd/canon-cnijfilter2/"
fi

# Canon license and copyright notices
cp -a "$EXTRACTED/usr/share/doc/cnijfilter2/LICENSE-cnijfilter-5.20EN.txt" "$STAGE/usr/share/doc/$PKG_NAME/"
cp -a "$EXTRACTED/usr/share/doc/cnijfilter2/copyright" "$STAGE/usr/share/doc/$PKG_NAME/"

# libcupsimage.so.2 (required by tocnpwg)
cp -L "$CUPSIMG_DIR/usr/lib/x86_64-linux-gnu/libcupsimage.so.2" "$STAGE$LIBDIR/"

# Recursively collect all required x86_64 shared libraries via ldd
SEARCH_PATH="$EXTRACTED/usr/lib:$CUPSIMG_DIR/usr/lib/x86_64-linux-gnu"
collect_libs() {
  local target="$1"
  LD_LIBRARY_PATH="$SEARCH_PATH" ldd "$target" 2>/dev/null | while read -r line; do
    if [[ "$line" == *"=> /"* ]]; then
      local path
      path="$(echo "$line" | awk '{print $3}')"
      if [[ -f "$path" ]]; then
        local base
        base="$(basename "$path")"
        if [[ ! -e "$STAGE$LIBDIR/$base" ]]; then
          cp -L "$path" "$STAGE$LIBDIR/$base"
        fi
      fi
    elif [[ "$line" == /lib*ld-linux* ]]; then
      local path
      path="$(echo "$line" | awk '{print $1}')"
      if [[ -f "$path" ]]; then
        cp -L "$path" "$STAGE$LIBDIR/ld-linux-x86-64.so.2"
      fi
    fi
  done
}

for bin in \
  "$STAGE/usr/lib/cups/filter/rastertocanonij" \
  "$STAGE/usr/lib/cups/filter/cmdtocanonij2" \
  "$STAGE/usr/bin/tocanonij" \
  "$STAGE/usr/bin/tocnpwg" \
  "$STAGE$LIBDIR/libcnbpcnclapicom2.so.5.0.0" \
  "$STAGE$LIBDIR/libcupsimage.so.2"; do
  collect_libs "$bin"
done

chmod 0755 "$STAGE$LIBDIR/ld-linux-x86-64.so.2"

# --- 4. Patch ELF interpreter and RPATH ---
echo "[5/6] Patching ELF INTERP and RPATH with patchelf..."
for bin in \
  "$STAGE/usr/lib/cups/filter/rastertocanonij" \
  "$STAGE/usr/lib/cups/filter/cmdtocanonij2" \
  "$STAGE/usr/bin/tocanonij" \
  "$STAGE/usr/bin/tocnpwg"; do
  patchelf --set-interpreter "$INTERP" --force-rpath --set-rpath "$LIBDIR" "$bin"
done

for so in "$STAGE$LIBDIR/"*.so*; do
  [[ -L "$so" ]] && continue
  base="$(basename "$so")"
  [[ "$base" == "ld-linux-x86-64.so.2" ]] && continue
  patchelf --force-rpath --set-rpath "$LIBDIR" "$so"
done

# --- 5. Write Debian package metadata & build .deb ---
cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG_NAME
Version: $PKG_VER
Section: utils
Priority: optional
Architecture: all
Depends: cups, qemu-user-static | qemu-user
Recommends: qemu-user-binfmt | qemu-user-static
Maintainer: Local Build <root@localhost>
Description: Canon PIXMA MG7700/MG7500 series cnijfilter2 driver (x86_64 bundled for ARM via qemu-user)
 Repackages Canon's official cnijfilter2 5.20 amd64 CUPS filters
 (rastertocanonij, cmdtocanonij2, tocanonij, tocnpwg), proprietary
 libcnbpcnclapicom2.so, and required x86_64 shared libraries in
 $LIBDIR with patched ELF interpreter/RPATH.
 Designed to run on arm64/armhf Debian (e.g. Raspberry Pi) using
 qemu-user-static / qemu-user-binfmt with CUPS's native USB backend.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
  if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet cups; then
    systemctl restart cups || true
  fi
fi
exit 0
EOF
chmod 0755 "$STAGE/DEBIAN/postinst"

echo "[6/6] Building and verifying $OUT_DEB..."
dpkg-deb --root-owner-group --build "$STAGE" "$OUT_DEB"

# --- 6. Verify ELF headers & transitive DT_NEEDED closure ---
python3 - "$STAGE" "$LIBDIR" "$INTERP" <<'PY'
import os, subprocess, sys

stage, libdir_abs, expected_interp = sys.argv[1:4]
libdir = os.path.join(stage, libdir_abs.lstrip("/"))
present = set(os.listdir(libdir))

executables = [
    os.path.join(stage, "usr/lib/cups/filter/rastertocanonij"),
    os.path.join(stage, "usr/lib/cups/filter/cmdtocanonij2"),
    os.path.join(stage, "usr/bin/tocanonij"),
    os.path.join(stage, "usr/bin/tocnpwg"),
]

for exe in executables:
    interp = subprocess.check_output(["patchelf", "--print-interpreter", exe], text=True).strip()
    rpath = subprocess.check_output(["patchelf", "--print-rpath", exe], text=True).strip()
    if interp != expected_interp:
        raise SystemExit(f"ERROR: {exe} has INTERP={interp}, expected {expected_interp}")
    if rpath != libdir_abs:
        raise SystemExit(f"ERROR: {exe} has RPATH={rpath}, expected {libdir_abs}")

targets = list(executables)
for name in sorted(present):
    if ".so" in name:
        p = os.path.join(libdir, name)
        if not os.path.islink(p):
            targets.append(p)

missing = {}
for t in targets:
    out = subprocess.check_output(["readelf", "-d", t], text=True)
    for line in out.splitlines():
        if "(NEEDED)" in line:
            so = line.split("[")[1].split("]")[0]
            if so not in present:
                missing.setdefault(t, []).append(so)

if missing:
    raise SystemExit(f"ERROR: Unsatisfied DT_NEEDED entries: {missing}")

print(f"Verified: {len(targets)} ELF files, all DT_NEEDED satisfied ({len(present)} entries in {libdir_abs}).")
PY

echo
ls -lh "$OUT_DEB"
sha256sum "$OUT_DEB"
