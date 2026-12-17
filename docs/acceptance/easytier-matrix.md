# EasyTier 人工验收矩阵（P0 全链路 + P4 场景回归）

(our-fork 52)

本文件对应规划 §6.1/§6.2、§9 P0/P4、§10、§11 中依赖 **Windows 客户端**与 **EasyTier 组网**的验收项。自动完成的部分见 `docs/acceptance/baseline-report.md`；本文件全部为人工执行步骤与记录表，表格中的"待填"由执行人现场填写。

填写约定：

- 每个场景记录：日期、执行人、Windows 版本与客户端版本、EasyTier 模式、丢包/延迟、macrdp 版本与参数集、结果（PASS / FAIL / 阻塞）、证据文件名或日志行。
- 证据保存：服务端日志、AUDIT_FILE（若启用）、Wireshark 抓包、soak CSV、录音/录像文件、截图。证据里不放真实密码或 Keychain 内容。
- 量化指标按规划 §10：NLA 登录、1080p/60fps 输入到显示 p95 < 50 ms（直连）、剪贴板三类双向（含中文/emoji）、1 GiB 文件夹、系统音频 < 100 ms 且无爆音、直连 UDP 协商且 5% 丢包可操作、48 h soak 无 panic 与无内存泄漏。5/10/15% 丢包按 P4 一并记录。

## 1. 环境与前提

### 1.1 角色与本机现状

| 角色 | 要求 | 本机现状（2026-12-17） |
|---|---|---|
| macOS 服务端 | 已登录且未锁屏；屏幕录制与辅助功能权限已给到待测的签名 `.app`；建议使用独立测试机；FileVault 开启时重启后先本地登录一次（§11.1） | macOS 27.3 arm64；本次只下载了 v0.19.0 release 二进制与冒烟脚本，未安装 `.app`，未开启新的 TCC 权限 |
| Windows 10 客户端 | 记录版本与 build；安装 mstsc 与 Windows App | 本机没有 |
| Windows 11 客户端 | 记录版本与 build；安装 mstsc 与 Windows App | 本机没有 |
| EasyTier | 两端同一 network name/secret 并已组网；记录 EasyTier 版本、虚拟 IP、直连或中继 | `/Applications/easytier-gui.app` 2.6.4 存在，本次未运行、未组网 |
| 待测 macrdp | P0 使用官方 v0.19.0 release 二进制；P4 使用 fork 构建；记录版本与 SHA-256 | v0.19.0 release 二进制已做本机冒烟（见 baseline-report.md） |
| 网络整形 | `scripts/netshape.sh`（需要 sudo、会操作 pf/dnctl）或外置网络损伤仪 | 本次未运行、未使用 sudo |

### 1.2 macrdp 侧准备

- 服务端监听 `0.0.0.0:3390`（3389 为特权端口，规划 §11.7 选择 3390）。在 macOS 防火墙/安全组放行 EasyTier 网卡上 3390 的入站（规划 §6.4）。
- 客户端连接地址是 **macOS 的 EasyTier 虚拟 IP:3390**，不是 Mac 的物理网卡地址。
- 凭据：用 `--keychain`（config `USE_KEYCHAIN=1`）或 `PASSWORD_FILE`（文件权限 600、无 ACL）；两者同时启用会在启动时报错。登录密码只在 Windows 的 NLA 对话框里由操作者输入，命令行、config、记录表里都不出现。
- 日志：记录 `LOG_DIR` 指向的目录；建议同时设置 `AUDIT_FILE`。audit 事件序列为 `accept → auth → fingerprint → disconnect`，字段值见 `docs/audit-log.md`；`auth outcome="success"` 才是登录成功的判定依据。
- 启动前可先在 Mac 本机跑一次端口+TLS 预检（不需要 NLA、不申请 TCC）：

```bash
/bin/bash scripts/acceptance/smoke-local.sh <macrdp-binary> --port 43921 --timeout 40
```

### 1.3 EasyTier 组网（人工，不在仓库脚本范围内）

EasyTier 节点不区分服务端/客户端；两端填同一个网络名称和网络密钥，再加入可达节点即可（官方 Quick Networking 文档：<https://easytier.cn/en/guide/gui/basic.html>）。

- GUI：打开 EasyTier，按 Quick Networking 配置网络名称、网络密钥、对端节点（peers），点击运行网络；记录界面显示的虚拟 IP 与连接类型。本机版本为 2.6.4，具体控件文字以实际界面为准。
- CLI 参数（官方配置文档 <https://easytier.cn/en/guide/network/configurations.html>）：`--network-name`、`--network-secret`、`-i/--ipv4`、`-p/--peers`、`-e/--external-node`（使用公共共享节点发现）、`--disable-p2p`（关闭普通自动 P2P，用于强制改走中继）。
- 直连场景：双方填入可直接到达的对端地址（`-p/--peers`），确认 EasyTier 显示直连/P2P；中继场景：使用公共共享节点或自建共享节点（官方说明：不带参数启动的 `easytier-core` 即可作为公共共享节点，见 <https://easytier.cn/en/guide/network/host-public-server.html>），必要时用 `--disable-p2p` 关闭直连，确认流量走中继。
- 两个场景都记录：EasyTier 版本、实际使用的 peers/共享节点、两端虚拟 IP、`ping` 的 RTT 与丢包、EasyTier 界面显示的连接类型。
- 规划 §6 的前提是 EasyTier 已完成组网；EasyTier 的配置与选择由执行人完成，本仓库的脚本不启动、不修改 EasyTier。

