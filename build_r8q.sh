#!/usr/bin/env bash
set -o pipefail
# Helpers
step() {
    echo -e "\n\e[1;36m[+] $1\e[0m"
}
abort() {
    echo -e "\n\e[1;31m[✗] $1\e[0m" >&2
    if [[ -n "${2:-}" && -f "$2" ]]; then
        tail -n 80 "$2" >&2
    fi
    exit 1
}

# tg
tg() {
    :
}

tgs() {
    :
}

# config
KDIR=$(pwd)
OUT_DIR="${KDIR}/out"
export ARCH=arm64
DEFCONFIG="${DEFCONFIG:-arch/arm64/configs/vendor/kona-perf_defconfig}"
CFG_FRAGMENTS=("${KDIR}/arch/arm64/configs/vendor/samsung/kona-sec-common.config" "${KDIR}/arch/arm64/configs/vendor/samsung/r8q.config" "${KDIR}/arch/arm64/configs/bakasu.config")
LTO="${LTO:-1}"
DEVICE="Galaxy S20 FE (Snapdragon)"
CODENAME="r8q"
REPO_URL="${REPO_URL:-https://github.com/EX-R8Q/kernel_samsung_sm8250-17}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-dp00xd}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-OSS}"
PROCS=$(nproc --all)
DTB_DIR="${OUT_DIR}/arch/arm64/boot/dts/vendor/qcom"
DTBO_DIR="${OUT_DIR}/arch/arm64/boot/dts/samsung/r8q"
DTB_LIST=(kona.dtb kona-v2.dtb kona-v2.1.dtb)
DTBO_PATTERN="kona-sec-r8q-*.dtbo"
MKDTIMG="${KDIR}/tools/mkdtimg"
if [[ -f "${MKDTIMG}" ]]; then
    chmod +x "${MKDTIMG}" || abort "Failed to make mkdtimg executable!"
else
    abort "mkdtimg not found: ${MKDTIMG}"
fi
MKBOOTIMG="${KDIR}/mkbootimg/mkbootimg.py"
RAMDISK="${KDIR}/boot/ramdisk"
BOOT_CMDLINE="console=null androidboot.hardware=qcom androidboot.memcg=1 lpm_levels.sleep_disabled=1 video=vfb:640x400,bpp=32,memsize=3072000 msm_rtb.filter=0x237 service_locator.enable=1 androidboot.usbcontroller=a600000.dwc3 swiotlb=2048 printk.devkmsg=on firmware_class.path=/vendor/firmware_mnt/image loop.max_part=7"
BOOT_HDR_VER=2
BOOT_BASE="0x00000000"
BOOT_KOFFSET="0x00008000"
BOOT_ROFFSET="0x02000000"
BOOT_SECOFFSET="0x00000000"
BOOT_DTBOFFSET="0x01f00000"
BOOT_TAGSOFFSET="0x01e00000"
BOOT_BOARD="${BOOT_BOARD:-SRPUB26A012}"
BOOT_PAGESZ=4096
BOOT_OS_VERSION="${BOOT_OS_VERSION:-17.0.0}"
ANYKERNEL_URL="${ANYKERNEL_URL:-https://github.com/EX-R8Q/AnyKernel3}"
ANYKERNEL_DIR="${KDIR}/anykernel3"

# clang
setup_clang() {
	if [ ! -f "${KDIR}/neutron-clang/bin/clang" ]; then
		rm -rf "${KDIR}/neutron-clang"
		mkdir -p "${KDIR}/neutron-clang"
		cd "${KDIR}/neutron-clang" || exit 1
		bash <(curl -s "https://raw.githubusercontent.com/Neutron-Toolchains/antman/main/antman") -S \
			|| abort "Failed to download Neutron clang!"
		cd "${KDIR}" || exit 1
	fi
	export PATH="${KDIR}/neutron-clang/bin:${PATH}"
	KBUILD_COMPILER_STRING=$(clang -v 2>&1 | head -n 1 | sed 's/(https..*//' | sed 's/ version//')
	export KBUILD_COMPILER_STRING
	BUILD_VAR=(-j"${PROCS}" -C "${KDIR}" O="${OUT_DIR}" ARCH=arm64
		CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_ARM32=arm-linux-gnueabi-
		LLVM=1 LLVM_IAS=1)
}

