# NOH-AN00-temp-root

华为 Mate 40 Pro（NOH-AN00 / HWNOH）临时 Root + Magisk + Zygisk Next + Vector（LSPosed 继任）完整方案。

适用固件：**HarmonyOS 4.2.0.196(C00E182R7P6)**，内核 `5.10.43`。基于 CVE-2026-43499（IonStack-HW）。

> ⚠️ 这是针对特定固件的临时（live）方案：重启后 root/Magisk 栈会丢失，需要重新激活。请先看懂「免责声明」再用。

---

## 目录

- [它是怎么工作的](#它是怎么工作的)
- [前置条件](#前置条件)
- [快速开始](#快速开始)
- [三种激活方式](#三种激活方式)
- [开机自动恢复](#开机自动恢复)
- [文件结构](#文件结构)
- [常见问题](#常见问题)
- [适配其他固件版本](#适配其他固件版本)
- [环境变量](#环境变量)
- [免责声明](#免责声明)
- [许可与致谢](#许可与致谢)

---

## 它是怎么工作的

一句话：利用内核漏洞拿到 `uid=0` 并把 SELinux 钉成 permissive，然后在内存里拉起 Magisk（`su` 放在 `/debug_ramdisk`），再注入 Zygisk Next + Vector，实现「不改动系统分区」的临时 Root。

链路（每一步失败都必须 reboot 重来）：

```
1. KASLR 基址泄露 + futex requeue + fake fops / CFI jump table
       ↓ 拿到 uid=0（rootsvc，sid=73）
2. hvc3 rootsvc 装假 policydb → SELinux permissive（异步生效！）
       ↓ 必须能写 /data/system 才算过关（uid=0 ≠ permissive）
3. mount tmpfs /debug_ramdisk → Magisk live setup → 原生 su
       ↓ 只在开机早期窗口（uptime < 120s）挂得上
4. Zygisk Next（ZN）注入所有 zygote
       ↓
5. Vector（vectord）装上框架 + 管理器
       ↓
6. 探针验证 R=0 / M V L X 齐全 / B=1
```

两个关键点决定成功率，失败是概率性的：

- **CFI stage**：改写 `misc_fops` 那一步可能写不进去（`cfi stage failed step=4`）。
- **permissive 时序**：policydb 重定向异步生效，早于它去挂 tmpfs 必报 `Permission denied`。

所以脚本会反复 reboot 换 KASLR 基址重试，撞对一次就一路装完。

---

## 前置条件

| 项目 | 要求 |
|---|---|
| 设备 | 华为 Mate 40 Pro，NOH-AN00 / HWNOH |
| 固件 | HarmonyOS 4.2.0.196(C00E182R7P6)，内核 5.10.43（换版本需重做偏移，见下文） |
| PC | Windows（自动恢复用 PowerShell watcher），装 Git for Windows（提供 bash） |
| 工具 | `adb`（在 PATH 里），Python 3 |
| 连接 | USB 数据线，已开 USB 调试并授权本机 |
| 网络 | 仅首次需要：`prepare_magisk.sh` 从 GitHub 下载 Magisk v31.1 arm64 二进制 |
| 防护 | 关闭或绕过「USB 调试（仅充电）」限制；锁屏状态可能影响 adb root 命令 |

---

## 快速开始

只有三步，跑通就是全栈 root。

### 1. 一键部署设备端文件

在 Git Bash 里（仓库根目录）：

```bash
export MSYS_NO_PATHCONV=1
bash scripts/deploy.sh
```

它会把预编译 so、`target.conf`、su、设备端脚本、模块包推到 `/data/local/tmp/`，并从 Magisk 官方 release 下载 arm64 二进制补齐 `magisk-adb`（这是唯一联网步骤）。多台设备时：

```bash
NOH_DEVICE=<serial> bash scripts/deploy.sh
```

### 2. 激活

**推荐**——PowerShell 里一键跑完整链：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -Once
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -Status
```

日志末尾出现 `STABLE -- full stack up` 即成功。没成就再跑一两次（内部会自动 reboot 重试）。

### 3. 验证

```bash
python scripts/nsu.py probe_stack.sh 40
```

健康状态：

```
R=0          # root（uid=0）
M=2769       # magiskd 的 pid
V=21316      # vectord 的 pid
L=3          # libzygisk 注入到 zygote 的数量
X=3          # zygisk_vector 注入数
B=1          # boot_completed
```

`R/M/V/L/X` 齐全就齐活。

---

## 三种激活方式

### 方式 A：自动（推荐）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -Once
```

一条命令包办：检测开机 → root → 等 permissive → 挂 tmpfs 起 Magisk → 装 ZN/Vector → 探针验证。内部失败会多轮 reboot 重试。`-Once` 处理一次开机周期后退出。

### 方式 B：开机自动恢复（watcher / 计划任务）

```powershell
# 前台守护，每 15 秒轮询一次新开机
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -Daemon

# 注册 Windows 计划任务（登录时 + 每 5 分钟触发 -Once，无需管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -InstallTask
```

详见 [开机自动恢复](#开机自动恢复)。

### 方式 C：完全手动（自己掌控每一步）

Git Bash 里按顺序跑，每步的判据写在后面：

```bash
cd <仓库根目录>
export MSYS_NO_PATHCONV=1

# 1) 重新 root（失败自动 reboot 重试，最多 8 次开机）
bash scripts/retry_root.sh 8
grep 'ROOT CONFIRMED' retry_root.log
# 判据：出现 *** ROOT CONFIRMED at attempt N ***

# 2) 验证 permissive（uid=0 不算数，必须能写 /data/system）
python scripts/rootdo.py 'touch /data/system/.permtest && rm -f /data/system/.permtest && echo PERMISSIVE_OK || echo PERMISSIVE_NO' 20
# 判据：PERMISSIVE_OK；否则 adb reboot，从第 1 步重来

# 3) 挂 tmpfs + 起 Magisk（顺序不能反）
python scripts/rootdo.py 'umount -l /debug_ramdisk 2>/dev/null; mount -t tmpfs -o mode=0755 magisk /debug_ramdisk 2>&1; grep -q " /debug_ramdisk " /proc/mounts && echo TMPFS_READY || echo TMPFS_FAIL' 40
python scripts/rootdo.py 'cd /data/local/tmp/magisk-adb && FORCE=1 sh setup.sh up' 200
python scripts/nsu.py probe_stack.sh 30
# 判据：R=0 且 M 是非空 pid；否则 reboot 从第 1 步重来

# 4) ZN 安装 + 注入
python scripts/nsu.py step_zn.sh 200
python scripts/nsu.py step_setup1.sh 200
python scripts/nsu.py probe_inject.sh 30
# 判据：L >= 1

# 5) Vector + vectord + 管理器
python scripts/nsu.py step_vector.sh 220
python scripts/nsu.py step_vectord.sh 220
python scripts/nsu.py step_manager.sh 220

# 6) 总验证
python scripts/nsu.py probe_stack.sh 40
```

任一步失败的处理原则：**root/permissive/tmpfs 阶段失败 → 直接 `adb reboot`，等开机后从第 1 步重来**（CFI stage 已经丢了，同一次开机救不回来）。

---

## 开机自动恢复

live 方案重启即丢。PC 侧 watcher 检测新开机后自动重跑整链。

```powershell
# 注册计划任务：登录时 + 每 5 分钟触发一次 -Once（当前用户，无需管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\autoroot.ps1 -InstallTask

# 日常管理
Get-ScheduledTask -TaskName "NOH-AN00-Autoroot"          # 查看状态
Disable-ScheduledTask -TaskName "NOH-AN00-Autoroot"      # 暂停（手动激活前先停，避免抢锁）
Enable-ScheduledTask  -TaskName "NOH-AN00-Autoroot"      # 恢复
```

watcher 的关键设计：

- 用 `/proc/uptime` 的**单调性**判新开机，不用 `boot_id`（exploit 会改写 `sysctl_bootid`）。
- 栈完整时不动；栈丢了且 uptime 较老（>120s）就先 reboot 进早期窗口再开干。
- 内部多轮重试 + 崩溃保护：连续不稳定开机达到 `MAX_UNSTABLE` 会 disable `zygisksu` + `zygisk_vector`，防 bootloop。
- **单实例锁** `.autoroot.lock`：手动跑 `-Once` 前确认没有别的 watcher 在跑，否则只会打印 `another watcher holds lock, skip`。若 watcher 僵死但锁残留，删掉锁文件即可。
- 用 PowerShell 而非 Git Bash 后台循环：后者在 Windows 上会耗尽 Cygwin fork 句柄（`fork: Resource temporarily unavailable`）。

**限制**：依赖 PC 常开机 + USB 连接。手机重启时 PC 不在线就没法自动恢复，得回头手动跑一次 `-Once`。

---

## 文件结构

```
NOH-AN00-temp-root/
├── README.md                       # 本文件
├── .gitignore                      # 忽略日志/状态/锁/下载的二进制
├── exploit/
│   ├── target.conf                 # ★ 4.2.0.196 的 54 项内核偏移（核心资产）
│   ├── build/NOH-AN00/bin/         # 预编译产物，开箱即用
│   │   ├── cve-2026-43499          #   主 exploit ELF（推到手机为 noh420-cve.so）
│   │   ├── cve-exp64               #   64 位提权载荷
│   │   └── hu                      #   helper
│   └── IonStack-HW/                # 上游完整源码（Apache-2.0 + NOTICE）
│       ├── Makefile                # 含 NOH-AN00 目标；务必链接 src/target_rt.c
│       ├── src/targets/NOH-AN00/   # 机型适配源码（slide/fops/rootsvc/selinux_spoof…）
│       ├── src/target_rt.[ch]      # 运行时偏移表读取（缺它 so 加载报 tgt_off 未定义）
│       ├── target_generator/       # 从固件 kallsyms / IKCONFIG 生成偏移
│       └── LICENSE / NOTICE / ARCHITECTURE.md / OPTIMIZATION.md
├── modules/
│   ├── zygisknext.zip              # Zygisk Next 1.5.3
│   ├── vector.zip                  # Vector v2.2（LSPosed 继任）
│   └── manager.apk                 # Vector 管理器 org.matrix.vector.manager
└── scripts/
    ├── deploy.sh                   # ★ 一键部署所有设备端文件
    ├── prepare_magisk.sh           # ★ 从 Magisk v31.1 官方 release 下载 arm64 二进制
    ├── magisk-device-noh.sh        # 设备端 setup.sh（Magisk live up/down）
    ├── autoroot.ps1                # ★ Windows watcher（-Once/-Daemon/-Status/-InstallTask）
    ├── autoroot.sh                 # Bash 版 watcher（Windows 上不建议，fork 句柄耗尽）
    ├── retry_root.sh               # 反复 reboot 换 KASLR 撞 root + permissive
    ├── rootdo.py                   # 经 file-root 通道在手机上执行 root 命令（长超时）
    ├── nsu.py                      # 经 /debug_ramdisk/su -c 执行设备端脚本
    ├── gen_target_conf.py          # 从提取的符号生成 target.conf
    ├── huawei_extract.py           # 从 UPDATE.APP 提取分区镜像
    ├── multidl.py                  # 分段并行下载 OTA
    ├── guard_disable.sh            # 连续失败时 disable 模块，防 bootloop
    ├── probe_stack.sh              # 全栈探针（R/M/V/L/X/B）
    ├── probe_inject.sh             # zygote 注入探针
    ├── su                          # file-root 的 su wrapper
    └── step_*.sh                   # 各安装步骤（zn / setup1 / vector / vectord / manager）
```

---

## 常见问题

| 现象 | 原因 | 处理 |
|---|---|---|
| `[1/5] exploit root` 看着卡住不动 | 单轮 su 轮询最长约 3 分钟，输出要等整步结束才刷出 | 正常，别动；日志 `retry_root.log` 里能看到 ATTEMPT 进度 |
| 反复 `uid=0 but permissive not live` | 这把的 CFI stage 丢了 | 脚本会自动 reboot 重试，别手动干预 |
| `mount /debug_ramdisk: Permission denied` | root 后 permissive 还没异步生效 | 过第 2 步 `/data/system` 写验证再挂载 |
| tmpfs 挂载总失败 | uptime 超过 120s，过了早期窗口 | reboot 后趁开机早期（uptime<30s 最佳）重来 |
| `cfi stage failed step=4` | misc_fops 没写进去 | 概率失败，reboot 换基址重试 |
| zygote 注入探针显示 `L=0` | `pidof` 取到旧 pid，或模块挂载顺序不对 | 遍历所有 zygote 复核；重跑 step_zn + step_setup1 |
| `magiskpolicy --live` 崩 | NOH 上不兼容 | 脚本已跳过，别自己加回来 |
| NOH 原生 Zygisk  tombstone | 与本机不兼容 | 用 Zygisk Next（ZN）替代，别开原生 Zygisk |
| `pm install` 装不上管理器 | HarmonyOS 卡版本号 | 用 `pm install -r -d --user 0` |
| Git Bash watcher 报 `fork: Resource temporarily unavailable` | Cygwin fork 句柄耗尽 | 用 PowerShell `autoroot.ps1` |
| watcher 僵死、日志几分钟不动、锁还在 | 进程死了但锁没释放 | 确认进程不存在后删 `.autoroot.lock`，重启 adb server 再跑 |
| `another watcher holds lock, skip` | 已有 watcher 持有锁 | 等它跑完；或确认僵死后删锁 |
| adb 设备列表空了 | USB 重新枚举/掉线 | 重启 adb server；物理重插线、换 USB 口、接受调试授权 |
| 多设备（如 emulator-5554）干扰 | 推错设备 | 用 `NOH_DEVICE=<serial>` 锁定 |
| PowerShell 报 `无法覆盖变量 PID` | 旧脚本用 `$pid` 撞上内置只读 `$PID` | 已修为 `$lockPid`，用本发布包脚本不会有此问题 |

---

## 适配其他固件版本

`target.conf` 只对 **4.2.0.196(C00E182R7P6) / kernel 5.10.43** 有效。换固件必须重做偏移表，否则 exploit 必崩：

1. 下载对应固件 `UPDATE.APP`，用 `scripts/huawei_extract.py` 提取 `boot.img`。
2. 解出 gzip 内核，用 `vmlinux-to-elf` 生成 ELF，提取 `kallsyms` / IKCONFIG 符号。
3. 用 `scripts/gen_target_conf.py`（或 `exploit/IonStack-HW/target_generator/generate_target.py`）生成 `target.conf`。
   - 格式：`NAME=0xVALUE`，**无 `TGT_` 前缀、LF 换行**（CRLF 会导致 `applied=0`）。
4. 核对 CFI 符号尺寸，例如 `worker_thread` / `rcu_gp_kthread` 的 jump-table 尺寸，改 `src/targets/NOH-AN00/slide.c`。
5. 更新 `target.h`、`selinux_spoof.c` 里的 fingerprint、DATA_DUMP、scratch 页地址。
6. 重编 exploit（`make`）：Makefile 里**务必链接 `src/target_rt.c`**，否则 so 加载缺 `tgt_off`。
7. 用新产物替换 `exploit/build/NOH-AN00/bin/`，重新 `deploy.sh`。

---

## 环境变量

| 变量 | 用途 | 默认值 |
|---|---|---|
| `NOH_DEVICE` | 锁定目标设备 serial | 自动检测首台非 emulator 设备 |
| `NOH_BASH` | 指定 `bash.exe` 路径（autoroot.ps1 用） | 依次探测 PATH、Git for Windows 常见安装路径 |

例：

```bash
NOH_DEVICE=PQY0000000 bash scripts/deploy.sh
```

```powershell
$env:NOH_BASH = "C:\Program Files\Git\bin\bash.exe"
```

---

## 免责声明

本项目仅用于**你自己的设备**在合法授权范围内的技术研究与学习。它利用内核漏洞获取 root 并修改运行时 SELinux 状态，可能导致：系统不稳定、数据丢失、应用闪退、失去保修，或与设备厂商条款冲突。请务必：

- 在操作前完整备份数据；
- 只在自己拥有并有权修改的设备上使用；
- 遵守所在地法律法规。

作者与上游贡献者不对任何直接或间接损失负责。使用者自行承担全部风险。

---

## 许可与致谢

- 上游 exploit **IonStack-HW** 由 qwe28256 开发，采用 **Apache-2.0** 许可证（见 `exploit/IonStack-HW/LICENSE` 与 `NOTICE`）。
- Magisk（topjohnwu）、Zygisk Next、Vector / LSPosed 各遵循其上游许可证。本仓库不分发 Magisk 二进制，`prepare_magisk.sh` 只从官方 release 下载。
- 感谢所有公开分析 CVE-2026-43499 与内核提权技术的研究者。
