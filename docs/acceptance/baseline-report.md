# macrdp v0.19.0 基线验收报告（本机自动化部分）

(our-fork 51)

| 项 | 值 |
|---|---|
| 日期 | 2026-12-17（CST，UTC+8） |
| 工作区 | `/Volumes/DataSet/mstsc/worktrees/acceptance`，分支 `fork/acceptance`，基准 `2d13f86` |
| 本机环境 | macOS 27.3（build 26C60），arm64；`/bin/bash` 3.2.57；python3 3.12.13；lsof、openssl 可用 |
| 被测版本 | clintcan/macrdp **v0.19.0** 官方 release |
| 自动化脚本 | `scripts/acceptance/smoke-local.sh`（(our-fork 50)） |
| 人工验收矩阵 | `docs/acceptance/easytier-matrix.md`（(our-fork 52)） |

本报告覆盖规划 §6、§9 P0、§10、§11 中能在**单台 Mac、没有 Windows 客户端、EasyTier 未运行**的条件下完成的部分：release 输入校验、CLI/config 参数核对、本地启动、端口监听与 RDP TLS 握手。需要 Windows 客户端、EasyTier 组网、TCC 交互和真实账号的 P0 全链路与 P4 矩阵项，见人工矩阵；本报告不把它们计为已通过。

## 1. 输入与完整性

下载物保存在仓库外的 `/Volumes/DataSet/mstsc/artifacts/baseline/upstream-v0.19.0/`（不入 git）。

| 校验项 | 结果 |
|---|---|
| release | `clintcan/macrdp` tag `v0.19.0` |
| 资产 | `SHA256SUMS`、`macrdp-v0.19.0-aarch64-apple-darwin.tar.gz`（同一 SHA256SUMS 还列有 app.zip 与 usb.dmg，本次未下载） |
| tar.gz SHA-256 | `b79f4640b8f5ff2d9bbb9e9e0853b7120ee52fc5fbea3d9313aa9f2f06a89c15`，与 `SHA256SUMS` 对应行一致；`shasum -a 256` 实测一致 |
| 解压内容 | 顶层目录 `macrdp-v0.19.0-aarch64-apple-darwin/`：`LICENSE-APACHE`、`LICENSE-MIT`、`README.md`、`macrdp`（18,424,736 字节）；无 helper/控制器二进制 |
| 架构 | `file`：`Mach-O 64-bit executable arm64`；`lipo -info`：`Non-fat file ... architecture: arm64` |
| 签名 | ad-hoc（`Signature=adhoc`，`flags=0x10002(adhoc,runtime)`，`TeamIdentifier=not set`）；`codesign --verify --verbose=2` 通过（valid on disk / satisfies its Designated Requirement） |
| 隔离属性 | `xattr -l` 无输出（无 quarantine） |
| 版本输出 | `./macrdp --version` → `macrdp 0.19.0`，退出码 0 |
| 帮助输出 | `./macrdp --help` 退出码 0，共 260 行，保存为 `macrdp-help.txt` |

异常记录：首次 `./macrdp --version` 返回 137（`Killed: 9`）；紧接着重跑及后续 4 次均返回 0 并输出 `macrdp 0.19.0`。原因未查明，记入 §7 风险，不作为稳定复现。

## 2. 规划参数核对

依据 v0.19.0 的 `--help`（`macrdp-help.txt` 行号）与 `src/main.rs` 的 `args_from_config()`（config.env → Args 的映射，约 2872–3010 行）。

