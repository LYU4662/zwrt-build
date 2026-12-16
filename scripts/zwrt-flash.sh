#!/bin/sh
# ============================================================================
# ZWRT 一键备份 / 刷机脚本（在设备端执行：initramfs 内存版 或 已运行的 ZWRT 系统）
#
# 支持机型：
#   star_sg350h            STAR SG350H / SG351 / SG350 v1.1（免改 U-Boot env，zxboot-ubi）
#   zte_f7005mv3           ZTE ZXHN F7005MV3（nand-ubi，重启进 U-Boot 改 env）
#   skyworth_sk-d849n-cu   Skyworth SK-D849N CU（SecBoot nand-ubi，重启进 U-Boot 改 env）
#
# 用法：
#   sh zwrt-flash.sh detect
#       识别机型、打印 /proc/mtd 与需备份的只读分区
#   sh zwrt-flash.sh bootenv [initramfs.itb 文件名]
#       打印在 U-Boot 下通过 TFTP 引导内存版固件的命令（复制到串口执行）
#   sh zwrt-flash.sh backup [备份目录]
#       备份原厂只读/校准分区（默认 /tmp/zwrt-backup-<机型>-<时间>）
#   sh zwrt-flash.sh env
#       打印刷完重启时需在 U-Boot 里执行的环境变量命令
#   sh zwrt-flash.sh flash <squashfs-sysupgrade.bin> [--yes]
#       格式化 UBI（如需）并 sysupgrade -n 刷入正式固件
#   sh zwrt-flash.sh all <squashfs-sysupgrade.bin> [备份目录] [--yes]
#       先备份只读分区，再刷机（推荐）
#
# 完整流程（官方教程见 fxfall/ZWRT 仓库 docs/ttl-flash-*.md）：
#   1) 3.3V USB-TTL：只接 TX / RX / GND，绝不要接 VCC；串口 115200 8N1，无流控
#      电脑网卡静态 IP 192.168.1.100/24，网关 192.168.1.1；TFTP 根目录放 initramfs.itb
#      防火墙放行 UDP 69
#   2) 通电瞬间连按回车/空格/Ctrl+C 中断进入 U-Boot，执行本脚本 bootenv 打印的命令
#      引导起 initramfs（内存版，不写闪存，异常断电重启即回原厂）
#   3) 把本脚本与 squashfs-sysupgrade.bin 传到 /tmp（scp 或串口粘贴），然后执行：
#        sh /tmp/zwrt-flash.sh all /tmp/<机型>-squashfs-sysupgrade.bin /tmp/backup
#      并按提示先把备份目录拷回电脑
#   4) sysupgrade 后自动重启：
#      - star_sg350h：无需操作，直接启动正式系统（串口打印
#        "search kernel0 image failed" 属正常现象）
#      - zte_f7005mv3 / skyworth_sk-d849n-cu：重启瞬间连按回车进 U-Boot，执行
#        `sh zwrt-flash.sh env` 打印的命令（setenv mtdparts/bootcmd -> saveenv -> reset）
#   5) 之后日常升级直接刷 *-squashfs-sysupgrade.bin（LuCI 上传或 sysupgrade -n），
#      不再需要 TTL。
# ============================================================================

# 只读/校准分区：严禁擦写，刷机前必须先备份
needs_env() {
	case "$DEV" in
		zte_f7005mv3|skyworth_sk-d849n-cu) return 0 ;;
		*) return 1 ;;
	esac
}

guess_uboot_boot() {
	# 输出本机型 U-Boot 引导内存版的 bootm 参数（FIT 配置节点）
	case "$DEV" in
		star_sg350h) echo "0x88000000" ;;
		*) echo "0x88000000#config-1" ;;
	esac
}

backup_parts() {
	case "$DEV" in
		star_sg350h)
			echo "boot"
			echo "others"
			echo "parameter tags"
			echo "GN25L95_datas"
			;;
		zte_f7005mv3)
			echo "u-boot"
			echo "others"
			echo "parameter tags"
			;;
		skyworth_sk-d849n-cu)
			echo "u-boot"
			echo "parameter tags"
			echo "others"
			echo "wlan"
			;;
	esac
}

die() { echo "错误: $*" >&2; exit 1; }
warn() { echo "警告: $*" >&2; }

detect_device() {
	compat_file=/proc/device-tree/compatible
	[ -r "$compat_file" ] || compat_file=/sys/firmware/devicetree/base/compatible
	compat=$(tr '\0' '\n' < "$compat_file" 2>/dev/null)
	model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || true)
	case "$compat" in
		*star,sg350h*|*sg351*|*sg350*) DEV=star_sg350h ;;
		*zte,f7005mv3*) DEV=zte_f7005mv3 ;;
		*skyworth,sk-d849n-cu*) DEV=skyworth_sk-d849n-cu ;;
		*) DEV="" ;;
	esac
	[ -n "$DEV" ] || die "无法识别机型（compatible: ${compat:-未知}）。仅支持 star_sg350h / zte_f7005mv3 / skyworth_sk-d849n-cu"
}

