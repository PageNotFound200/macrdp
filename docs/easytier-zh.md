# macrdp EasyTier 管理手册（简体中文）

<!-- (our-fork 41) 中文管理员手册：安装、预设应用、Windows 端连接、验收清单、
     常见问题与已知限制。预设与安装器由本项目 fork 提供（our-fork 20–22）；
     英文对照见 easytier.md（our-fork 40）。 -->

> 面向管理员。英文版见 [easytier.md](easytier.md)。文中
> `packaging/presets/easytier-direct.env`、`packaging/presets/easytier-relay.env`、
> `packaging/install-easytier-preset.sh` 由**本项目 fork 提供**（上游 macrdp 没有
> 这些文件，编号 (our-fork 20)–(our-fork 22)）。

场景：Windows 客户端 `mstsc` 通过 EasyTier 虚拟网络连接本机
`<easytier-ip>:3390`。macrdp 只在可信网络内监听，不做公网暴露，也不做路由器
端口映射。

## 1. 前置条件与交付物

- Mac：Apple 芯片，macOS 14 及以上；macrdp.app 已构建并安装；知道当前 Mac
  账户的短用户名与密码（RDP 登录用）。
- Windows：Windows 10/11 与自带远程桌面连接（`mstsc`）；已安装 EasyTier 并加入与
  Mac 相同的网络；能 ping 通 Mac 的 EasyTier 虚拟 IP。
- 本机 EasyTier 已运行并加入网络。RDP 连接依赖组网在线；启动 macrdp 不会启动
  EasyTier。
- 不设公网端口映射；Mac 与 Windows 两端都保持加入同一 EasyTier 网络。

| 文件 | 用途 | 编号/来源 |
|---|---|---|
| `packaging/presets/easytier-direct.env` | 直连路径预设：RDP UDP 多传、EGFX 迁移、有损 AAC、自适应码率、Ctrl→Cmd、Keychain | 本项目 fork 提供，(our-fork 20) |
| `packaging/presets/easytier-relay.env` | 中继/高延迟预设：UDP 三个键显式置 0，加 AAC、自适应码率、Ctrl→Cmd、Keychain | 本项目 fork 提供，(our-fork 21) |
| `packaging/install-easytier-preset.sh` | 把预设合并进 `config.env`（支持 `--dry-run`、`--config`、`--restart`） | 本项目 fork 提供，(our-fork 22) |
| `docs/easytier.md` | 英文部署指南：抓包判定、回退细节 | (our-fork 40) |
| `docs/easytier-zh.md` | 本手册 | (our-fork 41) |

## 2. 安装 macrdp、控制器与 LaunchAgent

以下步骤只写入用户目录与登录钥匙串；装到 `~/Applications` 不需要管理员权限。

### 2.1 菜单栏控制器（推荐）

```bash
# 从仓库构建并安装到当前用户目录
APP_DIR="$HOME/Applications" packaging/make-app.sh
APP_DIR="$HOME/Applications" gui/make-tray-app.sh
open "$HOME/Applications/macrdpController.app"
```

在控制器里点击 **Start Server**：它会把 Mac 账户密码存入登录钥匙串（服务
`macrdp`，账户为短用户名），并安装、启动 LaunchAgent
`com.clintcan.macrdp`。菜单栏图标变亮即服务在运行。

装到 `/Applications`（脚本默认位置）时，当前用户对该目录有写权限即可直接安装；
两个脚本都接受 `APP_DIR` 与 `BUNDLE_PREFIX`，二者在服务器、控制器、LaunchAgent
三处必须保持一致（默认 `com.clintcan`）。

### 2.2 命令行方式

```bash
# 1) 把 Mac 账户密码写入登录钥匙串（手动步骤）
security add-generic-password -s macrdp -a "$(id -un)" -w 'YOUR_PASSWORD'
#    已有条目时用 -U 更新：
#    security add-generic-password -U -s macrdp -a "$(id -un)" -w 'YOUR_PASSWORD'

# 2) 安装 LaunchAgent（APP_DIR 要与 app 的安装位置一致）
APP_DIR="$HOME/Applications" packaging/install-launchagent.sh
```

`install-launchagent.sh` 的流程：首次用 `packaging/config.env.example` 初始化
`~/Library/Application Support/macrdp/config.env`（已有文件则保留），渲染
`~/Library/LaunchAgents/com.clintcan.macrdp.plist`，然后 bootstrap 并启动。