### 1.4 场景编号

| 场景 ID | EasyTier 模式 | macrdp 参数集 | Windows | 客户端 | P0 最小集 | P4 |
|---|---|---|---|---|---|---|
| D-W10-M | 直连 | A（§6.1） | 10 | mstsc | 建议 | 必做 |
| D-W10-A | 直连 | A（§6.1） | 10 | Windows App | — | 必做 |
| D-W11-M | 直连 | A（§6.1） | 11 | mstsc | 必做 | 必做 |
| D-W11-A | 直连 | A（§6.1） | 11 | Windows App | — | 必做 |
| R-W10-M | 中继 | B（§6.2） | 10 | mstsc | — | 必做 |
| R-W10-A | 中继 | B（§6.2） | 10 | Windows App | — | 必做 |
| R-W11-M | 中继 | B（§6.2） | 11 | mstsc | — | 必做 |
| R-W11-A | 中继 | B（§6.2） | 11 | Windows App | — | 必做 |

P0 最小集按规划 §9 做完整链路（剪贴板/音频/文件/UDP），必做 D-W11-M，建议同时跑 D-W10-M；两者合起来同时覆盖 §10 的"Win10 与 Win11 的 mstsc 均能 NLA 登录"。

## 2. 参数集与启动方式

### 2.1 参数集 A：EasyTier 直连（规划 §6.1）

```bash
macrdp \
  --bind 0.0.0.0:3390 \
  --enable-udp-multitransport \
  --udp-migrate-egfx \
  --enable-aac \
  --enable-lossy-audio \
  --adaptive-bitrate \
  --map-ctrl-to-cmd \
  --keychain
```

等价 config.env（config 键来自 `src/main.rs` 的 `args_from_config()`）：

```text
BIND="0.0.0.0:3390"
ENABLE_UDP_MULTITRANSPORT=1
UDP_MIGRATE_EGFX=1
ENABLE_AAC=1
ENABLE_LOSSY_AUDIO=1
ADAPTIVE_BITRATE=1
MAP_CTRL_TO_CMD=1
USE_KEYCHAIN=1
LOG_DIR="/path/to/logs"
AUDIT_FILE="/path/to/audit.log"
```

用 `--config <file>` 启动。v0.19.0 的 `--config` 会用 config.env 重写 Args，其它 CLI flag 被忽略；`EXTRA_FLAGS` 在专用键之后追加，重复的值参数会让启动报错（`docs/cli.md:842-846`）。若用密码文件，改为 `USE_KEYCHAIN=0` 与 `PASSWORD_FILE="..."`。

### 2.2 参数集 B：EasyTier 中继（规划 §6.2）

```bash
macrdp \
  --bind 0.0.0.0:3390 \
  --enable-aac \
  --adaptive-bitrate \
  --map-ctrl-to-cmd \
  --keychain
```

等价 config.env：

```text
BIND="0.0.0.0:3390"
ENABLE_AAC=1
ADAPTIVE_BITRATE=1
MAP_CTRL_TO_CMD=1
USE_KEYCHAIN=1
LOG_DIR="/path/to/logs"
AUDIT_FILE="/path/to/audit.log"
```

中继参数集不带 UDP multitransport：规划 §6.2 的判断是中继链路丢包/抖动大时，reliable UDP 隧道与 TCP 一样会遇到队头阻塞，收益有限。

### 2.3 参数行为提醒（来自 v0.19.0 `--help` 与仓库文档）

- H.264 默认开启。`--no-h264` 关闭；隐藏兼容 flag `--enable-h264` 存在，`scripts/soak-lossy*.sh` 的示例引用它。`--enable-lossy-audio` 需要 AAC 与 H.264。
- `--enable-aac` 增加约 40–50 ms 编码启动延迟；它也是参数集 A/B 的一部分，测"系统音频 < 100 ms"时要把这段算进去，并可用去掉 `--enable-aac` 的 PCM 对照来定位问题（对照结果不作为通过依据）。
- `--enable-udp-multitransport` 单独开启时 EGFX 仍在 TCP，只有加 `--udp-migrate-egfx` 才迁移；输入、剪贴板和普通 RDPSND 走 TCP。`--enable-lossy-audio` 隐含 multitransport，AAC Wave2 在 lossy UDPFECL/DTLS 流上 1+1 双发；需要 AAC + H.264。
- `--udp-migrate-egfx` 是实验性选项：约 3 s 静默 EGFX ack 的看门狗会把 EGFX 回退到 TCP（本会话剩余时间不再迁移）；高丢包下出现回退属于预期行为，和"UDP 协商成功但走 TCP 完成"要分开记录。
- `--adaptive-bitrate` 需要 H.264，TCP 与 UDP 两路都生效；`--bitrate` 成为上限。
- `--map-ctrl-to-cmd` 用于让 Windows 的 Ctrl 快捷键按 macOS Cmd 语义发送；对终端应用有抑制规则（`docs/known-quirks.md`）。键盘主题不在 §10 量化项里，按需记录。