mtd_lookup() {
	# 按 /proc/mtd 中的分区名反查 MTD 编号
	awk -v want="$1" '
		BEGIN { FS = "[\":]" }
		/^mtd[0-9]+:/ {
			idx = $1; sub(/^mtd/, "", idx)
			if ($3 == want) { print idx; exit }
		}' /proc/mtd 2>/dev/null
}

usage() {
	# 打印文件头部的注释块作为帮助信息
	awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0" 2>/dev/null
}

cmd_detect() {
	echo "机型: $DEV"
	[ -n "$model" ] && echo "model: $model"
	echo "compatible: $compat"
	echo
	echo "--- /proc/mtd ---"
	cat /proc/mtd 2>/dev/null || echo "(无 /proc/mtd)"
	echo
	echo "--- 只读/校准分区（刷前必须备份，严禁擦写）---"
	while IFS= read -r part; do
		[ -n "$part" ] || continue
		idx=$(mtd_lookup "$part")
		if [ -n "$idx" ]; then
			printf '  %-18s -> /dev/mtd%s\n' "$part" "$idx"
		else
			printf '  %-18s -> (未找到)\n' "$part"
		fi
	done <<EOF
$(backup_parts)
EOF
	echo
	ubi_idx=$(mtd_lookup ubi)
	if [ -n "$ubi_idx" ]; then
		echo "ubi 分区: /dev/mtd$ubi_idx ($( [ "$DEV" = "star_sg350h" ] && echo "sysupgrade 自动处理" || echo "刷前将 ubidetach + ubiformat" ))"
	else
		echo "ubi 分区: 无（本机型由 sysupgrade 自动处理）"
	fi
	echo
	if needs_env; then
		echo "提示: 本机型刷完重启时必须进 U-Boot 修改并 saveenv 环境变量，"
		echo "      执行 sh $0 env 查看命令。"
	else
		echo "提示: 本机型无需修改 U-Boot 环境变量（zxboot-ubi 方案）。"
	fi
}

cmd_bootenv() {
	itb="$1"
	[ -n "$itb" ] || itb="immortalwrt-zte-zx279133-${DEV}-initramfs.itb"
	bootm_arg=$(guess_uboot_boot)
	echo "# 在 U-Boot 命令行（=>/ZTE>/ZXIC>）依次执行，仅本次生效，切勿 saveenv："
	echo "setenv ipaddr 192.168.1.1"
	echo "setenv serverip 192.168.1.100"
	if [ "$DEV" = "skyworth_sk-d849n-cu" ]; then
		echo "setenv initrd_high 0x8f800000"
	fi
	echo "ping 192.168.1.100"
	echo "tftpboot 0x88000000 $itb"
	echo "bootm $bootm_arg"
}

print_env() {
	case "$DEV" in
		star_sg350h)
			echo "# star_sg350h：无需修改 U-Boot 环境变量（zxboot 自动跳过 kernel0 引导 kernel1）。"
			echo "# 重启后串口打印 search kernel0 image failed 属于正常现象。"
			;;
		zte_f7005mv3)
			cat <<'EOF'
setenv mtdparts 'mtdparts=spi-nand0:256m@0x0(whole flash),3m@0x0(u-boot),2m@0x300000(others),2m@0x500000(parameter tags),16m@0x700000(kernel),233m@0x1700000(ubi)'
setenv bootcmd 'mtd read kernel 0x88000000; bootm 0x88000000#config-1'
mtd list
saveenv
reset
EOF
			;;
		skyworth_sk-d849n-cu)
			cat <<'EOF'
setenv mtdparts 'mtdparts=spi-nand0:256m@0x0(whole flash),2m@0x0(u-boot),22m@0x200000(kernel),1m@0x1800000(others),4m@0x1900000(wlan),3m@0x1d00000(parameter tags),224m@0x2000000(ubi)'
setenv bootcmd 'mtd read kernel 0x88000000; bootm 0x88000000#config-1'
mtd list
saveenv
reset
EOF
			;;
	esac
}

cmd_env() {
	if needs_env; then
		echo "# 刷完 sysupgrade 自动重启的瞬间，连按回车/空格/Ctrl+C 打断进入 U-Boot，再依次执行："
		print_env
	else
		print_env
	fi
}