命令行里的 `YOUR_PASSWORD` 会进入 shell 历史。更稳妥的做法是用控制器的
Start Server，或先读入变量再传参：

```bash
read -rs MACRDP_PW              # 输入不回显
security add-generic-password -s macrdp -a "$(id -un)" -w "$MACRDP_PW"
unset MACRDP_PW
```

### 2.3 系统权限（TCC：屏幕录制与辅助功能）

系统设置 → 隐私与安全性 → **屏幕录制**，勾选 `macrdp.app`；同一处
**辅助功能**，勾选 `macrdp.app`。控制器的 **Permissions** 面板显示两项授权状态，
**Refresh status** 可复查，**Setup Guide** 提供带图步骤。

授权或修改配置后重启服务：

```bash
launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp
```

TCC 授权绑定代码签名身份：用 ad-hoc 签名每次重建都会改变身份，系统会重新要求
授权；需要长期保留授权时，用固定的签名身份构建（见
[packaging/README.md](../packaging/README.md)）。

### 2.4 检查服务状态

```bash
launchctl print gui/$(id -u)/com.clintcan.macrdp | grep -E 'state|pid'
lsof -nP -iTCP:3390 -sTCP:LISTEN
tail -n 20 ~/Library/Logs/macrdp.log
```

## 3. 应用 EasyTier 预设

先启动 EasyTier 并记下 Mac 的虚拟 IP。查看预设会改动哪些键：

```bash
packaging/install-easytier-preset.sh direct --dry-run
```

按链路选择预设：

```bash
# 直连（P2P、低丢包、低延迟）：开启 RDP UDP 多传、EGFX 迁移、有损 AAC 音频
packaging/install-easytier-preset.sh direct --restart

# 中继 / 高延迟 / 抖动：纯 TCP，UDP 三键显式置 0
packaging/install-easytier-preset.sh relay --restart
```

`--restart` 等价于写入后再执行：

```bash
launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp
```

不确定链路情况时先用 `relay`（纯 TCP，最稳）；测得直连 TCP RTT 低于 80 ms
后再试 `direct`。

安装器的行为：

- 默认目标为 `~/Library/Application Support/macrdp/config.env`；文件缺失时先用
  `packaging/config.env.example` 初始化。
- 只重写预设列出的 8 个键；其余行（注释、空行、其他键、文件顺序）保持原样。
- 幂等：重复应用同一预设不产生改动；真实写入前把旧文件备份为 `<config>.bak`、
  `.bak.1`、`.bak.2`……，旧备份不会被覆盖。
- `--config PATH` 指向其他文件（演练或暂存）；此时 `--restart` 被跳过。演练示例：

```bash
cp packaging/config.env.example /tmp/macrdp-easytier-test.env
packaging/install-easytier-preset.sh relay --config /tmp/macrdp-easytier-test.env --dry-run
```

- `EXTRA_FLAGS` 中残留的 `--enable-udp-multitransport`、`--udp-migrate-egfx`、
  `--enable-lossy-audio` 优先于预设里的对应键；切 relay 之前先清掉这些标志。

| `config.env` 键 | 命令行等价 | direct | relay | 作用 |
|---|---|---|---|---|
| `BIND` | `--bind` | `0.0.0.0:3390` | `0.0.0.0:3390` | 在所有接口上监听；开启多传时 UDP 共用同一端口 |
| `ENABLE_UDP_MULTITRANSPORT` | `--enable-udp-multitransport` | `1` | `0` | 向声明支持多传的客户端发起 MS-RDPEMT UDP 邀请 |
| `UDP_MIGRATE_EGFX` | `--udp-migrate-egfx` | `1` | `0` | 把 EGFX（H.264）迁到可靠 UDP 隧道（实验性） |
| `ENABLE_AAC` | `--enable-aac` | `1` | `1` | AAC 音频；有损音频必需，对一般链路也有益 |
| `ENABLE_LOSSY_AUDIO` | `--enable-lossy-audio` | `1` | `0` | 有损 UDP/DTLS 隧道音频（1+1 冗余），隐含多传 |
| `ADAPTIVE_BITRATE` | `--adaptive-bitrate` | `1` | `1` | 拥塞响应的 H.264 码率控制，TCP 与 UDP 路径都生效 |
| `MAP_CTRL_TO_CMD` | `--map-ctrl-to-cmd` | `1` | `1` | Ctrl 映射为 Cmd，便于 Mac 快捷键 |
| `USE_KEYCHAIN` | `--keychain` | `1` | `1` | 从钥匙串读取账户密码 |

