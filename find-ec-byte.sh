#!/bin/sh
# find-ec-byte.sh: 找出 EC 里控制 WiFi 的字节 (只读 EC, 不写)
# 适用: Panasonic Toughbook 一类"开机 WiFi 被硬阻断、拨动开关才恢复"的机型
# 用法: sudo sh find-ec-byte.sh
OUT=${OUT:-./ec-snapshots}
mkdir -p "$OUT"

snap() {
    modprobe ec_sys 2>/dev/null || true
    if [ ! -r /sys/kernel/debug/ec/ec0/io ]; then
        echo "错误: 读不到 /sys/kernel/debug/ec/ec0/io (需要 root + debugfs + ec_sys)" >&2
        exit 1
    fi
    F="$OUT/$(date +%Y%m%d-%H%M%S)-$1.txt"
    {
        echo "date $(date '+%F %T')  uptime $(cut -d' ' -f1 /proc/uptime)  kernel $(uname -r)"
        echo "RFKILL:"
        for d in /sys/class/rfkill/rfkill*; do
            [ -e "$d/type" ] && echo "  $(cat $d/type) $(cat $d/name) soft=$(cat $d/soft) hard=$(cat $d/hard)"
        done
        echo "EC:"
        od -A x -t x1 -v /sys/kernel/debug/ec/ec0/io
    } > "$F"
    echo "$F"
}

echo "== 当前 WiFi rfkill 状态 =="
for d in /sys/class/rfkill/rfkill*; do
    [ "$(cat $d/type 2>/dev/null)" = wlan ] && \
        echo "  wlan: hard=$(cat $d/hard) soft=$(cat $d/soft)  (hard=1 表示被硬件开关卡住)"
done
echo
echo "请确认: 机身侧面的无线开关在【开】的位置, 但现在 WiFi 不可用。"
echo "(如果 WiFi 已经能用或开关在关的位置, 请先调整好再继续)"
echo "确认好后按回车开始第一次快照..."
read x

S1=$(snap stuck)
echo "已保存卡住状态快照: $S1"
echo
echo "现在请把无线开关【拨到关, 再拨到开】, 等 WiFi 连上 (约半分钟)。"
echo "WiFi 能用了以后按回车拍第二张快照..."
read x

S2=$(snap working)
echo "已保存正常状态快照: $S2"
echo
echo "===== 差异 (上=卡住状态, 下=正常状态) ====="
diff "$S1" "$S2" || true
echo "===== 差异结束 ====="
echo
echo "请把上面这段差异输出保存下来 (两个快照文件也在 $OUT/ 里)。"
echo "卡住与正常的差异字节中, 在两次开机实验中始终一致变化的那个就是候选;"
echo "电池/温度/计时器类字节会自行漂移, 可以排除。"