cmd_backup() {
	out="$1"
	[ -n "$out" ] || out="/tmp/zwrt-backup-${DEV}-$(date +%Y%m%d-%H%M%S)"
	mkdir -p "$out" || die "无法创建备份目录 $out"
	echo "== 备份原厂只读分区 =="
	echo "机型: $DEV   目录: $out"
	printf '%-18s %-10s %-12s %s\n' "分区" "MTD" "字节数" "输出文件"
	while IFS= read -r part; do
		[ -n "$part" ] || continue
		idx=$(mtd_lookup "$part")
		if [ -z "$idx" ]; then
			warn "未找到分区 \"$part\"，跳过"
			continue
		fi
		safe=$(echo "$part" | tr ' ' '_')
		f="$out/${safe}.mtd${idx}.bin"
		ok=0
		if command -v nanddump >/dev/null 2>&1; then
			nanddump --omitoob -f "$f" "/dev/mtd$idx" >/dev/null 2>&1 && ok=1
		fi
		if [ "$ok" != "1" ]; then
			dd if="/dev/mtd$idx" of="$f" bs=131072 2>/dev/null && ok=1
		fi
		if [ ! -s "$f" ]; then
			die "备份分区 \"$part\" (/dev/mtd$idx) 失败"
		fi
		sz=$(wc -c < "$f")
		printf '%-18s %-10s %-12s %s\n' "$part" "mtd$idx" "$sz" "$f"
	done <<EOF
$(backup_parts)
EOF
	cp /proc/mtd "$out/proc-mtd.txt" 2>/dev/null || true
	if command -v sha256sum >/dev/null 2>&1; then
		( cd "$out" && sha256sum ./*.bin > sha256sums.txt 2>/dev/null ) || true
	fi
	{
		echo "ZWRT backup"
		echo "device: $DEV"
		echo "model: ${model:-unknown}"
		echo "date: $(date)"
		echo
		echo "--- /proc/mtd ---"
		cat /proc/mtd 2>/dev/null
	} > "$out/manifest.txt"
	echo
	echo "备份完成: $out"
	echo "请务必先把备份目录拷回电脑再刷机/重启（/tmp 为内存，重启即清空）："
	echo "  scp -r root@192.168.1.1:$out ./"
}

cmd_flash() {
	img="$1"
	[ -n "$img" ] || die "用法: sh $0 flash <squashfs-sysupgrade.bin> [--yes]"
	[ -f "$img" ] || die "找不到固件文件: $img"
	base=$(basename "$img")
	case "$base" in
		*initramfs*)
			die "这是内存引导包 (initramfs.itb)，不是正式固件；请在 U-Boot 中用 tftpboot + bootm 启动它，本步骤要刷 *-squashfs-sysupgrade.bin"
			;;
		*squashfs-sysupgrade*) ;;
		*) warn "文件名不是 *-squashfs-sysupgrade.bin，请确认这是正式持久化固件" ;;
	esac
	case "$base" in
		*"$DEV"*) ;;
		*) warn "固件文件名不含机型名 \"$DEV\"，请务必确认没下错机型！" ;;
	esac
	if needs_env; then
		echo "=============================================================="
		echo "重要：sysupgrade 完成后设备会自动重启。请提前准备好串口，"
		echo "重启瞬间连按回车/空格/Ctrl+C 打断进入 U-Boot，执行以下命令"
		echo "修改并保存环境变量，再 reset："
		echo "=============================================================="
		print_env
		echo "=============================================================="
		echo
	fi
	if [ "${ASSUME_YES:-0}" != "1" ]; then
		printf '将把 %s 刷入 %s 的闪存（会擦除当前系统），输入 y 确认: ' "$base" "$DEV"
		read -r ans || ans=""
		case "$ans" in
			y|Y|yes|YES) ;;
			*) echo "已取消"; exit 1 ;;
		esac
	fi
	if needs_env; then
		ubi_idx=$(mtd_lookup ubi)
		[ -n "$ubi_idx" ] || die "未找到 ubi 分区"
		command -v ubidetach >/dev/null 2>&1 || die "缺少 ubidetach（需要 ubi-utils）"
		command -v ubiformat >/dev/null 2>&1 || die "缺少 ubiformat（需要 ubi-utils）"
		echo "格式化 /dev/mtd$ubi_idx (ubi) ..."
		ubidetach -m "$ubi_idx" 2>/dev/null || true
		ubiformat "/dev/mtd$ubi_idx" -y || die "ubiformat 失败"
	fi
	sync
	echo "开始 sysupgrade -n ..."
	sysupgrade -n "$img"
}

main() {
	CMD="$1"
	[ -n "$CMD" ] || { usage; exit 1; }
	shift
	A1=""
	A2=""
	ASSUME_YES="${ASSUME_YES:-0}"
	for a in "$@"; do
		case "$a" in
			-y|--yes) ASSUME_YES=1 ;;
			-h|--help) usage; exit 0 ;;
			*)
				if [ -z "$A1" ]; then A1="$a"
				elif [ -z "$A2" ]; then A2="$a"
				fi
				;;
		esac
	done
	case "$CMD" in
		-h|--help|help) usage; exit 0 ;;
	esac
	detect_device
	case "$CMD" in
		detect) cmd_detect ;;
		bootenv) cmd_bootenv "$A1" ;;
		backup) cmd_backup "$A1" ;;
		env) cmd_env ;;
		flash) cmd_flash "$A1" ;;
		all)
			[ -n "$A1" ] || die "用法: sh $0 all <squashfs-sysupgrade.bin> [备份目录] [--yes]"
			cmd_backup "$A2"
			echo
			cmd_flash "$A1"
			;;
		*) usage; exit 1 ;;
	esac
}

main "$@"