`ENABLE_H264=1` 默认开启，EGFX 迁移与有损音频都依赖它。relay 显式写 0，因此也能
覆盖之前应用过的 direct。预设保持审计、连接防护、显示、音频等其他键的原值；完整
键表见 [configuration.md](configuration.md) 与
[packaging/config.env.example](../packaging/config.env.example)。

控制器的“允许通过网络连接”开关只会在 `127.0.0.1:<端口>` 与 `0.0.0.0:<端口>`
之间改写 `BIND`；手动绑定某个 EasyTier 地址后再拨动该开关，绑定地址会被改回
`0.0.0.0` 或 `127.0.0.1`。

钥匙串条目是手动步骤，预设安装器不会碰它；两个预设都设 `USE_KEYCHAIN=1`。用
控制器 Start Server 保存过就无需重复；需要更新时加 `-U`（命令见 2.2 节）。

## 4. Windows 端连接步骤

1. 在 Windows 启动 EasyTier，加入与 Mac 相同的网络，确认 Mac 的 EasyTier 虚拟 IP。
2. 验证连通：

   ```powershell
   ping <easytier-ip>
   Test-NetConnection <easytier-ip> -Port 3390
   ```

   第二条应输出 `TcpTestSucceeded : True`。
3. 按 `Win+R`，运行 `mstsc`；计算机填 `<easytier-ip>:3390`，点击连接。
4. 首次连接客户端会提示证书。先在 Mac 上取指纹：

   ```bash
   openssl x509 -in "$HOME/Library/Application Support/macrdp/cert.pem" -noout -fingerprint -sha256
   ```

   与客户端显示的 SHA-256 指纹一致后再信任。
5. 用户名填 Mac 短用户名（`whoami` 的结果），密码填该 Mac 账户密码（NLA 走
   PAM）。登录后看到桌面即成功。
6. 在 Mac 上观察日志与状态：

   ```bash
   tail -f ~/Library/Logs/macrdp.log
   ```

   控制器的 **Status** 面板显示会话数与实时统计。
7. 需要剪贴板、磁盘、声音时，在 mstsc 的“显示选项 → 本地资源”里勾选；需要把
   Win+Tab 等组合键发给远程时，在“本地资源 → 键盘”里选“在远程计算机上应用
   Windows 键组合”。
8. 需要验证 UDP 时使用 mstsc（Windows App 与 FreeRDP 走 TCP）；抓包与判定步骤见
   英文指南 [easytier.md](easytier.md) 的 “Verifying the UDP transport” 一节。

## 5. 验收清单（含 Windows 侧）

逐项记录通过/失败与证据（截图、日志摘录、抓包文件名）；全部通过后再写发布记录
（模板见 [upstream-sync.md](upstream-sync.md)）。