# deconfig
build_config() {
	step "Generating config..."
	mkdir -p "${OUT_DIR}"
	local tmp="${KDIR}/arch/arm64/configs/temp_defconfig"
	cat "${KDIR}/${DEFCONFIG}" "${CFG_FRAGMENTS[@]}" > "${tmp}" \
		|| abort "defconfig/fragment not found!"
	if [[ "${LTO}" == "1" ]]; then
		printf '\nCONFIG_THINLTO=y\n# CONFIG_LTO_NONE is not set\nCONFIG_LTO_CLANG=y\n' >> "${tmp}"
	fi
	make "${BUILD_VAR[@]}" temp_defconfig || { rm -f "${tmp}"; abort "Config generation failed!"; }
	rm -f "${tmp}"
}

# kernel
build_kernel() {
	step "Beginning kernel compilation..."
	local ch; ch=$(git rev-parse --short HEAD 2>/dev/null)
	tg "
*K E R N E L  B U I L D*
*Compiler*: \`${KBUILD_COMPILER_STRING}\`
*Linux Version*: \`$(make kernelversion 2>/dev/null)\`
*Device*: \`${DEVICE}\` (\`${CODENAME}\`)
*LTO*: \`${LTO}\`
*Last Commit*: [${ch}](${REPO_URL}/commit/${ch}) \`$(git log --format='%s' -1)\`
"
	local t0 dt rc
	t0=$(date +%s)
	make "${BUILD_VAR[@]}" KCFLAGS="-fdiagnostics-color=always" 2>&1 | tee "${KDIR}/log.txt"
	rc=${PIPESTATUS[0]}
	dt=$(( $(date +%s) - t0 ))
	if [[ ${rc} -ne 0 || ! -f "${OUT_DIR}/arch/arm64/boot/Image" ]]; then
		abort "Build Failed!" "${KDIR}/log.txt"
	fi
	tg "*Build Duration*: \`$((dt / 60))m $((dt % 60))s\`"
	echo -e "\n\e[1;32m[✓] Kernel built in $((dt / 60))m $((dt % 60))s\e[0m"
}

# dtbs
build_dtb() {
	step "Building dtb..."
	make "${BUILD_VAR[@]}" dtbs || abort "dtbs build failed!"
	local f files=()
	for f in "${DTB_LIST[@]}"; do
		[ -f "${DTB_DIR}/${f}" ] || abort "Missing ${DTB_DIR}/${f}"
		files+=("${DTB_DIR}/${f}")
	done
	cat "${files[@]}" > "${OUT_DIR}/arch/arm64/boot/dts/dtb" || abort "dtb concat failed!"
	echo -e "\e[1;32m[✓] dtb built\e[0m"
}

# dtbo.img
build_dtbo() {
    step "Building dtbo.img..."
    [[ -x "${MKDTIMG}" ]] || abort "mkdtimg not executable: ${MKDTIMG}"
    local files=()
    mapfile -t files < <(
        find "${DTBO_DIR}" -name "${DTBO_PATTERN}" | sort
    )
    [[ ${#files[@]} -gt 0 ]] || abort "No DTBO files found!"
    "${MKDTIMG}" create "${OUT_DIR}/dtbo.img" \
        --page_size="${BOOT_PAGESZ}" \
        "${files[@]}" || abort "mkdtimg failed!"
    [[ -s "${OUT_DIR}/dtbo.img" ]] || abort "DTBO image missing or empty!"
    mv "${OUT_DIR}/dtbo.img" "${KDIR}/dtbo.img" \
        || abort "Failed to move dtbo.img!"
    echo -e "\e[1;32m[✓] dtbo.img (${#files[@]} dtbo)\e[0m"
}

# boot.img
build_boot() {
	step "Building boot.img..."
	[ -f "${MKBOOTIMG}" ] || abort "mkbootimg not found: ${MKBOOTIMG}"
	[ -f "${RAMDISK}" ] || abort "Ramdisk not found: ${RAMDISK}"
	local kimg="${OUT_DIR}/arch/arm64/boot/Image" dtbf="${OUT_DIR}/arch/arm64/boot/dts/dtb"
	[ -f "${kimg}" ] || abort "Image not found, run 'kernel' stage first!"
	[ -f "${dtbf}" ] || abort "dtb not found, run 'dtb' stage first!"

	python3 "${MKBOOTIMG}" \
		--header_version "${BOOT_HDR_VER}" \
		--kernel "${kimg}" \
		--ramdisk "${RAMDISK}" \
		--dtb "${dtbf}" \
		--cmdline "${BOOT_CMDLINE}" \
		--base "${BOOT_BASE}" \
		--kernel_offset "${BOOT_KOFFSET}" \
		--ramdisk_offset "${BOOT_ROFFSET}" \
		--second_offset "${BOOT_SECOFFSET}" \
		--dtb_offset "${BOOT_DTBOFFSET}" \
		--tags_offset "${BOOT_TAGSOFFSET}" \
		--board "${BOOT_BOARD}" \
		--pagesize "${BOOT_PAGESZ}" \
		--os_version "${BOOT_OS_VERSION}" \
		--os_patch_level "$(date +%Y-%m)" \
		--output "${KDIR}/boot.img" || abort "mkbootimg failed!"

	echo -e "\e[1;32m[✓] boot.img -> ${KDIR}/boot.img\e[0m"
	tgs "${KDIR}/boot.img" "*boot.img* ${CODENAME} | ${KBUILD_COMPILER_STRING}"
	[ -f "${KDIR}/dtbo.img" ] && tgs "${KDIR}/dtbo.img" "*dtbo.img* ${CODENAME}"
}

# anykernel3 zip
build_anykernel() {
	step "Packaging AnyKernel3 zip..."
	local kimg="${OUT_DIR}/arch/arm64/boot/Image"
	local dtbf="${OUT_DIR}/arch/arm64/boot/dts/dtb"
	local dtbof="${KDIR}/dtbo.img"
	[ -f "${kimg}" ] || abort "Image not found, run 'kernel' stage first!"
	[ -f "${dtbf}" ] || abort "dtb not found, run 'dtb' stage first!"
	[ -f "${dtbof}" ] || abort "dtbo.img not found, run 'dtbo' stage first!"

	rm -rf "${ANYKERNEL_DIR}"
	git clone --depth=1 "${ANYKERNEL_URL}" "${ANYKERNEL_DIR}" \
		|| abort "Failed to clone AnyKernel3!"
    
	cp -f "${kimg}" "${ANYKERNEL_DIR}/Image" || abort "Failed to copy Image!"
	cp -f "${dtbf}" "${ANYKERNEL_DIR}/dtb" || abort "Failed to copy dtb!"
	cp -f "${dtbof}" "${ANYKERNEL_DIR}/dtbo.img" || abort "Failed to copy dtbo.img!"

	local zip_name="OSS-Kernel-${CODENAME}-$(date +%m%d%Y-%H%M).zip"
	( cd "${ANYKERNEL_DIR}" || exit 1
		rm -rf .git
		zip -r9 "${KDIR}/${zip_name}" ./* -x "*.git*" -x "README.md"
	) || abort "Failed to create AnyKernel3 zip!"
  echo -e "\e[1;32m[✓] AnyKernel3 zip -> ${KDIR}/${zip_name}\e[0m"
	tgs "${KDIR}/${zip_name}" "*AnyKernel3* ${CODENAME} | ${KBUILD_COMPILER_STRING}"
}

# main
setup_clang
STAGES=("$@")
[[ ${#STAGES[@]} -eq 0 ]] && STAGES=(config kernel dtb dtbo boot anykernel)

for s in "${STAGES[@]}"; do
	case "$s" in
	config)    build_config ;;
	kernel)    build_kernel ;;
	dtb)       build_dtb ;;
	dtbo)      build_dtbo ;;
	boot)      build_boot ;;
	anykernel) build_anykernel ;;
	*) echo "Unknown stage: $s (config|kernel|dtb|dtbo|boot|anykernel)"; exit 1 ;;
	esac
done
