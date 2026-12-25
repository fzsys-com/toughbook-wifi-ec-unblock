#!/bin/sh
# wlan-ec-unblock.sh v1.2.0-cf52
# 基于 https://github.com/mjdeiter/cf19-wifi-rfkill-fix (v1.1.0, MIT) 修改,
# 针对 Panasonic Toughbook CF-52 适配并加了说明注释。
#
# ===== 问题背景 (CF-52) =====
# 机型: Panasonic Toughbook CF-52 (CF-52PGNBX1M), 网卡 RTL8723AE,
#       Debian 13 (trixie), kernel 6.12.117+deb13-amd64。
# 机制: 侧面无线开关不直接接网卡, 而是由 EC (嵌入式控制器) 读取,
#       EC 再驱动网卡 mini-PCIe 槽的 W_DISABLE# 引脚 (pin 20)。
#       开机时 EC 默认保持 W_DISABLE# 置位 (WiFi 被硬阻断),
#       只有检测到开关"被拨动过"才释放 —— 所以每次开机必须手动
#       拨一下开关才有 WiFi。Windows 下由 Panasonic Wireless
#       Switch Utility 驱动在开机时处理, Linux 无默认对应机制。
# 症状: rfkill 显示 wlan hard=1 (hard_block_reasons=0x1), 网卡本身
#       正常 (wlp10s0 存在), "rfkill unblock all" 无效 (只解软块)。
#
# ===== 判定依据 (2026-12-25 EC 快照对比) =====
# 卡住状态 vs 拨动开关后的正常状态, EC RAM 差异:
#   EC[0xa7]: 0x00 (卡住) -> 0x02 (正常)   <- 本脚本使用的值,
#            与 CF-19 的修复完全一致 (同厂商 EC 行为), 故采用。
#   EC[0x02]: 0x00 -> 0x04                  <- 备选方案 2 (未测试):
#            sudo EC_REG=0x02 EC_BIT=0x04 sh /usr/local/sbin/wlan-ec-unblock.sh
#   EC[0xf2]: 0x21 -> 0x00                  <- 备选方案 3 (未测试):
#            注意这是"清位"而非"置位", 本脚本的按位或逻辑无法表达,
#            需手动写入, 见下方"手动写入方法"。
#   EC[0x34/0x35]: 两次快照间自行漂移 (疑似计时器), 已排除。
# 手动写入方法 (仅当 0xa7 方案无效时才考虑, 风险自负):
#   echo 1 > /sys/module/ec_sys/parameters/write_support
#   printf '\000' | dd of=/sys/kernel/debug/ec/ec0/io bs=1 seek=0xf2 count=1 conv=notrunc
#   echo 0 > /sys/module/ec_sys/parameters/write_support
#
# ===== 与原版脚本的关键差异 (为什么改) =====
# 本机内核 CONFIG_ACPI_EC_DEBUGFS=y, ec_sys 是内置 (modinfo 显示
# "(builtin)")。原版的 `modprobe ec_sys write_support=1` 对内置模块
# 会静默失效: modprobe 认为它"已加载"直接返回 0, 但参数根本没设置,
# 之后写 io 文件被内核拒绝 (-EINVAL), 导致每次开机都误报 FAILED。
# 本版改为直接写 /sys/module/ec_sys/parameters/write_support
# (0644, root 运行时可写); 若参数文件不存在 (ec_sys 为可加载模块
# 的内核) 则退回 modprobe 带参数。用完同样收回写权限。
#
# ===== 脚本行为 =====
# 1. 等待最多 30 秒让 WiFi 驱动注册 rfkill 开关。
# 2. 若 WiFi 未被硬阻断, 记录日志后退出, 不碰 EC。
# 3. 否则开启 EC 写权限, 置 EC[0xA7] 的 bit1, 等待最多 10 秒看
#    硬阻断是否解除。
# 4. 若未解除, 写回原值并记录 FAILED。
# 5. 收回 EC 写权限。
# 日志: /var/log/wlan-ec-unblock.log, 每次运行一行。
#
# ===== 安全说明 =====
# 只写 EC 在正常拨开关时自己会写的字节, 且仅在确实被硬阻断时写,
# 失败自动还原。极端情况 (EC 混乱) 需完全断电重置: 拔电源 + 卸电池
# 几秒 (CF-52 电池可拆)。内核把 ec_sys 的 write_support 描述为
# "Dangerous"; 本脚本用完即收回, 不长期开放 EC 写权限。
#
# ===== 若装成服务后开机 WiFi 仍被阻断 =====
#   1) cat /var/log/wlan-ec-unblock.log  (看本次运行结果)
#   2) 手动再跑一次: sudo sh /usr/local/sbin/wlan-ec-unblock.sh
#   3) 重新诊断: 用仓库工具 tools/ec-snapshot.sh 在卡住/正常两状态
#      各拍快照对比 (方法同上"判定依据"一节), 找到新字节后用
#      EC_REG/EC_BIT 覆盖重试。