| # | 项目 | 操作与判定 | 通过标准 |
|---|---|---|---|
| 1 | 组网 | Windows 上 `ping <easytier-ip>`、`Test-NetConnection <easytier-ip> -Port 3390`；Mac 上 `lsof -nP -iTCP:3390 -sTCP:LISTEN` | ping 通；TCP 测试为 True；监听进程为 macrdp |
| 2 | 服务与自启动 | 重启并登录后执行 `launchctl print gui/$(id -u)/com.clintcan.macrdp`；查看 `~/Library/Logs/macrdp.log` | LaunchAgent 处于运行状态；日志无 panic 循环 |
| 3 | Windows 登录 | Win10/Win11 的 `mstsc` 连接 `<easytier-ip>:3390`，输入 Mac 用户名与密码 | NLA 登录成功，进入桌面 |
| 4 | 权限 | 控制器 Permissions 面板的 Screen Recording 与 Accessibility | 两项均正常；能看到桌面，鼠标键盘可用 |
| 5 | 画面 | 1920×1080 下窗口与全屏各操作 2 分钟，观察文字清晰度与拖动流畅度 | 无长时间卡死；文字清晰可读 |
| 6 | 键盘与输入法 | Mac 端应用输入中文；测试 Ctrl→Cmd；macOS 终端里按 Ctrl+C | 中文输入正常；Ctrl→Cmd 生效；终端里 Ctrl+C 仍是中断 |
| 7 | 剪贴板 | 双向复制纯文本、富文本、图片、含中文与 emoji 的文本 | 内容完整往返 |
| 8 | 文件 | Windows 资源管理器复制约 1 GB 文件夹到 Mac 桌面（先进入文件夹 Ctrl+A 再复制） | 文件完整到达；无共享或权限错误 |
| 9 | 声音 | Mac 播放音乐或系统提示音，Windows 端启用“在此计算机上播放” | 有声音、无爆音，延迟目测低于 100 ms |
| 10 | UDP（仅 direct） | mstsc 直连路径下抓包（见英文指南）；检查 `~/Library/Logs/macrdp.log` | 抓包有 RDPUDP 的 UdpFecR / UdpFecL 流；日志无 WITHHELD / SUPPRESSED 门控行；否则记录为纯 TCP 并改用 relay |
| 11 | 丢包容忍（可选） | 在测试链路加 5% 丢包（`scripts/netshape.sh` 的用法见其注释，需要管理员权限，另备测试环境） | direct 会话仍可操作，音频保持连续；降级为 TCP 时记录并切 relay |
| 12 | 稳定性 | 连续 48 小时会话（含空闲时段） | 无崩溃、无重启；内存稳定；日志无 panic |
| 13 | 断链恢复 | 断开 EasyTier 约 30 秒再恢复，观察客户端重连 | 最多一次重置后进入纯 TCP 会话；日志有隧道死亡记录（出现时） |
| 14 | 已知限制确认 | 对照第 7 节：锁屏/登录窗口、FileVault 重启、DRM 窗口、单会话 | 与第 7 节一致；在验收记录中注明这些限制对本用途的影响 |

## 6. 常见问题

**服务没有启动，或 `launchctl kickstart` 提示找不到服务。**
检查标签是否与安装时一致（`BUNDLE_PREFIX`，默认 `com.clintcan`）：
`launchctl print gui/$(id -u)/com.clintcan.macrdp`。未安装时运行
`packaging/install-launchagent.sh`，并保证 `APP_DIR` 与 app 安装位置一致。再看
`~/Library/Logs/macrdp.err.log` 与 `~/Library/Logs/macrdp.log`。

**配置改了没有生效。**
`config.env` 会静默忽略未知键，拼错的键看起来像“没生效”；对照
`packaging/config.env.example`。`EXTRA_FLAGS` 里的命令行标志优先于预设键。
改完要执行 `launchctl kickstart -k gui/$(id -u)/com.clintcan.macrdp`；服务运行的是
已安装的 bundle，重新构建后要先重新运行 `packaging/make-app.sh` 再重启。

**连接超时或失败。**
依次检查：服务是否在运行；`lsof -nP -iTCP:3390 -sTCP:LISTEN` 是否有监听；
`BIND` 是否是客户端连接的地址；EasyTier 两端是否在线且互相 ping 通；Windows 上
`Test-NetConnection <easytier-ip> -Port 3390` 是否成功；macOS 防火墙提示是否放行
`macrdp.app`；3390 是否被其他 RDP 服务占用。

**账号密码正确却登录失败。**
用 Mac 短用户名；查看 `grep 'macrdp::audit' ~/Library/Logs/macrdp.log` 记录的
原因与来源地址。连续失败 5 次后该来源地址会被锁定，起始 30 秒、每次加倍、上限
15 分钟；到期自动解除，成功登录会清零。提示 “Not authorized” 通常是屏幕录制
权限缺失；重建后 TCC 授权可能随签名身份变化而失效。

**没有 UDP，只有 TCP。**
属于预期情况之一：

- 连接时测得的 TCP RTT 达到或超过 80 ms（`MACRDP_UDP_OFFER_MAX_RTT_MS`，默认
  80，0 关闭门控）：服务端不发起 UDP 邀请，从第一个字节起走 TCP。
- 10 分钟内发生过隧道死亡（日志有 `SUPPRESSED ... tunnel-death cooldown`）：冷却
  期间同样不邀请 UDP；冷却结束或重启服务后恢复。