## 3. 验收项

### 3.1 NLA 登录（全部 8 个场景）

操作步骤：

1. 用对应参数集启动 macrdp；确认服务端日志出现 `macrdp listening ... port 3390` 和绑定地址 `0.0.0.0:3390`。
2. Windows 侧确认 EasyTier 已连接，记录虚拟 IP；`ping <Mac 虚拟 IP>` 成功。
3. mstsc：Win+R 运行 `mstsc`，计算机填 `<Mac 虚拟 IP>:3390`，连接；在原生 NLA 对话框输入 Mac 账号与密码。Windows App：添加电脑，地址同上，按提示输入同一账号。
4. 第一次 mstsc 连接可能弹出证书信任提示；接受并继续。上游文档说明首次连接可能因证书提示关闭并重开 socket，日志出现一次 Broken pipe，重试即可（`docs/cli.md:807-811`）。audit 上这次连接可能只有 `accept` 与 `disconnect`、没有 `auth`，不应当作登录失败（`docs/audit-log.md`）。
5. 进入桌面后做一次键鼠操作；正常退出客户端。
6. 在日志/AUDIT_FILE 中按 `src_ip` + `src_port` 关联 `accept → auth → fingerprint → disconnect`。AUDIT_FILE 若启用可能是 JSON lines，主日志是 logfmt。

期望结果：

- NLA 对话框输入正确凭据后进入 macOS 桌面；audit 出现 `event="auth" ... outcome="success"`，随后 `event="fingerprint"`、正常断开时 `event="disconnect" ... outcome="success"`。
- `accept.src_ip` 是 EasyTier 的客户端虚拟 IP（如 10.x 段）。`fingerprint` 的 `client_build`/`platform` 可用来区分 mstsc 与 Windows App（`docs/audit-log.md` 给出已实测签名）。
- 8 个场景（D-W10-M、D-W10-A、D-W11-M、D-W11-A、R-W10-M、R-W10-A、R-W11-M、R-W11-A）均通过。

记录表（每个场景一行）：

| 场景 ID | Windows build / 客户端版本 | src_ip | auth outcome | client_build / platform | 进入桌面 | 结果 | 证据 |
|---|---|---|---|---|---|---|---|
| D-W10-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W10-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W10-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W10-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.2 跟手：1080p/60fps，输入到显示 p95 < 50 ms（直连）

操作步骤：

1. 场景 D-W10-M 与 D-W11-M（D-W10-A、D-W11-A 可加测作参考，不作判定）。Windows 显示分辨率设为 1920×1080，客户端全屏。
2. 确认服务端会话尺寸与帧率：v0.19.0 默认"client-resolution auto-adopt"，会采用客户端请求的 1920×1080；启动日志的 `EGFX/H.264 pipeline configured ... fps=60` 确认 60 fps。记录日志中的会话尺寸证据；这一项不使用 `--width/--height` 等会关闭 auto-adopt 的参数。
3. 测量输入到显示：仓库内没有端到端输入延迟的自动量具。用高帧率手机/相机（建议 240 fps）同时拍到 Mac 键盘按键/指针动作与客户端显示（或使用时间戳/输入可视化工具加相机），重复 30 次单次输入（键入一个字符或点击并观察界面变化），逐次数帧换算毫秒。240 fps 时每帧约 4.17 ms；p50/p95 采用最近秩法（30 个样本的 p95 为升序第 29 个）。测量需包含客户端自身呈现缓冲与实际网络 RTT，相机视角、曝光和计数规则写进证据里。
4. 记录 EasyTier 直连的实际 `ping` RTT/丢包、Windows 与客户端版本、服务端 fps 证据、采样数与相机帧率。
5. 同时留意：mstsc 有约 2 帧的 AVC 呈现缓冲，且静态画面依赖尾帧 flush（`docs/known-quirks.md`）；测量时以真实键击/点击为输入事件，不把静态画面等待算作输入延迟。

期望结果：p95 < 50 ms（规划 §10，仅 EasyTier 直连）。D-W10-A/D-W11-A 的结果记录为参考信息。

记录表：

| 场景 ID | 分辨率 / fps 证据 | 采样数 / 相机 fps | p50（ms） | p95（ms） | 结果 | 证据文件 |
|---|---|---|---|---|---|---|
| D-W10-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W10-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.3 剪贴板：文本 / 富文本 / 图片，双向，含中文与 emoji

操作步骤（对 8 个场景分别执行，富文本与图片在剪贴板通道正常时都应可用；默认开启 rich clipboard）：

