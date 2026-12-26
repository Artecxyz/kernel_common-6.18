#!/usr/bin/env bash
# Build the Xiaomi rodin (MT6899) Linux 6.18 LTS kernel and loadable .ko modules.
#
# Usage:
#   ./build.sh                 run all steps: tools sources kernel modules
#   ./build.sh <step> [...]    run only the listed steps in order
#   ./build.sh clean           remove build outputs (keep toolchains & vendor repos)
#
# Environment overrides:
#   JOBS, KBUILD_BUILD_USER, KBUILD_BUILD_HOST, PREBUILTS_DIR, DIST_DIR,
#   DEVMOD_REPO, DEVMOD_BRANCH, KMOD_REPO, KMOD_BRANCH

set -euo pipefail

KERNEL=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PARENT=$(dirname "$KERNEL")
PREBUILTS_DIR=${PREBUILTS_DIR:-$PARENT/prebuilts}
DIST_DIR=${DIST_DIR:-$PARENT/rodin-618-dist}
MOD_STAGE=${MOD_STAGE:-$DIST_DIR/mod_stage}

export JOBS=${JOBS:-$(nproc)}
export KBUILD_BUILD_USER=${KBUILD_BUILD_USER:-Artecxyz}
export KBUILD_BUILD_HOST=${KBUILD_BUILD_HOST:-users}