EC_REG=${EC_REG:-0xA7}     # EC RAM offset of the WLAN enable flag
EC_BIT=${EC_BIT:-0x02}     # bit to set
LOG=${LOG:-/var/log/wlan-ec-unblock.log}
IO=/sys/kernel/debug/ec/ec0/io
WPARAM=/sys/module/ec_sys/parameters/write_support
REG=$((EC_REG)); BIT=$((EC_BIT))
MODE=run; [ "$1" = "--check" ] && MODE=check

log(){ echo "$(date '+%F %T') up=$(cut -d' ' -f1 /proc/uptime) $*" | tee -a "$LOG"; }

# hard-block state of the first wlan rfkill switch: 1, 0, or "missing"
wlan_hard(){
    for d in /sys/class/rfkill/rfkill*; do
        [ "$(cat "$d/type" 2>/dev/null)" = wlan ] && { cat "$d/hard"; return; }
    done
    echo missing
}
ec_get(){ dd if=$IO bs=1 skip=$REG count=1 2>/dev/null | od -An -tu1 | tr -d ' \n'; }
ec_put(){ printf "\\$(printf %03o "$1")" | dd of=$IO bs=1 seek=$REG count=1 conv=notrunc 2>/dev/null; }

# 开启 EC 写权限: 内置内核直接写 sysfs 参数; 模块内核用 modprobe。
# 仅当 write_support=Y 才算成功。
ec_write_on(){
    i=0
    while [ ! -e "$WPARAM" ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
    [ -e "$WPARAM" ] && echo 1 > "$WPARAM" 2>/dev/null
    if [ "$(cat "$WPARAM" 2>/dev/null)" != Y ]; then
        modprobe ec_sys write_support=1 2>/dev/null
    fi
    [ "$(cat "$WPARAM" 2>/dev/null)" = Y ]
}
# 收回 EC 写权限 (内置: 参数回 0; 模块: 卸载)。
ec_write_off(){
    echo 0 > "$WPARAM" 2>/dev/null
    modprobe -r ec_sys 2>/dev/null
}

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -d /sys/kernel/debug/ec ] || mount -t debugfs none /sys/kernel/debug 2>/dev/null

# wait up to 30s for the Wi-Fi driver to register its rfkill switch
i=0; while [ "$(wlan_hard)" = missing ] && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
H=$(wlan_hard)
if [ "$H" != 1 ]; then log "wlan hard=$H, nothing to do"; exit 0; fi

if [ $MODE = check ]; then
    # 只读模式: 读 io 文件不需要写权限
    log "check: wlan is hard-blocked, EC[$EC_REG]=$(ec_get); would set bit $EC_BIT"
    exit 0
fi

ec_write_on || { log "ERROR: can't enable EC write support ($WPARAM)"; exit 1; }
ORIG=$(ec_get)
case "$ORIG" in
    ''|*[!0-9]*) log "ERROR: can't read EC[$EC_REG]"; ec_write_off; exit 1 ;;
esac
NEW=$((ORIG | BIT))
ec_put $NEW || log "WARN: write to $IO failed (dd)"
OK=0
for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    [ "$(wlan_hard)" = 0 ] && { OK=1; break; }
done
if [ $OK = 1 ]; then
    log "unblocked: EC[$EC_REG] $ORIG -> $NEW, radio enabled after ${i}s"
else
    log "FAILED: EC[$EC_REG] $ORIG -> $NEW didn't release the RF kill, restoring $ORIG"
    ec_put $ORIG || log "ERROR: restore failed!"
fi
ec_write_off
exit 0