1. 文本：Windows 记事本输入含中文与 emoji 的字符串（例如"剪贴板验收 😀🚀 中文"），Ctrl-C；Mac 上在文本编辑中 Cmd-V，核对逐字符一致。反向：Mac 文本编辑选中同样的中文与 emoji，Cmd-C；Windows 记事本 Ctrl-V 核对。
2. 富文本：Windows 的 Word 或浏览器复制带加粗/颜色/链接的内容；Mac 的文本编辑、邮件、备忘录或 Pages 中粘贴，检查格式与链接；反向从 Mac 的文本编辑（RTF/HTML）复制，在 Word 中粘贴，建议选择"保留源格式"（Word 默认"合并格式"会改颜色，属 Word 粘贴模式，见 `docs/known-quirks.md`）。剪贴板格式映射为 Windows `HTML Format`/`Rich Text Format` ↔ Mac `public.html`/`public.rtf`；富文本中内嵌图片一般不保留，这是已知限制（`docs/features.md`）。
3. 图片：Windows 的 Chrome/Edge 中"复制图片"（同时带位图和 HTML 时应粘贴为图片），Mac 的预览/备忘录 Cmd-V；反向：Mac 截屏到剪贴板，Windows 画图 Ctrl-V。检查是图像而非文本。
4. 每次记录方向、类型、内容样例、结果与截图/剪贴板内容文件名；不要在证据里放入与测试无关的剪贴板内容。

期望结果：三类内容双向均可粘贴，中文与 emoji 字符一致；富文本在支持的格式间保留；图片以图像形式落地。

记录表（每个场景复制一份填写）：

| 方向 | 类型 | 内容样例 | 结果 | 证据 |
|---|---|---|---|---|
| Windows → Mac | 文本（中文 + emoji） | 待填 | 待填 | 待填 |
| Windows → Mac | 富文本 | 待填 | 待填 | 待填 |
| Windows → Mac | 图片 | 待填 | 待填 | 待填 |
| Mac → Windows | 文本（中文 + emoji） | 待填 | 待填 | 待填 |
| Mac → Windows | 富文本 | 待填 | 待填 | 待填 |
| Mac → Windows | 图片 | 待填 | 待填 | 待填 |

### 3.4 文件：Windows → macOS 的 1 GiB 文件夹

操作步骤：

1. 在 Windows 准备一个约 1 GiB 的文件夹树（含子文件夹、不同大小文件）；文件总数保持在 10,000 个描述符/复制上限内（`docs/file-copy.md`），记录文件数、总字节数和逐文件 SHA-256 清单。测试文件避开 `.zip`/`.rar`/`.7z` 等会被 Windows 压缩软件 shell 扩展截获的扩展名，否则可能出现剪贴板无文件描述符（`docs/file-copy.md` 的已知限制）。Mac 目标盘留足空间。
2. 已知的 mstsc 行为：在 Windows 资源管理器里**对文件夹本身**按 Ctrl-C 不达 Mac（Explorer 只发布 Shell IDList，mstsc 不请求延迟呈现的 FileGroupDescriptorW，见 `docs/features.md:25`、`docs/file-copy.md:14`）。按验收标准，进入该文件夹，Ctrl-A 选中内容，然后（a）按任务要求拖拽选区到 mstsc 窗口，或（b）Ctrl-C，再在 Mac Finder 中 Cmd-V。上游文档明确验证的是（b）Ctrl-A + Ctrl-C 的剪贴板路径；Windows 资源管理器的真实拖拽路径若 (a) 不工作，记录实际行为，并用 (b) 完成同一数据与大小，在备注中区分客户端限制。
3. 默认是 lazy paste：Windows 宣布复制时，Mac 端先按声明大小预分配临时文件；Finder 里 Cmd-V 后才开始传输，期间出现系统"正在准备粘贴"进度框，完成后文件落盘。也可用 `--no-lazy-paste` 走急切下载（本参数不在 6.1/6.2 中，默认不启用，仅作排障对照）。
4. 传输期间观察 RDP 会话是否仍可操作（鼠标/键盘/画面）；完成后核对目录结构、文件数、总字节数和 SHA-256 清单，记录耗时。
5. 可打开 `RUST_LOG` 的 cliprdr 相关 debug 记录以辅助取证；不要将整段文件内容写入日志。

期望结果：1 GiB 文件夹以正确目录结构和逐文件字节一致性到达 Mac，RDP 会话不中断、不崩溃。对文件夹本身 Ctrl-C 的失败属于客户端已知限制，按上述 Ctrl-A 方法执行。

记录表（每个场景一行）：

| 场景 ID | 文件数 / 总字节 | 使用方式（拖拽 / Ctrl-A+Ctrl-C+Cmd-V） | 目标路径 | 目录与 SHA-256 校验 | 耗时 | 结果 | 备注 |
|---|---|---|---|---|---|---|---|
| 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.5 系统音频延迟与无爆音

操作步骤：