| 规划中的参数 | v0.19.0 `--help` | config.env 等价键 | 结论与备注 |
|---|---|---|---|
| `--bind 0.0.0.0:3390` | L6 `--bind <BIND>`，默认 `127.0.0.1:3390` | `BIND` | 6.1/6.2 均有；loopback 默认值会造成"本机监听但 Windows 连不上"的假象，验收需显式 0.0.0.0 |
| `--enable-udp-multitransport` | L199 | `ENABLE_UDP_MULTITRANSPORT=1` | 6.1 有；同地址同端口另绑 UDP；单独开启时 EGFX 仍在 TCP |
| `--udp-migrate-egfx` | L202 | `UDP_MIGRATE_EGFX=1` | 6.1 有；需 multitransport；约 3 s 静默 ack 后回退 EGFX 到 TCP |
| `--enable-aac` | L176 | `ENABLE_AAC=1` | 6.1/6.2 均有；AAC-LC 替代 PCM；帮助明文写约 40–50 ms 编码启动延迟 |
| `--enable-lossy-audio` | L208 | `ENABLE_LOSSY_AUDIO=1` | 6.1 有；隐含 multitransport；需 AAC + H.264；1+1 双发（源码在 4618–4622 行把 DUP 置 1） |
| `--adaptive-bitrate` | L205 | `ADAPTIVE_BITRATE=1` | 6.1/6.2 均有；H.264 的 TCP/UDP 两路均生效 |
| `--map-ctrl-to-cmd` | L238 | `MAP_CTRL_TO_CMD=1` | 6.1/6.2 均有 |
| `--keychain` | L40 | `USE_KEYCHAIN=1` | 6.1/6.2 均有；config 在 `PASSWORD_FILE` 缺省时 `USE_KEYCHAIN` 默认 1；两者同时启用会在启动时报错 |
| `--audit-file` | L58 `--audit-file <AUDIT_FILE>` | `AUDIT_FILE` | 规划 6.x 未直接使用；为 P2/P3 部署审计预留 |
| `--virtual-display` | L67 | `VIRTUAL_DISPLAY=1`（`VD_WIDTH`/`VD_HEIGHT`） | 规划 6.x 未直接使用；帮助要求与 `--width`/`--height` 一起用 |
| `--config <CONFIG>` | L250 | — | `--config` 存在时 config.env 重写 Args，其余 CLI flag 被忽略；`EXTRA_FLAGS` 在专用键之后追加 |
| `-V, --version` | L259 | — | 实测输出 `macrdp 0.19.0` |

补充：`--password-file <PASSWORD_FILE>` 在 L43；`--log-dir` 在 L55。隐藏兼容 flag `--enable-h264` 存在（`src/main.rs:530`，`hide = true`），H.264 默认开启，关闭用 `--no-h264`；`scripts/soak-lossy*.sh` 示例里的 `--enable-h264` 因此仍可用。

## 3. 冒烟脚本

`scripts/acceptance/smoke-local.sh`（(our-fork 50)，`/bin/bash` 3.2 兼容，可执行）：

- 用法：`smoke-local.sh <macrdp-binary> [--port N] [--timeout S] [--keep] [--help]`。`--port` 限 1024–65535；不传时用 python3 找空闲端口。
- 全部运行态落在 `mktemp -d` 工作目录：随机假密码文件（chmod 600）、最小 config.env（`BIND=127.0.0.1:<port>`、`USERNAME`、`USE_KEYCHAIN=0`、`PASSWORD_FILE`、`LOG_DIR`）、重定向的 `HOME`（证书与权限状态文件都落在临时 HOME，不碰真实用户目录）。
- 启动 `<binary> --config <temp>/config.env`，用 `lsof -a -p <pid> -iTCP:<port> -sTCP:LISTEN` 确认**是该 PID**在监听，超时默认 30 s。
- python3 探针发 X.224 Connection Request，`RDP_NEG_REQ` 报 SSL|HYBRID|HYBRID_EX（0x0B），随后做 TLS 握手（校验关闭），输出证书 subject/SAN/SHA-256 指纹、TLS 版本和协商结果；**不发 CredSSP token、不做 NLA 登录、不申请或修改 TCC**。
- 无论判定结果，trap 都结束进程并清理工作目录；`--keep` 保留并打印路径。退出码 0 = 端口监听且 TLS 成功，1 = 判定失败，2 = 用法错误，3 = 环境错误。
- v0.19.0 启动时先按账号做 PAM 密码校验；非 TTY 且假密码校验失败会进入"park 轮询、永不监听"分支，所以临时 config.env 通过已文档化的 `EXTRA_FLAGS="--skip-auth"` 跳过 PAM。`--skip-auth` 只在 loopback 生效，配置中绑定地址固定为 127.0.0.1。这一步与 NLA/CredSSP 登录无关。

## 4. 实测记录

### 4.1 最终通过的一轮

端口 43921，`lsof -nP -iTCP:43921 -sTCP:LISTEN` 先确认为空，然后：

```bash
/bin/bash scripts/acceptance/smoke-local.sh \
  /Volumes/DataSet/mstsc/artifacts/baseline/upstream-v0.19.0/macrdp-v0.19.0-aarch64-apple-darwin/macrdp \
  --port 43921 --timeout 40 --keep
# script-exit=0
```

判定输出：

```text
PORTS: PASS (127.0.0.1:43921 listening, pid 84607)
TLS: PASS (TLS_OK subject=[commonName=sdeMacBook-Pro.local] alt=[DNS:sdeMacBook-Pro.local,DNS:sdeMacBook-Pro,DNS:localhost,IP Address:127.0.0.1,IP Address:0:0:0:0:0:0:0:1,IP Address:192.168.2.3,IP Address:10.10.10.137] sha256=71:AE:8B:02:82:D8:E5:B9:7F:5D:13:1D:CC:80:91:A0:8F:76:22:BC:DE:F1:17:ED:A1:5C:A6:01:C6:15:EE:69 protocol=TLSv1.3 selected=0x00000008)
EXIT: process still running when judged
RESULT: PASS
```

