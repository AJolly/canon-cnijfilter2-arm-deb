# canon-cnijfilter2-arm-deb

Reproducible build script that repackages Canon's official **`cnijfilter2` 5.20-1 (`amd64`)** CUPS printer driver so it can run on **ARM Linux** (`arm64` / `armhf`, such as a Raspberry Pi running Debian) using **`qemu-user`** per-process emulation — with CUPS's **native ARM USB backend**.

Built for the **Canon PIXMA MG7720** (MG7700 series), with `canonmg7500.ppd` also included by default (and `--all-ppds` to include all 18 PPDs from Canon's archive).

## Why this exists

- Canon publishes partial source code for `cnijfilter2`, but the core library (`libcnbpcnclapicom2.so`) is a **closed-source, precompiled `x86`/`x86_64` binary** — there is no native `arm64`/`armhf` build.
- Some MG7700-series setups don't cooperate cleanly with `ipp-usb` over USB, and Gutenprint's MG7720 entry is marked experimental.
- Existing tools like [Azq2/cnijfilter-arm-build](https://github.com/Azq2/cnijfilter-arm-build) target the older v1 `cnijfilter-common` driver, not `cnijfilter2`.

## How it works

This script makes **no source code modifications**. It downloads Canon's official `cnijfilter2-5.20-1-deb.tar.gz`, verifies its SHA256 checksum, and applies the same ELF relocation technique used by `cnijfilter-arm-build`:

```text
Your document (PDF / image)
  → native ARM CUPS filters         (convert to CUPS Raster)
  → rastertocanonij                 [x86_64 via qemu-user]
      → tocnpwg                     [x86_64 via qemu-user]
      → tocanonij + Canon .so       [x86_64 via qemu-user]  (Canon raster bytes)
  → native ARM CUPS usb:// backend
  → USB cable → Canon PIXMA printer
```

1. **Downloads** Canon's official `cnijfilter2-5.20-1-deb.tar.gz` and verifies SHA256 `bec7bb37ce410ea1418a52526f9f7c0e0626979819ce6f7992ef245b37da7dd3`.
2. **Fetches** `libcupsimage2:amd64` (needed by `tocnpwg`) via `apt-get download` without modifying the host system.
3. **Extracts** only the CUPS filter pipeline (`rastertocanonij`, `cmdtocanonij2`, `tocanonij`, `tocnpwg`), Canon's proprietary `libcnbpcnclapicom2.so.5.0.0` (+ SONAME symlink), maintenance `.utl` files, license notices, and selected PPDs. Canon's `cnijbe2` backend and `cnijlgmon3` monitor are omitted because CUPS's native USB backend handles hardware communication.
4. **Bundles** all required `x86_64` shared libraries and `ld-linux-x86-64.so.2` into a private directory: `/usr/lib/bjlib2/x86_64/`.
5. **Patches** each filter executable's ELF `INTERP` and `RPATH` with `patchelf` (and sets `RPATH` on bundled `.so` files) so everything resolves strictly inside `/usr/lib/bjlib2/x86_64/` and never touches ARM system libraries.
6. **Builds** an `Architecture: all` `.deb` package with a `postinst` script that uses `systemctl restart cups` (since Debian's `cups.service` does not support `reload`).
7. **Verifies** that every executable has the expected `INTERP`/`RPATH` and that all transitive `DT_NEEDED` entries across every ELF file in the package are satisfied inside `/usr/lib/bjlib2/x86_64/`.

## Building the `.deb`

Run on any **`x86_64` Debian or Ubuntu** host:

```bash
sudo apt install -y curl patchelf binutils dpkg-dev python3
chmod +x build.sh
./build.sh
```

Output is written to:

```text
dist/canon-mg7700-cnijfilter2-qemu_5.20-2_all.deb
```

### Options

- `./build.sh --all-ppds` — include all 18 PPD files from Canon's `cnijfilter2` 5.20 archive (`e460`, `e480`, `ib4000`, `ip110`, `mb2000`, `mb2300`, `mb5000`, `mb5300`, `mg2900`, `mg3600`, `mg5600`, `mg5700`, `mg6600`, `mg6800`, `mg6900`, `mg7500`, `mg7700`, `mx490`).
- `./build.sh --clean` — remove `./build` and `./dist` before building.

## Installing on Raspberry Pi (`arm64` / `armhf`)

```bash
sudo apt update

# Debian Bookworm / older Raspberry Pi OS:
sudo apt install -y cups qemu-user-static

# Debian Trixie (where qemu-user-static is split):
# sudo apt install -y cups qemu-user qemu-user-binfmt

# Install the package
sudo dpkg -i canon-mg7700-cnijfilter2-qemu_5.20-2_all.deb
```

Then plug the printer in via USB, power it on, and add it in CUPS (`http://localhost:631/admin` → **Add Printer**):

1. Select the **Canon USB** printer.
2. Choose **Canon → Canon MG7700 series Ver.5.20**.
3. Print a test page.

## Notes & Troubleshooting

- **`ipp-usb` conflicts:** If `ipp-usb` is installed and claiming the USB interface, remove it: `sudo apt remove -y ipp-usb && sudo systemctl restart cups`.
- **Reproducibility:** The resulting `.deb` embeds the `x86_64` shared libraries from the **build host** (e.g., Debian Bookworm). Inspecting `build.sh` shows every binary copy and `patchelf` call performed. The Canon tarball itself is pinned by SHA256.
- **Performance:** On a Raspberry Pi 3, rasterizing pages under `qemu-user` adds a few seconds per page compared to native execution.
- **Checking errors:** If a print job fails, inspect `/var/log/cups/error_log`.

## Licensing

- The build script and documentation in this repository are licensed under the [MIT License](LICENSE).
- **No Canon binaries or `.deb` packages are committed to this repository.** Canon's `cnijfilter2` driver and `libcnbpcnclapicom2.so` remain subject to Canon's own license (included inside the generated `.deb` under `/usr/share/doc/canon-mg7700-cnijfilter2-qemu/LICENSE-cnijfilter-5.20EN.txt`).
- Bundled Debian `x86_64` shared libraries remain subject to their respective upstream Debian licenses.