1. 场景 A 与 B。播放持续音频（音乐、YouTube 或固定 1 kHz 短脉冲/节拍），Windows 客户端的远程音频设为"在客户端播放"（mstsc：Local Resources → Remote audio；Windows App 按其音频设置）。确认声音在 Windows 侧发声。
2. 延迟测量（仓库没有音频延迟量具，需人工测量并写明方法）：用双通道录音设备或手机同时采集 Mac 端音频参考与 Windows 端实际输出同一段节拍/脉冲（两路放在同一录音里，比较起始沿）；或采用可复现的音画/时钟方法并记录方法学。重复至少 10 次，取 p50/p95。记录测量设备、路由（是否经过混音器/蓝牙）与误差量级。
3. 质量检查：连续播放 1–2 分钟，听是否有爆音、断续、明显延迟累积；测试窗口最小化后恢复（v0.19.0 默认 minimize 时停发 RDPSND 波，防止 mstsc 队列堆积，见 `docs/audio.md` 与帮助文本）；如出现 backlog，记录并与 `--no-mute-on-minimize` 的影响区分。
4. 编解码：参数集 A/B 均开启 AAC，`--enable-aac` 自身约 40–50 ms 的编码启动延迟计入判据；可另跑一次去掉 `--enable-aac` 的 PCM 对照，仅用于定位问题。A 的 lossy audio 在 5/10/15% 丢包下另见 §3.7。
5. 记录实际音频路径（AAC/TCP、AAC/lossy UDP、PCM）、采样率（44.1 kHz）、测量值和听感结果。

期望结果：测量延迟 < 100 ms，无爆音/持续杂音；参数集 A 的 lossy audio 在丢包下仍平滑（§3.7）；参数集 B 的 AAC over TCP 在无丢包/中继场景可用。

记录表（每个场景复制填写）：

| 场景 ID | 参数集 | 音频路径/编解码 | 测量方法 | 延迟 p50/p95（ms） | 爆音/断续 | 最小化恢复 | 结果 | 证据 |
|---|---|---|---|---|---|---|---|---|
| 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.6 UDP 协商（直连，参数集 A）

操作步骤：

1. 场景 D-W10-M、D-W11-M（D-W10-A、D-W11-A 观察并记录）。服务端用参数集 A 启动，日志级别加上 multitransport 调试信息（与 soak 脚本相同：`RUST_LOG=info,ironrdp_server::multitransport=debug,ironrdp_server::server=debug`，可另加 `ironrdp_dvc=debug`）。
2. 在 Mac 或可镜像的交换口抓包，按 `udp.port == 3390` 观察；记录握手阶段和播放 H.264 画面期间是否有双向 UDP 流量、UDP 会话是否保持。规划 §6 提到的 `UdpFecL/UdpFecR` 对应 RDPEUDP 的 lossy/reliable 流；`docs/cli.md:816-820` 说明 `SSLKEYLOGFILE` 覆盖 TCP 与 reliable UDP，不覆盖 lossy DTLS，所以 lossy 流以 UDP 流量 + 日志标记为准。
3. 对照服务端日志：出现 UDP 协商/隧道建立与 Soft-Sync 迁移的记录，EGFX H.264 走 UDP；用外部抓包确认没有在连接一开始就完全回退到 TCP。上游文档说明当前唯一做过真实客户端 UDP 验证的客户端是 mstsc（`docs/rdp-udp-multitransport-feasibility.md`，Windows App 若未协商 UDP，按实测记录，不推测）。
4. 按 §3.7 的 `scripts/soak-lossy.sh` / `scripts/soak-lossy-audio.sh` 或手工运行，可得到更详细的标记：例如 lossy audio 路径的 `offering AUDIO_PLAYBACK_LOSSY_DVC`、`reliable audio DVC negotiated`、`lossy audio DVC opened`、`DYNVC_SOFT_SYNC_REQUEST`/`Soft-Sync Response`、`P2.1 GREEN`/`P2.4 GREEN`、`streaming Wave2 audio over the LOSSY UDP/DTLS tunnel`；失败标记如 `lossy audio wave route over UDP tunnel failed`、`cookie not recognized`。
5. 在干净链路上验证 UDP 协商成功后，再进入丢包矩阵。若中途出现 `--udp-migrate-egfx` 的看门狗回退，记录发生时间、日志与当时丢包设置。

期望结果：参数集 A 在 EasyTier 直连下协商出 UDP，EGFX/H.264 走 reliable UDP 隧道；参数集 A 的 lossy audio 建立 lossy UDP/DTLS 流（按日志标记）；连接稳定。参数集 B 不带 UDP 选项，期望不协商 UDP（对照记录）。

记录表：

| 场景 ID | 抓包文件 / 过滤器 | UDP 流量 | 协商/迁移标记 | EGFX 路径 | lossy audio 标记 | 结果 | 备注 |
|---|---|---|---|---|---|---|---|
| 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.7 5% / 10% / 15% 丢包与 lossy audio 1+1（直连，参数集 A）

脚本用法（已核对脚本源码）：