- 客户端是 Windows App 或 FreeRDP：它们走 TCP；验证 UDP 要用 mstsc。
- 应用了 relay 预设，或 `EXTRA_FLAGS` 关闭了 UDP 键。
- 要验证 UDP 就用 direct 并抓包；链路抖动时直接切回 relay。
- 英文细节：[easytier.md](easytier.md) “Verifying the UDP transport”。

**画面卡顿或声音断续。**
切到 relay 预设，保留 `ADAPTIVE_BITRATE=1`；在日志里查隧道死亡与 EGFX
de-migrate 记录；降低分辨率或关闭客户端的高 DPI 选项。

**3390 端口被占用。**
packaging 的 LaunchAgent（`com.clintcan.macrdp`）与 `dist/install.sh`
（`com.user.macrdp`）默认都用 3390，只运行其中一个。用
`lsof -nP -iTCP:3390 -sTCP:LISTEN` 找占用进程；修改 `BIND` 时同步改客户端连接的
端口。

**钥匙串条目怎么确认。**
只检查是否存在：
`security find-generic-password -s macrdp -a "$(id -un)" >/dev/null && echo present`。
更新用 `security add-generic-password -U -s macrdp -a "$(id -un)" -w 'YOUR_PASSWORD'`。
两个预设都开启 `USE_KEYCHAIN=1`；改用密码文件时删除 `USE_KEYCHAIN` 行并设置
`PASSWORD_FILE`（文件属于当前用户且权限为 600）。

**日志在哪里。**
`~/Library/Logs/macrdp.log`（轮转）、`~/Library/Logs/macrdp.err.log`、审计行
`grep 'macrdp::audit' ~/Library/Logs/macrdp.log`、可选的 JSON 审计文件
`AUDIT_FILE`；`LOG_DIR` 可以改日志目录。

## 7. 已知限制

1. **锁屏与登录窗口。** macOS 没有提供捕获它们的公开接口，远程画面停在桌面会话
   内；FileVault 保护下重启后，必须在本机登录一次。
2. **单会话。** macOS 每用户只有一个桌面，第二个客户端会接管当前会话；公开接口
   没有为不同客户端建立并发虚拟会话的能力。
3. **DRM 与密码管理器窗口。** Netflix、1Password 等受系统保护的窗口显示为黑色，
   没有绕过方式。
4. **音频采样率。** 固定 44.1 kHz；48 kHz 会把 mstsc 音频链路堆成多秒积压，因此
   macrdp 保持 44.1 kHz。
5. **mstsc 重连空白。** 重连偶尔出现空白画面；服务端原地自愈（约 1–2 秒）；
   个别客户端仍空白时关闭客户端重新打开。
6. **AVC444。** 没有硬件路径；默认开启的无损文字（ClearCodec 重发）缓解彩色文字
   发虚。
7. **3389 端口。** 需要 root 权限运行；非 root 的 macrdp 使用 3390，预设也用
   3390。
8. **TCC 授权持久性。** 授权绑定签名身份；ad-hoc 签名每次重建后需要重新授权屏幕
   录制与辅助功能。

本 EasyTier 部署的额外限制：

- UDP 特性需要 Windows 端 mstsc、direct 预设，且连接时测得 RTT 低于 80 ms；
  否则自动走 TCP。
- `BIND=0.0.0.0:3390` 会让端口出现在 Mac 的所有网络接口上，不只是 EasyTier
  接口。
- 预设与安装器由本项目 fork 提供，上游 macrdp 不含这些文件。
- EasyTier 需要两端自行保持运行并加入同一网络；macrdp 不管理 EasyTier。

## 8. 相关文档

- [easytier.md](easytier.md) — 英文部署指南（抓包判定、回退细节）
- [user-manual.md](user-manual.md) · [configuration.md](configuration.md) · [cli.md](cli.md)
- [features.md](features.md) · [rdp-udp-multitransport-feasibility.md](rdp-udp-multitransport-feasibility.md) · [udp-two-tunnels-design.md](udp-two-tunnels-design.md)
- [audit-log.md](audit-log.md) · [siem-forwarding.md](siem-forwarding.md) · [file-copy.md](file-copy.md)
- [packaging/README.md](../packaging/README.md) · [upstream-sync.md](upstream-sync.md)
