# RedPanda Kernel — Xiaomi Rodin (Linux 6.18 LTS)

[![Kernel](https://img.shields.io/badge/kernel-6.18.x_LTS-blue)](https://kernel.org)
[![Base](https://img.shields.io/badge/base-AOSP%20android17--6.18--lts-blue)](https://android.googlesource.com/kernel/common/+/refs/heads/android17-6.18-lts)
[![Vendor](https://img.shields.io/badge/vendor-MiCode%20bsp--rodin--v--oss-orange)](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/tree/bsp-rodin-v-oss)
[![Modules](https://img.shields.io/badge/modules-Loadable%20.ko-purple)](#architecture-overview-for-developers)
[![License](https://img.shields.io/badge/license-GPL--2.0-lightgrey)](LICENSES)

This repository (`main`) brings full **Linux 6.18 LTS** (AOSP `android17-6.18-lts`) kernel support to Xiaomi **rodin** devices (Redmi Turbo 4 / POCO X7 Pro, MediaTek MT6899 / Dimensity 8400-Ultra), forward-ported from Xiaomi's official 6.6 OSS baseline [`bsp-rodin-v-oss`](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/tree/bsp-rodin-v-oss).

This kernel compiles the MT6899 and Xiaomi vendor driver stack as **loadable `.ko` modules (`=m`)**, keeping `Image.lz4` (~27 MiB) and `vmlinux` (~52.6 MiB) compact for HyperOS and AOSP.

---

## Important Notes

> [!IMPORTANT]
> - **Do not flash a raw `boot.img` alone.** Linux 6.18 requires matching 6.18 `.ko` modules across `boot`, `vendor_boot`, and `vendor_dlkm`. Always install using a complete AnyKernel3 package that repacks and verifies all three partitions together.
> - **Back up `boot`, `vendor_boot`, and `vendor_dlkm`** before flashing, especially when switching between 6.6 and 6.18 kernels.

---

## Supported Devices & Status

| Kernel Version | `6.18.xx-RedPanda-g<hash>-4k` |
|---|---|

| Device | Codename | OS | Status |
|---|---|---|---|
| Redmi Turbo 4 | `rodin` | AOSP / HyperOS (Android 16 / 17) | Beta |
| POCO X7 Pro | `rodin` | AOSP / HyperOS (Android 16 / 17) | Beta |

> **Note:** Both Redmi Turbo 4 and POCO X7 Pro share the same `rodin` kernel source. This 6.18 line is actively tested — bug reports with `dmesg` / `logcat` / pstore logs are welcome in [Issues](https://github.com/Artecxyz/kernel_common/issues).

---

## Features

### Kernel Baseline & Hardware Support

- **Linux 6.18 LTS**: based on AOSP `android17-6.18-lts` (4K page size)
- **Full vendor driver stack (~519 `.ko` modules, 0 circular deps)**: complete forward-port of MT6899 and Xiaomi peripheral drivers (DRM display, touch, fast charging, audio, ISP8 camera, Mali-G720 GPU, gen4m WLAN, Bluetooth, CCCI modem, MiTEE / FF-A, thermal, haptics, MET, etc.) built as loadable `.ko` modules
- **Compact kernel footprint**: building vendor drivers as loadable `.ko` modules holds `Image.lz4` to ~27 MiB and `vmlinux` (`_end - _text`) to ~52.6 MiB
- **In-kernel Rust enabled (`CONFIG_RUST=y`)**: provides Linux 6.18's native Rust `/dev/ashmem` driver (`drivers/staging/android/ashmem.rs`), required by HyperOS userspace
- **Clean Recovery boot**: defers early `block2mtd` recovery probes asynchronously so `mtdoops` attaches without tripping the MediaTek `AP_WDT` hardware watchdog before storage `.ko` drivers load

### Security & Hardening

- **[Baseband-Guard](https://github.com/vc-teahouse/Baseband-Guard) (`CONFIG_BBG=y`)**: integrated into `CONFIG_LSM` to guard sensitive persistent/baseband partitions against unauthorized writes
- **UBSAN bounds trapping**: `CONFIG_UBSAN=y`, `CONFIG_UBSAN_TRAP=y`, and `CONFIG_UBSAN_LOCAL_BOUNDS=y` enabled for GKI-aligned bounds hardening while keeping `CONFIG_PANIC_ON_OOPS` disabled
- **CFI Permissive (`CONFIG_CFI_PERMISSIVE=y`)**: preserves compatibility with vendor components

### Compiler & System Features

- **Cortex-A725 tuning**: built with Android Clang `clang-r614150`, Android Rust `1.98.1`, and `bindgen-cli 0.73.2`
- **ZRAM full compression backends**: built-in LZ4 / LZ4HC / ZSTD / LZO / DEFLATE / 842 (default LZ4) with writeback and multi-comp support
- **Networking & filesystems**: **TCP BBR** congestion control and **EROFS ZSTD** decompression support

---

## Architecture Overview (For Developers)

Because Linux 6.18 internal ABIs differ significantly from stock 6.6, running 6.6 vendor `.ko` blobs on 6.18 is not viable, while linking every vendor driver built-in (`=y`) inflates the kernel image footprint. This tree builds **vendor drivers as loadable `.ko` modules (`=m`)** alongside a **built-in GKI load-gate**:

1. **In-Tree Vendor `.ko` Build (`=m`)**
   All MT6899 device modules and technology modules are wired into the kernel Kbuild tree via `rodin-ext/` and compiled in a single pass (`make Image Image.lz4 modules`) as stripped `.ko` modules with verified zero circular dependencies.
2. **In-Kernel Module Load Gate (`CONFIG_RODIN_BUILTIN_SKIP` + `CONFIG_RODIN_BLOB_DROP`)**
   - **Built-in skip registry (`CONFIG_RODIN_BUILTIN_SKIP`)**: harvests all built-in module names from `vmlinux.o`'s `.modinfo` at build time and returns success when userspace tries to load already built-in GKI modules from `system_dlkm`, avoiding any modification to `system_dlkm`.
   - **Policy drop list (`CONFIG_RODIN_BLOB_DROP_LIST`, 26 entries)**: gracefully intercepts unnecessary or superseded closed-source blobs (such as `mkp`, `fpsgo`, `task_turbo_v`, `pgboost`, `bootmonitor`, `rss_monitor`, etc.) so `init` does not abort boot on missing legacy blobs.
3. **Atomic 3-Partition AnyKernel3 Installation**
   - `boot`: repacks `Image.lz4` into the target ROM's boot header.
   - `vendor_boot`: updates only the module ramdisk fragment with 6.18 `.ko` modules and transitive `depmod` closure while keeping DTB, `recovery.cpio`, bootconfig, and `fstab` intact.
   - `vendor_dlkm`: rebuilds an EROFS (`-zlz4hc,9`) image with 6.18 `.ko` modules while preserving the target ROM's `/vendor_dlkm/etc` and SELinux `file_contexts`, verified pre-flash and via post-flash SHA256 read-back across all three partitions.

---

## Related Repositories & Tree Layout

**This repository cannot be built standalone** — a full build combines **3 repositories**, with both vendor module repositories cloned inside the kernel root (plus an optional prebuilt repository for AOSP ROM builds):

| Repository | Branch | Mount Path | Role |
|---|---|---|---|
| **[`kernel_common`](https://github.com/Artecxyz/kernel_common/tree/main)** (this repo) | `main` | tree root | AOSP `android17-6.18-lts` baseline + rodin patches + Baseband-Guard + module load gate + `rodin-ext/` wiring + `GNUmakefile` |
| **[`android_kernel_device_modules`](https://github.com/Artecxyz/android_kernel_device_modules/tree/bsp-rodin-c-oss)** | `bsp-rodin-c-oss` | `MTK_kernel_device_modules/` | MT6899 device modules forward-ported to 6.18 (SoC, display/DRM, touch, charging, audio, power, Xiaomi drivers) |
| **[`android_vendor_mediatek_kernel_modules`](https://github.com/Artecxyz/android_vendor_mediatek_kernel_modules/tree/bsp-rodin-c-oss)** | `bsp-rodin-c-oss` | `MTK_kernel_modules/` | MediaTek technology modules forward-ported to 6.18 (Mali-G720 GPU, connectivity, WLAN, BT, mtkcam, MET, sched_cus) |
| **[`android_device_xiaomi_rodin-kernel`](https://github.com/Artecxyz/android_device_xiaomi_rodin-kernel/tree/main)** | `main` | `device/xiaomi/rodin-kernel/` (ROM tree) | Prebuilt Linux 6.18 kernel (`Image.lz4`, `dtb`, `dtbo.img`, UAPI headers, stripped `.ko` modules & `modules.load.*`) for AOSP ROM builds |

### Key Tree Paths

| Path | Description |
|---|---|
| [`build.sh`](build.sh) | Self-contained local build helper that fetches pinned Clang/Rust/bindgen toolchains, clones both vendor repos, compiles `Image.lz4` + `.ko` modules, and runs `depmod` checks |
| [`GNUmakefile`](GNUmakefile) | Build entry point pinning the vendor wiring variables, `MTK_PLATFORM=mt6899`, toolchain paths, and `ARCH=arm64` / `LLVM` |
| [`rodin-ext/`](rodin-ext) | Wiring layer (`Kconfig.ext`, `Makefile.ext`, and 149 relative symlinks) integrating both vendor trees into kernel Kbuild |
| [`tools/pahole/`](tools/pahole) | Bundled `pahole` v1.32 wrapper used for BTF generation (independent of host `PATH`) |
| [`arch/arm64/configs/gki_defconfig`](arch/arm64/configs/gki_defconfig) | Unified defconfig entry point for `rodin` 6.18 builds |

---

## Building Locally

### Quick Build (`build.sh`)

```bash
git clone -b main https://github.com/Artecxyz/kernel_common.git kernel_common
cd kernel_common
./build.sh
```

`./build.sh` checks host dependencies, fetches pinned Android Clang (`clang-r614150`), Rust (`1.98.1`), and `bindgen-cli` (`0.73.2`) into `../prebuilts/`, clones `android_kernel_device_modules` and `android_vendor_mediatek_kernel_modules`, compiles `Image.lz4` + stripped `.ko` modules, and verifies `depmod` output under `../rodin-618-dist/`. You can also run individual steps: `./build.sh tools`, `./build.sh sources`, `./build.sh kernel`, `./build.sh modules`, or `./build.sh clean`.

### Manual Build

#### 1. Dependencies & Toolchain

- **Host packages (Ubuntu / Debian)**:
  ```bash
  sudo apt-get install -y build-essential flex bison bc kmod libelf-dev libdw-dev libssl-dev zlib1g-dev pkg-config dwarves cpio lz4 zip unzip
  ```
  > `libdw-dev` is required: `CONFIG_RUST=y` + `CONFIG_MODVERSIONS=y` selects `CONFIG_GENDWARFKSYMS`, whose host tool `scripts/gendwarfksyms` links against elfutils headers and libraries.
- **Prebuilt toolchains** (placed in sibling `../prebuilts/` matching `GNUmakefile`):
  - Android Clang `clang-r614150` → `../prebuilts/clang/host/linux-x86/clang-r614150`
  - Android Rust `1.98.1` → `../prebuilts/rust-toolchain/linux-x86/1.98.1`
  - `bindgen-cli 0.73.2` (install using the prebuilt `cargo` with `LIBCLANG_PATH` set to the absolute path of `clang-r614150/lib`, then symlink `~/.cargo/bin/bindgen` into `../prebuilts/rust-toolchain/linux-x86/1.98.1/bin/bindgen`)

#### 2. Clone All 3 Repos & Build

```bash
# 1) Clone the kernel tree and both vendor module repositories
git clone -b main https://github.com/Artecxyz/kernel_common.git kernel_common
cd kernel_common
git clone -b bsp-rodin-c-oss https://github.com/Artecxyz/android_kernel_device_modules.git MTK_kernel_device_modules
git clone -b bsp-rodin-c-oss https://github.com/Artecxyz/android_vendor_mediatek_kernel_modules.git MTK_kernel_modules

# 2) Verify Rust / bindgen toolchain availability
make rustavailable

# 3) Configure and build kernel image + loadable modules
make gki_defconfig
make -j"$(nproc)" CFLAGS_AUTOFDO_CLANG= RUSTFLAGS_AUTOFDO_CLANG= Image Image.lz4 modules

# 4) Stage stripped .ko modules and generate depmod metadata
make INSTALL_MOD_PATH="$PWD/mod_stage" INSTALL_MOD_STRIP=1 modules_install
KREL="$(cat include/config/kernel.release)"
depmod -a -b "$PWD/mod_stage" -F System.map "$KREL"
```

#### 3. Key Build Constraints

- **Do NOT run `make -f Makefile ...`**: it bypasses `GNUmakefile`'s pinned vendor wiring variables, silently dropping vendor Kconfig symbols and producing an incomplete build.
- **In-tree builds & `gki_defconfig` only**: out-of-tree `O=` builds are unsupported; always configure via `gki_defconfig`.
- **Keep `CONFIG_RUST=y` and `CONFIG_LTO_NONE=y`**:
  - Linux 6.18's `ashmem` driver is implemented in Rust (`drivers/staging/android/ashmem.rs`); disabling `RUST` silently drops `CONFIG_ASHMEM` and causes HyperOS bootloops.
  - With `CONFIG_DEBUG_INFO_BTF=y`, kernel Kconfig makes `RUST` and `LTO` mutually exclusive (`!LTO`); enabling ThinLTO silently disables both `RUST` and `ASHMEM`.
- **Expected outputs**:
  - `arch/arm64/boot/Image.lz4` (~27 MiB, must have LZ4 legacy magic `0x184C2102`, boot partition limit 64 MiB)
  - Stripped `.ko` modules under `mod_stage/lib/modules/<release>/` (~519 modules, ~75 MiB raw) and `modules.builtin`

---

## Acknowledgements

- [MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource) — official Xiaomi `rodin` 6.6 kernel and vendor open-source releases (`bsp-rodin-v-oss`)
- AOSP `android17-6.18-lts` / upstream Linux 6.18 LTS
- [omajili-manbu/Xiaomi_Rodin_Kernel_Enhance](https://github.com/omajili-manbu/Xiaomi_Rodin_Kernel_Enhance) — initial 6.18 LTS rebase foundation
- [rexprjkt](https://github.com/rexprjkt) & [kylieeXD](https://github.com/kylieeXD) — `rodin` vendor driver fixes and bring-up references
- [vc-teahouse/Baseband-Guard](https://github.com/vc-teahouse/Baseband-Guard) — Baseband-Guard LSM
- [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) — AnyKernel3 flashable packaging framework

---

## License

This repository is licensed under **GPL-2.0**, following the Linux kernel and the upstream sources it is based on. See [LICENSES](LICENSES) for details.