- `scripts/netshape.sh`：`sudo scripts/netshape.sh on [--loss PCT] [--delay MS] [--bw RATE] [--port N]`，默认端口 3390；同时整形该端口 TCP 和 UDP 的两个方向；`--delay` 为**每个方向**各加该值；`sudo scripts/netshape.sh off` 恢复，`scripts/netshape.sh status` 查看状态。脚本使用 macOS 自带 pf + dnctl/dummynet，需要 sudo。
- `scripts/soak-lossy-audio.sh`：默认 `MACRDP=target/release/macrdp`；环境变量 `MACRDP`、`RUST_LOG`、`SOAK_LOG`（默认 `./soak-lossy-audio-<ts>.log`）、`MACRDP_UDP_LOSSY_AUDIO`（1=treatment，本脚本默认；0=control，音频走 TCP）、`MACRDP_UDP_LOSSY_DELIVERY`（默认 1；0 走 reliable SM）、`MACRDP_UDP_LOSSY_AUDIO_DUP`（脚本默认 0；1 为 1+1 双发）。脚本在命令行缺少 `--enable-aac` 时打 warning（lossy audio DVC 不会出现，等同 control）；脚本注释要求 H.264 开启（默认开启；示例里写 `--enable-h264`，v0.19.0 接受这个隐藏兼容 flag）。
- `scripts/soak-lossy.sh`：不带音频的 lossy-delivery soak，环境门控为 `MACRDP_UDP_OFFER_FECL=1`、`MACRDP_UDP_LOSSY_DELIVERY`（默认 1）；标记载荷为 `P2.1 GREEN`/`P2.4 GREEN` 等。
- `scripts/udp-block.sh`：`sudo scripts/udp-block.sh on|off`，`scripts/udp-block.sh status`；端口用环境变量 `PORT`（默认 3390，不是 `--port`）；只封 UDP 双向，TCP 保持，用于验证 tunnel-death 检测。

操作步骤：

1. 用参数集 A 启动服务端。注意：`--enable-lossy-audio` 会让二进制设置 1+1 双发（源码 4618–4622 行），所以 treatment 用参数集 A 即满足 1+1；`soak-lossy-audio.sh` 自己导出的 `MACRDP_UDP_LOSSY_AUDIO_DUP` 默认是 0，若用该脚本跑 treatment，建议同时显式设 `MACRDP_UDP_LOSSY_AUDIO_DUP=1`（或在 6.1 基础上加 `--enable-lossy-audio`，由二进制置 1），并在记录里写清。对照组：去掉 `--enable-lossy-audio`，其余参数保持 6.1，并设 `MACRDP_UDP_LOSSY_AUDIO=0`（音频走 TCP；`soak-lossy-audio.sh` 的 CONTROL 用法见脚本头部）。
2. 连接 mstsc（D-W11-M 为主，D-W10-M 至少做 5% 一格），在 Mac 播放稳定音频；开始播放后确认日志出现 `streaming Wave2 audio over the LOSSY UDP/DTLS tunnel` 等 treatment 标记。
3. 用 `sudo scripts/netshape.sh on --loss 5 --delay 100`（默认端口 3390；也可按规划加延迟）；全流程至少覆盖 5、10、15 三个丢包率，每个丢包率下观察/试听 2–3 分钟，做输入的点击与画面响应检查，记录标记与听感。延迟参数各自记录（建议 100 ms，对应 RTT 增加约 200 ms）。
4. 依次对 5、10、15% 重复；每个丢包率结束后均可先 `sudo scripts/netshape.sh off` 再切下一档，或确认新档已生效。全部完成后务必 `sudo scripts/netshape.sh off`，并用 `scripts/netshape.sh status` 确认恢复。
5. A/B（可选但建议）：在同一丢包档下跑 CONTROL（音频走 TCP）对照；预期 control 在高丢包下出现可听断续/失步，而 treatment 在 1+1 下保持平滑（上游 2026-06-29 mstsc 结果：5/10/15% 丢包 treatment 平滑；`docs/rdp-udp-multitransport-feasibility.md`）。control 仅用于对照，通过判定按 treatment。
6. 若 lossy 流在高丢包下没有出现 `P2.4 GREEN`：记录为未建立，可用 `MACRDP_UDP_LOSSY_DELIVERY=0` 做诊断对照（会走 reliable SM，含重传）；诊断结果写进备注，不替代 treatment 的判定。
7. 需要验证 tunnel-death 时：保持连接和 lossy audio，执行 `sudo scripts/udp-block.sh on`，等待默认 30 s（`MACRDP_UDP_TUNNEL_DEAD_SECS`），期望日志出现 `UDP tunnel DEAD (bound peer inbound-silent past the threshold)`、lossy audio 立即回退 TCP 且音频继续、multitransport 报价被抑制 600 s（`MACRDP_UDP_MT_COOLDOWN_SECS`）；完成后 `sudo scripts/udp-block.sh off` 并用 `status` 确认。此项为附加稳定性验证，记录即可。

期望结果：

- 5% 丢包下会话可操作、音频平滑（规划 §10）；5/10/15% 在 1+1 下按上游结果应保持平滑（记录实测）。treatment 日志出现完整 lossy audio 生命周期标记；`RTO retransmit` 在真正的 lossy 流上应接近 0（若有，检查是否走了 reliable SM）。control 的退化属预期对照现象。
- `--udp-migrate-egfx` 若因丢包回退 TCP，记录为看门狗行为；这不等于 UDP 协商失败，但在"UDP 协商"项按当下路径记录。

记录表（每个丢包率一行，treatment 与 control 分列）：

| 丢包率 | delay / port | 模式（treatment/control） | dup / 交付模式 | 关键日志标记 | 音频听感 | 画面/输入 | 结果 | 证据日志 |
|---|---|---|---|---|---|---|---|---|
| 5% | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| 10% | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| 15% | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.8 中继场景（参数集 B，4 个中继场景）