证书指纹 `71:AE:8B:02:82:D8:E5:B9:7F:5D:13:1D:CC:80:91:A0:8F:76:22:BC:DE:F1:17:ED:A1:5C:A6:01:C6:15:EE:69` 来自本次运行。脚本每次用全新的临时 HOME，证书在首次启动时生成，**每次运行指纹都会变化**；真实部署应在 `~/Library/Application Support/macrdp` 持久化后核对。

关键日志（`$WORK/logs/macrdp.log`）：

```text
macrdp starting version="0.19.0"
health-check watchdog armed interval_secs=15 timeout_secs=30 failures=2
WARN macrdp: --skip-auth set; using the given password verbatim without PAM check (loopback only)
INFO macrdp::permissions: Screen Recording permission already granted
WARN macrdp::permissions: Accessibility permission NOT granted. Open Setup Guide in macrdp Controller to enable keyboard and mouse input.
INFO macrdp: generating new self-signed TLS cert dir=.../home/Library/Application Support/macrdp
INFO macrdp: desktop size width=1728 height=1117 detected_w=1728 detected_h=1117
INFO macrdp::h264: EGFX/H.264 pipeline configured wire_format=AnnexB width=1728 height=1117 fps=60 keyframe_secs=2.0 max_in_flight=2
INFO macrdp: macrdp listening — connect with: mstsc / xfreerdp at port 43921 as s addr=127.0.0.1:43921 user=s
INFO macrdp::audit: schema_version=1 macrdp_version="0.19.0" host="sdeMacBook-Pro.local" event="accept" src_ip=127.0.0.1 src_port=64643
WARN macrdp::audit: schema_version=1 macrdp_version="0.19.0" host="sdeMacBook-Pro.local" event="auth" src_ip=127.0.0.1 src_port=64643 outcome="did_not_complete" reason=[write all] custom error
INFO ironrdp_server::server: Connection ended peer=Some(127.0.0.1:64643) error=Error { context: "accept_credssp", ... Os { code: 32, kind: BrokenPipe, ... } }
INFO macrdp::audit: schema_version=1 macrdp_version="0.19.0" host="sdeMacBook-Pro.local" event="disconnect" src_ip=127.0.0.1 src_port=64643 duration_ms=56 outcome="failure"
```

`auth outcome="did_not_complete"`、`accept_credssp` 的 BrokenPipe 与 `disconnect outcome="failure"` 是**预期**的：探针在 TLS 握手完成后主动断开，没有发送 CredSSP，header 注释和脚本内注释都写明了这一范围。`Accessibility permission NOT granted` 是终端进程的真实 TCC 状态；监听仍建立，说明该 WARN 不阻塞监听（见 §5）。本次 `Screen Recording permission already granted`，缺屏幕录制权限的分支没有在本机触发。

### 4.2 首轮失败与修正（保留记录）

首轮探针在 `RDP_NEG_REQ` 中只报 `SSL`，server 拒协商，日志为：

```text
security protocol mismatch ... server requires SecurityProtocol(HYBRID | HYBRID_EX) ... client only offered SecurityProtocol(SSL)
```

探针收到 `failureCode=0x00000005`。这确认 v0.19.0 服务端强制 NLA 类安全协议。探针改为报 `SSL|HYBRID|HYBRID_EX` 后，server 选择 `0x00000008`（HYBRID）并进入 TLS；PASS 轮次的 `selected=0x00000008` 即此结果。脚本头注释同步写明了这一点。

## 5. 结论

### 本机已自动验证

- 官方 v0.19.0 release 的 arm64 二进制可执行；tar.gz 的 SHA-256 与 `SHA256SUMS` 一致；签名校验通过。
- 规划 §6.1/§6.2 使用的 8 个参数（`--bind`、`--enable-udp-multitransport`、`--udp-migrate-egfx`、`--enable-aac`、`--enable-lossy-audio`、`--adaptive-bitrate`、`--map-ctrl-to-cmd`、`--keychain`）在 v0.19.0 的 `--help` 中全部存在，config.env 等价键也有对应实现；`--audit-file`、`--virtual-display` 同样存在。完整核对表见 §2。
- 可用 `--config` + 最小 config.env 启动；`BIND=127.0.0.1:43921` 实际监听，日志给出 `macrdp listening ... addr=127.0.0.1:43921`。
- 服务端要求 NLA（HYBRID|HYBRID_EX）；探针报 0x0B 时协商为 HYBRID 并完成 **TLSv1.3** 握手；用隔离 HOME 自动生成的临时自签证书（subject `commonName=sdeMacBook-Pro.local`，SAN 含 localhost、127.0.0.1、::1、192.168.2.3、10.10.10.137）。
- 启动时先做 PAM 密码校验：假密码在有/无 TTY 下的表现不同，headless smoke 用已文档化的 `EXTRA_FLAGS="--skip-auth"` + loopback 绕过 PAM；NLA/CredSSP 未执行。
- 权限 WARN 与监听解耦：`Accessibility permission NOT granted` 时监听照常建立。`Screen Recording` 在本次运行已授予，缺该权限时的行为未在本机复测。