DEVMOD_REPO=${DEVMOD_REPO:-https://github.com/Artecxyz/android_kernel_device_modules.git}
DEVMOD_BRANCH=${DEVMOD_BRANCH:-bsp-rodin-c-oss}
KMOD_REPO=${KMOD_REPO:-https://github.com/Artecxyz/android_vendor_mediatek_kernel_modules.git}
KMOD_BRANCH=${KMOD_BRANCH:-bsp-rodin-c-oss}

CLANG_VER=clang-r614150
CLANG_REPO=https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86
CLANG_PIN=a83b2dbffadbe45e7ec16e68498723a1e418fa19

RUST_VER=1.98.1
RUST_REPO=https://android.googlesource.com/platform/prebuilts/rust-toolchain/linux-x86
RUST_PIN=8c84d127f61700136e512aaf4a2732043936000c

BINDGEN_VER=0.73.2

CLANG_DIR="$PREBUILTS_DIR/clang/host/linux-x86/$CLANG_VER"
RUST_DIR="$PREBUILTS_DIR/rust-toolchain/linux-x86/$RUST_VER"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

check_host() {
	local missing=() c
	for c in git make bc bison flex python3 perl cpio lz4 zip unzip tar cc; do
		command -v "$c" >/dev/null || missing+=("$c")
	done
	command -v depmod >/dev/null || [ -x /sbin/depmod ] || [ -x /usr/sbin/depmod ] || missing+=(depmod)
	if ((${#missing[@]})); then
		die "missing host tools: ${missing[*]}
  Debian/Ubuntu: sudo apt install -y build-essential flex bison bc kmod libelf-dev libdw-dev libssl-dev zlib1g-dev pkg-config dwarves cpio lz4 zip unzip python3 perl git
  Arch:          sudo pacman -S --needed base-devel flex bison bc kmod libelf openssl zlib pkgconf pahole cpio lz4 zip unzip python perl git
  Fedora:        sudo dnf install -y gcc make flex bison bc kmod elfutils-libelf-devel elfutils-devel openssl-devel zlib-devel pkgconf-pkg-config dwarves cpio lz4 zip unzip python3 perl git"
	fi
	printf '#include <openssl/bio.h>\n#include <gelf.h>\n#include <elfutils/libdw.h>\n#include <zlib.h>\n' |
		cc -E -x c - >/dev/null 2>&1 ||
		die "missing required C headers (libssl-dev libelf-dev libdw-dev zlib1g-dev on Debian/Ubuntu)"
	[ "$(uname -m)" = x86_64 ] || die "Android prebuilt toolchains require x86_64 Linux"
}

fetch_sparse() {
	local url=$1 pin=$2 subdir=$3 dest=$4 check_bin=$5
	if [ -x "$dest/$check_bin" ]; then
		echo "Using cached $dest"
		return 0
	fi
	local work
	work=$(mktemp -d)
	trap 'rm -rf "$work"' RETURN
	mkdir -p "$(dirname "$dest")"
	rm -rf "$dest"
	git -C "$work" init -q
	git -C "$work" remote add origin "$url"
	git -C "$work" config core.sparseCheckout true
	git -C "$work" sparse-checkout set "$subdir"
	git -C "$work" fetch -q --depth=1 --filter=blob:none origin "$pin"
	git -C "$work" checkout -q FETCH_HEAD
	mkdir -p "$dest"
	cp -a "$work/$subdir/." "$dest/"
	test -x "$dest/$check_bin" || die "failed fetching $subdir ($check_bin missing)"
}

step_tools() {
	check_host

	log "Preparing Android Clang $CLANG_VER"
	fetch_sparse "$CLANG_REPO" "$CLANG_PIN" "$CLANG_VER" "$CLANG_DIR" "bin/clang"
	"$CLANG_DIR/bin/clang" --version | head -n1

	log "Preparing Android Rust $RUST_VER"
	fetch_sparse "$RUST_REPO" "$RUST_PIN" "$RUST_VER" "$RUST_DIR" "bin/cargo"
	"$RUST_DIR/bin/rustc" --version

	log "Preparing bindgen-cli $BINDGEN_VER"
	if [ ! -x "$RUST_DIR/bin/bindgen" ]; then
		if [ ! -x "$HOME/.cargo/bin/bindgen" ]; then
			PATH="$RUST_DIR/bin:$PATH" LIBCLANG_PATH="$CLANG_DIR/lib" \
				cargo install bindgen-cli --version "$BINDGEN_VER" --locked
		fi
		ln -sf "$HOME/.cargo/bin/bindgen" "$RUST_DIR/bin/bindgen"
	fi
	"$RUST_DIR/bin/bindgen" --version

	[ -x "$KERNEL/tools/pahole/pahole" ] || die "bundled tools/pahole/pahole not found"
	echo "pahole $("$KERNEL/tools/pahole/pahole" --version)"
}

step_sources() {
	local dm_dir="$KERNEL/MTK_kernel_device_modules"
	local km_dir="$KERNEL/MTK_kernel_modules"

	if [ ! -d "$dm_dir/.git" ] && [ ! -f "$dm_dir/Kconfig" ]; then
		log "Cloning device modules ($DEVMOD_BRANCH) -> MTK_kernel_device_modules"
		git clone --depth=1 -b "$DEVMOD_BRANCH" "$DEVMOD_REPO" "$dm_dir"
	else
		echo "Using existing $dm_dir"
	fi

	if [ ! -d "$km_dir/.git" ] && [ ! -f "$km_dir/Kbuild" ] && [ ! -d "$km_dir/gpu" ]; then
		log "Cloning tech modules ($KMOD_BRANCH) -> MTK_kernel_modules"
		git clone --depth=1 -b "$KMOD_BRANCH" "$KMOD_REPO" "$km_dir"
	else
		echo "Using existing $km_dir"
	fi

	log "Checking committed symlinks"
	python3 - "$KERNEL" <<'PY'
import os, subprocess, sys
kdir = sys.argv[1]
out = subprocess.check_output(["git", "-C", kdir, "ls-files", "-s"], text=True)
bad = []
total = 0
for line in out.splitlines():
    meta, path = line.split("\t", 1)
    if meta.split()[0] != "120000":
        continue
    total += 1
    full = os.path.join(kdir, path)
    if not os.path.exists(full):
        bad.append(f"{path} -> {os.readlink(full)}")
if bad:
    print(f"error: {len(bad)} dangling symlink(s):", file=sys.stderr)
    for b in bad[:20]:
        print("  " + b, file=sys.stderr)
    sys.exit(1)
print(f"All {total} committed symlinks resolve OK")
PY
}

need_ready() {
	[ -x "$CLANG_DIR/bin/clang" ] || die "clang missing at $CLANG_DIR (run: ./build.sh tools)"
	[ -x "$RUST_DIR/bin/rustc" ] || die "rustc missing at $RUST_DIR (run: ./build.sh tools)"
	[ -x "$RUST_DIR/bin/bindgen" ] || die "bindgen missing at $RUST_DIR/bin/bindgen (run: ./build.sh tools)"
	[ -d "$KERNEL/MTK_kernel_device_modules" ] || die "MTK_kernel_device_modules missing (run: ./build.sh sources)"
	[ -d "$KERNEL/MTK_kernel_modules" ] || die "MTK_kernel_modules missing (run: ./build.sh sources)"
}

step_kernel() {
	need_ready
	cd "$KERNEL"

	log "Verifying Rust / bindgen availability"
	make rustavailable

	log "Configuring gki_defconfig (via GNUmakefile)"
	make gki_defconfig
	mkdir -p "$DIST_DIR"
	cp -f .config "$DIST_DIR/resolved.config"

	grep -q '^CONFIG_RUST=y' .config || die "CONFIG_RUST was dropped"
	grep -q '^CONFIG_ASHMEM=y' .config || die "CONFIG_ASHMEM was dropped"
	grep -q '^CONFIG_BBG=y' .config || die "CONFIG_BBG was dropped"

	log "Building Image, Image.lz4, and loadable modules (-j$JOBS)"
	make -j"$JOBS" CFLAGS_AUTOFDO_CLANG= RUSTFLAGS_AUTOFDO_CLANG= Image Image.lz4 modules

	local magic
	magic=$(od -An -tx1 -N4 arch/arm64/boot/Image.lz4 | tr -d ' \n')
	if [ "$magic" != "02214c18" ]; then
		echo "Recompressing Image.lz4 with legacy LZ4 format..."
		lz4 -f -l -9 arch/arm64/boot/Image arch/arm64/boot/Image.lz4
		magic=$(od -An -tx1 -N4 arch/arm64/boot/Image.lz4 | tr -d ' \n')
		[ "$magic" = "02214c18" ] || die "Image.lz4 magic $magic is not LZ4 legacy (02214c18)"
	fi

	cp -f arch/arm64/boot/Image.lz4 "$DIST_DIR/Image.lz4"
	cp -f include/config/kernel.release "$DIST_DIR/kernel.release"
	echo "Built $(cat include/config/kernel.release) -> $DIST_DIR/Image.lz4"
}

step_modules() {
	need_ready
	cd "$KERNEL"
	[ -f include/config/kernel.release ] || die "kernel not built yet (run: ./build.sh kernel)"

	local krel depmod_bin
	krel=$(cat include/config/kernel.release)
	depmod_bin=$(command -v depmod || echo /sbin/depmod)

	log "Staging & stripping loadable .ko modules -> $MOD_STAGE"
	rm -rf "$MOD_STAGE"
	mkdir -p "$MOD_STAGE" "$DIST_DIR"
	make INSTALL_MOD_PATH="$MOD_STAGE" INSTALL_MOD_STRIP=1 modules_install

	log "Running depmod dependency verification"
	"$depmod_bin" -a -b "$MOD_STAGE" -F "$KERNEL/System.map" "$krel" 2>&1 | tee "$DIST_DIR/depmod-check.txt"
	if grep -qiE 'loop|cycle|circular' "$DIST_DIR/depmod-check.txt"; then
		die "circular module dependency detected by depmod"
	fi

	tar -C "$MOD_STAGE" -czf "$DIST_DIR/rodin-6.18-modules.tar.gz" lib/modules
	local ko_cnt
	ko_cnt=$(find "$MOD_STAGE/lib/modules/$krel" -name '*.ko' | wc -l)
	echo "Staged $ko_cnt stripped .ko modules -> $DIST_DIR/rodin-6.18-modules.tar.gz"
}

step_clean() {
	log "Cleaning in-tree kernel outputs and $DIST_DIR"
	make -C "$KERNEL" clean
	rm -rf "$DIST_DIR"
}

steps=("$@")
((${#steps[@]})) || steps=(tools sources kernel modules)
for s in "${steps[@]}"; do
	case $s in
	tools | sources | kernel | modules | clean) ;;
	*) die "unknown step '$s' (expected: tools, sources, kernel, modules, clean)" ;;
	esac
done

echo "Kernel source : $KERNEL"
echo "Prebuilts dir : $PREBUILTS_DIR"
echo "Output dir    : $DIST_DIR"
start=$SECONDS
for s in "${steps[@]}"; do
	"step_$s"
done
log "Done in $(((SECONDS - start) / 60))m $(((SECONDS - start) % 60))s -> $DIST_DIR"