操作步骤：

1. 将 EasyTier 切到中继路径（见 §1.3），记录中继节点、两端虚拟 IP、`ping` RTT/丢包与 EasyTier 显示的连接类型。
2. 用参数集 B 启动 macrdp；对 R-W10-M、R-W10-A、R-W11-M、R-W11-A 分别执行 §3.1 的 NLA、§3.3 的剪贴板、§3.4 的 1 GiB 文件、§3.5 的音频检查和 §3.10 的重连检查。§3.7 的丢包与 §3.6 的 UDP 协商不作为中继场景的通过项，但可按需记录。
3. 中继高延迟下观察画面自适应：`--adaptive-bitrate` 开启时，记录出现拥塞/高延迟时的码率调整表现；日志和客户端可观察的卡顿/恢复写进备注。可辅以 `--stats-endpoint` 的实时遥测（不在 6.2 中，作为临时测量手段时在记录里注明外加参数）；`--stats-endpoint` 是只读 Unix socket，默认关闭（`docs/cli.md:608-618`）。
4. 与直连对照：中继场景因为没有 UDP 选项，不出现 UDP 协商/迁移标记；音频走 RDPSND TCP（AAC）；EGFX 在 TCP。记录是否出现 UDP 流（预期无）。

期望结果：4 个中继场景均完成 NLA、剪贴板三类双向、1 GiB 文件夹与音频；会话稳定，无崩溃；在可接受的延迟下可操作。量化延迟/带宽在记录中列出，与直连分开。

记录表：

| 场景 ID | 中继节点 / 连接类型 | ping RTT / 丢包 | NLA | 剪贴板 | 1 GiB 文件 | 音频 | 重连 | 结果 | 证据 |
|---|---|---|---|---|---|---|---|---|---|
| R-W10-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W10-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-M | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

### 3.9 48 小时 soak（直连，参数集 A，mstsc）

操作步骤：

1. 以参数集 A（或 fork 版本对应的固化配置）启动 macrdp，使用稳定、可长期连接的 mstsc（建议 Win11）建立会话并保持；期间循环播放音频/视频与周期性键鼠操作，记录实际连接时长与会话保持情况。记录服务端进程 PID。
2. 开始采样（脚本用法已核对：默认每 60 s 采样，未给 `--pid` 时取最新的运行中 macrdp 进程）：

```bash
scripts/soak-monitor.sh monitor --interval 60 --out <CSV 文件> --pid <macrdp PID>
```

`monitor` 的 CSV 列：`ts,rss_mb,threads,fds,conns,procs,nfs_mounts,tmp_dirs,log_mb`；`log_mb` 只统计 `$HOME/Library/Logs/macrdp.log`（见 `scripts/soak-monitor.sh` 头部）。
3. 至少持续 48 h；记录起始/结束 UTC 时间、实际时长、PID 是否变化、服务端日志轮转情况。
4. 结束后分析：

```bash
scripts/soak-monitor.sh analyze --csv <CSV 文件> --logs '<LOG_DIR>/macrdp.log*'
```

`analyze` 默认日志 glob 是 `~/Library/Logs/macrdp.log*`；若使用自定义 `LOG_DIR`，必须用 `--logs` 指向实际路径。脚本会汇总 CSV 各指标的首/末/最小/最大/差值，并把日志的 CRITICAL（panic/fatal/SIGSEGV/SIGABRT/abort trap/objc_exception/assertion failed）与 WATCH（writer stalled/self-heal/de-migrat/watchdog/resync/too many open files/EMFILE 等）分类统计；CRITICAL 必须为 0，WATCH 少量可接受、持续攀升需调查。
5. 同时检查 audit：`reject` 的 `rate_limit`/`lockout` 是否出现异常（正常长连接 soak 不应有）；`auth outcome="did_not_complete"` 是否来自连接抖动；记录数量。

期望结果：≥ 48 h 连续运行，无 panic/崩溃、无重启；RSS、fds、threads、NFS mounts、临时目录数无明显持续增长（无泄漏）；CRITICAL 日志为 0；客户端会话可用；音频/视频在长连接下无累积延迟异常。上游文档记录在 v0.10.6 之后做过 48 h mstsc soak（2026-11-17 至 11-19，UDP multitransport + lossy audio，无 panic/重启，见 `docs/features.md:58`）；本项要求在 fork 构建上复现，记录结果以本次为准。

记录表：

| 项 | 记录 |
|---|---|
| 起止 UTC / 实际时长 | 待填 |
| 参数集与 macrdp 版本/哈希 | 待填 |
| mstsc 连接时长 / 重连次数 | 待填 |
| CSV 路径 | 待填 |
| RSS 首/末/最小/最大（MB）与趋势 | 待填 |
| threads / fds / nfs_mounts / tmp_dirs 趋势 | 待填 |
| CRITICAL 命中数与内容 | 待填 |
| WATCH 计数与是否攀升 | 待填 |
| audit reject/auth 统计 | 待填 |
| 结果 | 待填 |

### 3.10 断开重连与已知空白（§11.5）