### 需要人工在 Windows + EasyTier 环境验证

以下任一项都未在本报告中执行或计为通过：

- P0 全链路（规划 §9）：按 §6.1 参数经 EasyTier 直连，Windows mstsc 的 NLA 登录、剪贴板文本/富文本/图片双向、1 GiB 文件夹复制、系统音频、UDP 协商。
- P4 场景矩阵：EasyTier 直连 + 中继 × Windows 10/11 × mstsc / Windows App，共 8 个场景；5/10/15% 人工丢包；48 小时 soak。
- 规划 §10 的量化指标：1080p/60fps 输入到显示 p95 < 50 ms、音频延迟 < 100 ms、无爆音、48 h 无 panic 与无内存泄漏。
- 规划 §11 的各项继承限制（锁屏、单会话、DRM 黑屏、44.1 kHz、mstsc 重连空白、AVC444、3389 需 root、TCC 随签名留存）在真实客户端上的表现。

人工步骤、期望结果与记录表见 `docs/acceptance/easytier-matrix.md`。

## 6. 环境事实

| 事实 | 状态 |
|---|---|
| `/Applications/easytier-gui.app` | 存在，版本 2.6.4，**未运行**（`pgrep -fl easytier` 无结果） |
| Windows 客户端 | 本机没有 |
| EasyTier 组网 | 本次未启动、未加入网络 |
| 网络设置 | 本次未运行 `netshape.sh`、`udp-block.sh`，未使用 sudo |
| TCC | 本次未申请、未修改 |
| 真实密码 / Keychain | 本次未读取、未写入；smoke 只用随机假密码 |
| 系统安装目录 / LaunchAgent | 本次未写入 `/Applications`、`~/Library/Application Support/macrdp`、`~/Library/LaunchAgents` |
| 主仓符号链接 | 未触碰 `~/.cache/mstsc/target-macrdp` |

## 7. 遗留风险与备注

- `--version` 首次出现一次 137（`Killed: 9`），随后 4 次正常；根因未证实。若再次出现，用 `Console.app`/系统日志确认是否为首次运行的系统代码签名评估。
- release tar.gz 只有服务端主二进制，不带控制器、helper 或 .app 包。需要 TCC 的验收应使用签名稳定、安装到 `/Applications` 的 `.app`（规划 §11.8：ad-hoc 重建会导致权限丢失）；直接运行命令行二进制只能验证协议与监听路径。
- 参数长期存在性：本次仅核对 v0.19.0；上游后续升级需重新跑本脚本与 §2 表（尤其隐藏兼容 flag `--enable-h264` 与 `EXTRA_FLAGS` 的追加语义）。
- smoke 的临时 HOME 预建了 `~/Library/Application Support`，否则 v0.19.0 的 permissions monitor 会以 ENOENT 打一条 WARN（监听不受影响）；最终版脚本已消除这条环境噪声。
- 本报告中的证书指纹只对应 2026-12-17 的 43921 端口那一次运行。
- v0.19.0 帮助提示 `--udp-migrate-egfx` 在丢包下约 3 s 静默 ack 后回退 EGFX 到 TCP；`--enable-aac` 约增加 40–50 ms 编码启动延迟。这两点直接影响 §10 的量化验收，矩阵已列为测量备注。

## 8. 复现命令

```bash
cd /Volumes/DataSet/mstsc/worktrees/acceptance
ART=/Volumes/DataSet/mstsc/artifacts/baseline/upstream-v0.19.0
BIN="$ART/macrdp-v0.19.0-aarch64-apple-darwin/macrdp"

shasum -a 256 "$ART/macrdp-v0.19.0-aarch64-apple-darwin.tar.gz"
file "$BIN"; lipo -info "$BIN"
codesign --verify --verbose=2 "$BIN"
"$BIN" --version
"$BIN" --help > "$ART/macrdp-help.txt"

lsof -nP -iTCP:43921 -sTCP:LISTEN   # 预期无输出
/bin/bash scripts/acceptance/smoke-local.sh "$BIN" --port 43921 --timeout 40 --keep
```

自动化边界到此为止；P0 全链路与 P4 矩阵按 `docs/acceptance/easytier-matrix.md` 继续。
