# Toughbook Wi-Fi EC Unblock

Fixes Panasonic Toughbook laptops whose Wi-Fi comes up **hard-blocked at every boot** until the physical wireless switch is flipped off and back on.

- Confirmed working on **Panasonic CF-52** (CF-52PGNBX1M, RTL8723AE, Debian 13 / kernel 6.12) — installed as a systemd boot service, Wi-Fi connects automatically after reboot without touching the switch.
- Based on the CF-19 fix it is compatible with; the same EC mechanism applies to the Toughbook class.

## Problem

After every boot:

- `rfkill list` shows the Wireless LAN **hard blocked** even though the side wireless switch is ON
- Flipping the switch off/on restores Wi-Fi — until the next reboot
- `rfkill unblock all` does nothing (it only clears *soft* blocks)

## Cause

The wireless switch does not talk to the Wi-Fi card directly. The embedded controller (EC) reads the switch and drives the card's **W_DISABLE#** pin (pin 20 of the mini-PCIe slot). At power-on the EC leaves W_DISABLE# asserted and only releases it when it sees the switch *move*. On Windows the vendor's Wireless Switch Utility re-enables the radio at boot; Linux has no default equivalent.

Snapshot evidence (CF-52): EC RAM byte **0xA7** reads `0x00` while the radio is stuck and `0x02` once it works — identical to the CF-19. Setting bit 1 of EC[0xA7] releases W_DISABLE# immediately; afterwards the physical switch keeps working normally (off still disables the radio).

## Contents

| File | Purpose |
|---|---|
| `wlan-ec-unblock.sh` | The fix. Acts only while the radio is actually hard-blocked, restores the original EC byte if the write doesn't help, revokes EC write access afterwards. Logs one line per run to `/var/log/wlan-ec-unblock.log`. |
| `wlan-ec-unblock.service` | systemd oneshot: runs the fix at boot, ordered before NetworkManager. |
| `find-ec-byte.sh` | Interactive **read-only** helper: snapshots EC RAM in the stuck and working states and diffs them — for adapting the fix to other models. |
| `tools/ec-snapshot.sh` | Upstream's single-shot read-only EC snapshot (from the original repo, MIT). |

## Requirements

- Linux with systemd (tested: Debian 13, kernel 6.12)
- root
- EC debugfs interface: kernel config `CONFIG_ACPI_EC_DEBUGFS` (`y` or `m`), debugfs mounted (Debian mounts it at boot via `sys-kernel-debug.mount`)
- `ec_sys` available. **Note:** on Debian 6.12 kernels it is built into the kernel (`(builtin)` in `modinfo`), where `modprobe ec_sys write_support=1` silently does nothing. The script handles both cases: it writes `/sys/module/ec_sys/parameters/write_support` directly (built-in kernels) and falls back to `modprobe ... write_support=1` (module kernels).

## Install

```sh
sudo install -m 0755 wlan-ec-unblock.sh /usr/local/sbin/wlan-ec-unblock.sh
sudo install -m 0644 wlan-ec-unblock.service /etc/systemd/system/wlan-ec-unblock.service
sudo systemctl enable wlan-ec-unblock.service
```

You can also test once by hand first (safe — it only writes to the EC when the radio is hard-blocked):

```sh
sudo sh wlan-ec-unblock.sh --check   # read-only report of current state
sudo sh wlan-ec-unblock.sh           # attempt the unblock
rfkill list                          # Wireless LAN should now be unblocked
```

## Verify

After the next reboot, without touching the switch:

```sh
rfkill list                          # Wireless LAN: Hard blocked: no
cat /var/log/wlan-ec-unblock.log     # "unblocked: EC[0xA7] 0 -> 2, radio enabled after Ns"
```

## Uninstall

```sh
sudo systemctl disable --now wlan-ec-unblock.service
sudo rm /etc/systemd/system/wlan-ec-unblock.service /usr/local/sbin/wlan-ec-unblock.sh
```

## Adapting to other models

The EC register may differ between models and BIOS versions. The script accepts overrides:

```sh
sudo EC_REG=0x02 EC_BIT=0x04 sh /usr/local/sbin/wlan-ec-unblock.sh
```

To find your machine's byte, run `sudo sh find-ec-byte.sh` (read-only): it snapshots EC RAM right after boot while the radio is stuck, asks you to flip the physical switch, snapshots again, and diffs the two captures. A byte that differs the same way across two separate boot experiments (and doesn't drift between two captures in the *same* state — timers/battery/thermal bytes do) is your candidate. If you find one, please open an issue with your model, BIOS version and the byte.

Known values:

- CF-19 MK4: EC[0xA7] bit 1 (`0x02`) — upstream fix
- CF-52 (CF-52PGNBX1M): EC[0xA7] bit 1 (`0x02`) — **confirmed, shipped here**
- CF-52 untested candidates from the same diff: EC[0x02] `0x00`→`0x04` (set bit); EC[0xf2] `0x21`→`0x00` (bit-*clearing* — an OR-write script can't express it, needs a manual write of `0x00`)

## Safety

- The script writes only the EC byte that the EC itself sets in normal switch operation, only while the radio is stuck, restores the original value if the write doesn't release the block, and turns EC write access back off afterwards.
- Worst case (EC confusion): full power drain — unplug the AC adapter and remove the battery for a few seconds (Toughbook batteries are removable).
- The kernel documents `ec_sys write_support` as "Dangerous"; this script never leaves EC write access enabled.

## Hardware fallback

If no EC byte can be found: cover pin 20 (W_DISABLE#) on the mini-PCIe card edge connector with a small piece of Kapton tape. The EC can then never disable the radio; the side switch stops working (use `nmcli radio wifi off` / `rfkill block wifi` instead).

## Credits / License

Based on [cf19-wifi-rfkill-fix](https://github.com/mjdeiter/cf19-wifi-rfkill-fix) by Matt Deiter (MIT), https://github.com/mjdeiter/cf19-wifi-rfkill-fix — the EC-register mechanism and the original unblock script. The CF-52 adaptation, the built-in-kernel write-enable fix, and the interactive byte finder were added here. MIT — see `LICENSE`.

---

# 中文版

修复松下 Toughbook 笔记本**每次开机 Wi-Fi 都被硬阻断**、必须把侧面无线开关拨到关再拨到开才能用的问题。

- 已在 **Panasonic CF-52**(CF-52PGNBX1M,RTL8723AE,Debian 13 / kernel 6.12)实测成功:注册为 systemd 开机服务后,重启不用碰开关,Wi-Fi 自动连接。
- 基于 CF-19 的修复,两者 EC 机制相同,适用于 Toughbook 一类机型。

## 问题现象

每次开机后:

- 侧面无线开关明明在【开】的位置,`rfkill list` 却显示 Wireless LAN 被 **hard blocked**
- 把开关拨到【关】再拨回【开】,Wi-Fi 恢复——但下次开机又坏
- `rfkill unblock all` 无效(它只能解"软"阻断,解不开 EC 驱动的硬阻断)

## 原因

无线开关并不直接连接网卡,而是由 EC(嵌入式控制器)读取,再由 EC 拉低网卡的 **W_DISABLE#** 引脚(mini-PCIe 插槽 pin 20)。开机时 EC 默认保持 W_DISABLE# 置位(Wi-Fi 被关),只有检测到开关被"拨动过"才释放。Windows 下厂商的 Wireless Switch Utility 驱动会在开机时自动打开无线电;Linux 没有默认对应机制。

快照证据(CF-52):EC RAM 的 **0xA7** 字节在卡住状态读作 `0x00`,恢复正常后是 `0x02`——与 CF-19 完全一致。置位 EC[0xA7] 的 bit 1 即可立即释放 W_DISABLE#;之后物理开关仍然正常(拨到关照样能断 Wi-Fi)。

## 安装

```sh
sudo install -m 0755 wlan-ec-unblock.sh /usr/local/sbin/wlan-ec-unblock.sh
sudo install -m 0644 wlan-ec-unblock.service /etc/systemd/system/wlan-ec-unblock.service
sudo systemctl enable wlan-ec-unblock.service
```

也可以先手动跑一次测试(安全——只有确实处于硬阻断状态才会写 EC):

```sh
sudo sh wlan-ec-unblock.sh --check   # 只读报告当前状态
sudo sh wlan-ec-unblock.sh           # 执行解锁
rfkill list                          # Wireless LAN 应已解除阻断
```

## 验证

下次重启后,不碰开关:

```sh
rfkill list                          # Wireless LAN: Hard blocked: no
cat /var/log/wlan-ec-unblock.log     # "unblocked: EC[0xA7] 0 -> 2, radio enabled after Ns"
```

## 适配其他机型

不同型号/BIOS 的 EC 寄存器可能不同,脚本支持环境变量覆盖:

```sh
sudo EC_REG=0x02 EC_BIT=0x04 sh /usr/local/sbin/wlan-ec-unblock.sh
```

找你机器对应字节的方法:运行 `sudo sh find-ec-byte.sh`(只读)——它在开机卡住状态拍一次 EC RAM 快照,提示你拨动物理开关,再拍一次,然后对比两次差异。在两次开机实验中都以同样方式变化、且不在同一状态下自行漂移(计时器/电池/温度类字节会漂移)的字节就是候选。找到后欢迎提 issue,附上型号、BIOS 版本和字节值。

已知值:

- CF-19 MK4:EC[0xA7] bit 1(`0x02`)——上游修复
- CF-52(CF-52PGNBX1M):EC[0xA7] bit 1(`0x02`)——**已确认,本包采用**
- CF-52 同批快照中的未测候选:EC[0x02] `0x00`→`0x04`(置位);EC[0xf2] `0x21`→`0x00`(清位——按位或的脚本无法表达,需手动写入 `0x00`)

## 注意事项

- 脚本只写 EC 在正常拨开关时自己会写的字节,且只在确实被硬阻断时写;写入无效会自动还原原值,结束后收回 EC 写权限,不长期开放。
- 最坏情况(EC 混乱):完全断电重置——拔电源适配器 + 卸下电池几秒(Toughbook 电池可拆)。
- 内核文档将 `ec_sys write_support` 标注为 "Dangerous";本脚本用完即收回。

## 硬件兜底

如果找不到 EC 字节:用 Kapton 胶带遮住 mini-PCIe 网卡金手指的 pin 20(W_DISABLE#),EC 就永远无法关断无线电;代价是侧面开关失效(改用 `nmcli radio wifi off` / `rfkill block wifi`)。

## 致谢 / 许可

基于 Matt Deiter 的 [cf19-wifi-rfkill-fix](https://github.com/mjdeiter/cf19-wifi-rfkill-fix)(MIT)——EC 寄存器机制与原始解锁脚本。本包的 CF-52 适配、内置内核写权限修复、交互式找字节工具为新增。MIT,见 `LICENSE`。