操作步骤：

1. 在任一直连/中继场景（建议 D-W11-M、R-W11-M）：会话中做一次正常断开（关闭 mstsc 连接栏或窗口）后重新连接；另做一次短时网络抖动/断开后重连。
2. 记录重连后画面是否出现、是否黑屏/空白、恢复耗时、是否需要重新认证；查服务端日志是否出现 blank recovery/ARC（自动重连 cookie）相关记录。
3. 已知限制（`docs/known-quirks.md`）：mstsc 在同一进程内重连可能复用旧 EGFX surface 导致空白；服务端有 blank recovery（保持默认开启，反应在检测到全零 QoE 后）与自动重连 cookie，可靠的恢复手段是**完全关闭并重新打开 mstsc**。把发生的空白、自动恢复或需要手动重开客户端都如实记录，不把已知客户端限制当作新缺陷，也不把它悄悄记为通过。

期望结果：正常重连进入会话；若出现已知空白，按日志与恢复动作记录闭环（自动恢复或手动重开客户端后恢复）。

记录表：

| 场景 ID | 操作 | 结果画面 | 恢复耗时 | 是否需手动重开 mstsc | 日志证据 | 结果 | 备注 |
|---|---|---|---|---|---|---|---|
| 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

## 4. 总记录表

每个场景跑完后汇总一行（"跟手/音频"列记录延迟数值；中继场景的跟手无 50 ms 门限，按实测填写）：

| 场景 ID | 日期 / 执行人 | Windows 版本 + 客户端版本 | 参数集 | NLA | 跟手 p95 / 音频延迟 | 剪贴板 | 1 GiB 文件 | 音频无爆音 | UDP | 重连 | 总结果 | 证据目录 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| D-W10-M | 待填 | 待填 | A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W10-A | 待填 | 待填 | A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-M | 待填 | 待填 | A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| D-W11-A | 待填 | 待填 | A | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W10-M | 待填 | 待填 | B | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W10-A | 待填 | 待填 | B | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-M | 待填 | 待填 | B | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |
| R-W11-A | 待填 | 待填 | B | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 | 待填 |

## 5. 规划 §11 继承风险核对

这些是已知限制，不作为待修缺陷；验收时按下表记录实际表现：

| §11 条目 | 验收时的预期/处理 |
|---|---|
| 1. 锁屏/登录界面无解 | 测试前确认 Mac 已登录且未锁屏；FileVault 开启时重启后先本地登录一次 |
| 2. 单会话硬限制 | 同一时间只让一个交互客户端连接；不按多用户并发验收 |
| 3. DRM/密码管理器窗口黑屏 | 预期黑屏，不记为故障；正常桌面内容用于验收 |
| 4. 音频 44.1 kHz 是 load-bearing | 保持默认音频实现与 44.1 kHz；记录音频路径，不自行改采样率 |
| 5. mstsc 重连偶发空白 | 按 §3.10 记录；必要时完全关闭并重开 mstsc |
| 6. AVC444 无硬件通路 | 彩色文字靠内置 lossless text 缓解；观察文字清晰度，不按 AVC444 验收 |
| 7. 3389 需 root | 验收统一用 3390（非特权端口） |
| 8. TCC 权限随证书签名留存 | 记录待测 `.app` 的签名/证书标识；ad-hoc 重建会丢权限，不在重建后直接沿用旧权限结果 |

## 6. 参考

仓库文档：

- 冒烟与自动基线：`docs/acceptance/baseline-report.md`、`scripts/acceptance/smoke-local.sh`
- 构建/运行/参数/测试：`docs/cli.md`（首次 mstsc 连接的重试、`SSLKEYLOGFILE` 覆盖范围、config.env 解析注意事项）
- 功能与已知行为：`docs/features.md`（剪贴板富文本、文件、音频、UDP、48 h soak 说明）、`docs/file-copy.md`（1 GiB 文件夹相关的 Ctrl-A 限制、描述符上限、lazy paste）、`docs/audio.md`（44.1 kHz、AAC 延迟、最小化行为）、`docs/known-quirks.md`（客户端差异）、`docs/audit-log.md`（audit 字段）
- UDP 与丢包：`docs/rdp-udp-multitransport-feasibility.md`（runbook、标记、5/10/15% 结果、A/B 方法）
- soak 目标与历史：`docs/production-readiness-roadmap.md`

脚本（均已在本仓库核对用法）：

- `scripts/acceptance/smoke-local.sh`
- `scripts/netshape.sh`（sudo；on/status/off；`--loss/--delay/--bw/--port`）
- `scripts/udp-block.sh`（sudo；on/off/status；环境变量 `PORT`）
- `scripts/soak-monitor.sh`（monitor / analyze）
- `scripts/soak-lossy.sh`、`scripts/soak-lossy-audio.sh`

EasyTier 官方文档：

- Quick Networking：<https://easytier.cn/en/guide/gui/basic.html>
- 配置选项（peers、network-name/secret、disable-p2p、external-node 等）：<https://easytier.cn/en/guide/network/configurations.html>
- 公共共享节点：<https://easytier.cn/en/guide/network/host-public-server.html>
