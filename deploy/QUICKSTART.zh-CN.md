# 末日生存指南 — 运维快速上手

[English](QUICKSTART.md) | 简体中文 | [返回 README](../README.zh-CN.md)

面向在线镜像、离线 Wi-Fi 热点、本机分享节点、物理介质分发与离线完整性校验的零授权部署指南。

> **隐私隔离**：收藏（`ark:bookmarks`）、闪卡排程（`ark:schedules`）与每轮练习张数偏好（`ark:prefs`）严格保存在访问者自己的浏览器本地存储中，绝不会进入快照、便携 ZIP、克隆包或同步数据。

> **预编译 Release ZIP 与源码构建**：直接下载预编译 Release 压缩包（见 [README](../README.zh-CN.md)）**既不需要** Node.js 也不需要 Go——解压后双击 `1-OPEN-GUIDE.html` 或 `2-START-NODE.*`（树莓派上运行 `sudo bash 2B-PI-HOTSPOT-INSTALL.sh`）即可使用。只有从 `git clone` 源码构建时才需要看第 **0** 节。

---

## 0. 源码构建（`git clone` 后首次准备）

构建产物（`bin/`、`dist/`、`keys/` 与 `release-kits/`）均已被 git 忽略，全新 `git clone` 仓库不含 `./bin/arknode`、`./dist` 或 `./node-data`。

- **环境要求**：**Node.js `>= 22`** 与 **Go `>= 1.22`**，零第三方 npm 包、零外部 Go 模块。

### 方式 A：构建自签名的节点与快照

```sh
# 1. Generate offline Root + Release Ed25519 keys (keep keys/local/root.key.pem private)
node builder/trust.mjs keygen --out keys/local

# 2. Build native ./bin/arknode (auto-embeds keys/local/root.pub.b64) and signed ./dist
make build-node build-site KEYS_DIR=keys/local

# 3. Optional: install arknode onto PATH (also visible under sudo secure_path)
sudo install -m 0755 ./bin/arknode /usr/local/bin/arknode
```

执行后生成：

- 可执行节点程序：`./bin/arknode`（执行了第 3 步时同时安装至 `/usr/local/bin/arknode`）
- 已签名静态快照目录：`./dist`（可用 `--data ./dist` 以只读模式直接启动，也可用 `./bin/arknode clone --from ./dist --data ./node-data` 克隆为可增量更新的托管目录）

### 方式 B：仅构建 `arknode` 以克隆现有镜像

```sh
# Embed the mirror's base64 root public key (or pass --trust-key at runtime)
make build-node ROOT_PUB_B64=<mirror-root-pubkey-b64>
./bin/arknode clone --from https://<mirror-host> --data ./node-data --locales zh-Hans,en
```

### 构建便携包与种子包（`make kit`）

在 `release-kits/` 生成确定性离线 ZIP 包（6 个轻量单平台包、5 个内置全部 6 个已签名平台二进制的全能种子包以及 `SHA256SUMS.txt`）：

```sh
# Auto-generates keys/local if KEYS_DIR is omitted and keys/local does not exist yet
make kit

# Optional overrides with an existing keys dir: primary kit language, integer version, and subset of locales
make kit KEYS_DIR=keys/local KIT_LANG=zh-Hans VERSION=2 LOCALES=zh-Hans,en
```

- `KIT_LANG`（默认 `en`）：指定 `1-OPEN-GUIDE.html` 的主语言及 `3-README.txt` 排在最前的语言段落。
- `VERSION`（默认 `1`）：写入 `manifest.json` 的单调递增整数快照版本号。
- `LOCALES`（默认全 11 语种）：要打包的逗号分隔语种列表。

---

## 1. 零参数本机节点与 `/_node` 控制台（`arknode` / `arknode start`）

直接无参数运行 `./bin/arknode`（或 `./bin/arknode start`）即可启动面向笔记本和台式机的个人分享节点：

```sh
./bin/arknode
```

自动完成的行为：

- **自动发现快照**：依次在可执行文件上级目录与当前工作目录下查找 `data/`、`node-data/`、`dist/`，最后检查当前目录中是否存在 `state.json` 或 `manifest.json`。
- **自动选择端口**：在 `0.0.0.0` 上按顺序探测 `8080..8099` 中首个空闲端口（若 20 个端口全被占用，则回退为系统自动分配端口）。
- **本机控制台（`/_node`）**：在浏览器打开 `http://127.0.0.1:<port>/_node`（此时关闭 Captive Portal）。控制台仅允许 loopback 连接（`127.0.0.1` / `::1`），`/_node/sync` 与 `/_node/stop` 强制 `POST` + 256-bit CSRF token，提供大尺寸内联 SVG 二维码、局域网访问地址、U 盘 / URL 更新表单与 **停止** 按钮。
- **只读模式与托管模式**：
  - **托管模式（`state.json`）**：由 `arknode clone` 创建（或预编译便携 ZIP 自带），启用局域网节点发现及 `/_node/sync` 原地更新。
  - **只读模式（`manifest.json`）**：例如直接指向 `./dist` 等静态快照目录，可正常提供浏览服务，但禁用局域网发现与 `/_node/sync` 原地更新。

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--data <dir>` | 自动发现 | 节点数据目录（`state.json`）或扁平快照目录（`manifest.json`） |
| `--addr <host:port>` | 首个空闲 `8080..8099` | 显式指定 HTTP 监听地址 |
| `--trust-key <b64>` | 编译期内嵌公钥 | 显式覆盖 base64 Ed25519 根公钥（绝不自动读取磁盘文件） |
| `--no-browser` | `false` | 不自动打开 `http://127.0.0.1:<port>/_node` |
| `--no-lan-discovery` | `false` | 禁用 UDP 局域网节点发现广播与自动同步 |

---

## 2. 静态托管 / GitHub Pages / Cloudflare Pages / IPFS

构建产物 `dist/` 是纯静态站点，全部采用相对路径，零外部请求，不依赖后端服务。

- **GitHub Pages / Cloudflare Pages / 任意 HTTP 服务器**：原样上传 `dist/` 目录内容。务必将 `keys.json`、`keys.sig`、`manifest.json` 与 `manifest.sig` 保留在根目录，以便 `arknode` 节点校验并克隆你的镜像。
- **IPFS**：递归添加 `dist/` 并分享生成的 CID：

```sh
ipfs add -r dist/
```

- **静态托管与运行 `arknode` 的区别**：
  - 静态托管已支持零 JS 阅读、智能文件夹、语言切换、前端搜索（有 JS 时加载 `search.json`）、闪卡（`cards.json`）、`/{lang}/offline.html`、根目录信任元数据（`keys.*`、`manifest.*`）以及 `binaries/*`（若构建时包含二进制）。
  - 零 JS 服务端 `/search` 回退、内容包（`/clone/pack.zip` 与 `/clone/pack.tar.gz`）以及 `/clone/kit/<target>.zip` 动态离线打包流式下载必须由运行中的 `arknode` 提供（跨平台打包另需包含全部 6 个已签名二进制的种子包快照）。在纯静态托管上，`*/clone.html` 中的这些 `/clone/*` 链接会返回 404。

---

## 3. Linux / 树莓派离线开放热点（`SURVIVAL-GUIDE`）

Linux 与树莓派节点可广播开放 Wi-Fi 热点（`SURVIVAL-GUIDE`）并启用 Captive Portal 自动跳转，附近手机、平板和笔记本连上即可直接阅读。

### 一键永久热点（推荐 — Raspberry Pi OS）

在完成第 **0** 节构建的源码仓库目录运行：

```sh
sudo bash deploy/install-pi-hotspot.sh
```

或在解压后的 Linux 便携包 / 种子包目录运行：

```sh
sudo bash 2B-PI-HOTSPOT-INSTALL.sh
```

无需 root 或 Linux 环境即可预览生成的 `NetworkManager` 与 `systemd` 配置：

```sh
bash deploy/install-pi-hotspot.sh --dry-run --out-dir ./pi-preview
```

`deploy/install-pi-hotspot.sh` 常用参数：

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--iface <name>` | 自动探测 `/sys/class/net/*/wireless` | 无线网卡接口名 |
| `--ip <ipv4>` | `10.77.0.1` | `/24` 网段静态 IPv4 地址 |
| `--ssid <name>` | `SURVIVAL-GUIDE` | 开放 Wi-Fi 名称（1–32 个可打印 ASCII 字符） |
| `--channel <1-13>` | `6` | 2.4 GHz Wi-Fi 信道（`1..13`） |
| `--data <dir>` | 自动探测 | 源托管目录（`state.json`）或扁平快照目录（`manifest.json`） |
| `--arknode <path>` | 自动探测 | `arknode` 可执行文件路径 |
| `--trust-key <b64>` | 编译期内嵌公钥 | 显式传入的 base64 Ed25519 根公钥（仅显式传入时写入服务单元） |
| `--install-dir <dir>` | `/opt/survival-guide` | 目标安装目录 |
| `--dry-run` | `false` | 仅渲染配置，不修改 `/etc` 或 `/opt` |
| `--out-dir <dir>` | 临时目录 | `--dry-run` 渲染配置文件输出目录 |

安装脚本执行流程：

- 在改动 `/etc` 或 `/opt/survival-guide` **之前**先校验快照签名，且绝不自动从磁盘读取 `root.pub.b64`。
- 在线时自动通过 `apt-get` 补装缺失的 `hostapd`、`dnsmasq` 和 `iproute2`（离线且缺少依赖时会在改动系统前干净退出）。
- 将 `arknode`、快照数据、脚本与存在的快速上手文档（`QUICKSTART.md`、`QUICKSTART.zh-CN.md`）安装至 `/opt/survival-guide`。
- 写入 `/etc/NetworkManager/conf.d/99-survival-guide-unmanaged.conf` 与 `/etc/systemd/system/survival-hotspot.service`（`Restart=always`、`RestartSec=5`、`--lan-discovery`），解除 Wi-Fi 软锁，停用冲突的系统默认 `hostapd` / `dnsmasq` 服务，启动热点并打印二维码和卸载命令。

一键卸载并恢复普通 Wi-Fi 管理（默认保留 `/opt/survival-guide/data`；加 `--purge` 连同 `/opt/survival-guide` 一并删除，加 `--dry-run` 仅预览）：

```sh
sudo bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh
sudo bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh --purge
bash /opt/survival-guide/deploy/uninstall-pi-hotspot.sh --dry-run
```

### 手动 / 前台热点（`deploy/linux-hotspot.sh`）

#### 环境准备（Debian / Ubuntu / Raspberry Pi OS）

安装依赖并停用随包自启的系统服务，避免占用 53/67 端口：

```sh
sudo apt-get install -y hostapd dnsmasq iproute2
sudo systemctl disable --now hostapd dnsmasq
sudo rfkill unblock wifi
sudo nmcli device set wlan0 managed no
```

#### 非 root 预览（`--dry-run`）

```sh
bash deploy/linux-hotspot.sh --dry-run --out-dir ./hotspot-preview
```

启动前可先检查 `./hotspot-preview/hostapd.conf` 与 `./hotspot-preview/dnsmasq.conf`。

#### 启动前台热点

请先完成第 **0** 节构建，确保 `./bin/arknode` 与 `./dist`（或 `./node-data`）存在：

```sh
sudo bash deploy/linux-hotspot.sh \
  --ip 10.77.0.1 \
  --ssid SURVIVAL-GUIDE \
  --channel 6 \
  --data ./dist \
  --arknode ./bin/arknode
```

- 传 `--iface <name>` 可覆盖对 `/sys/class/net/*/wireless` 的自动探测。
- 指向托管克隆目录时可加上 `--data ./node-data --lan-discovery` 以开启局域网节点同步。
- 若 `./bin/arknode` 编译时未指定 `KEYS_DIR` / `ROOT_PUB_B64`，需显式传入 `--trust-key "$(cat keys/local/root.pub.b64)"`。
- 将系统 Captive Portal 探测请求（`/generate_204`、`/hotspot-detect.html`、`/connecttest.txt`、`/ncsi.txt`）重定向至 `http://10.77.0.1/`。
- 在终端打印 Wi-Fi 与访问地址二维码。
- 按 `Ctrl+C` 会自动停止 `arknode`、`dnsmasq` 和 `hostapd` 并清理临时 IP。

---

## 4. Windows / macOS / Android Termux（本地与局域网节点）

在 Windows、macOS 和 Android Termux 上，`arknode` 刻意**不修改**系统防火墙或 DNS。打开系统自带热点（或接入现有局域网），直接分享 HTTP 地址即可。

### 克隆、启动服务与打印二维码

Linux / macOS / Android Termux（使用第 0 节构建的 `./bin/arknode`，或在 Termux 免 root 直接运行 `arknode-linux-arm64`）：

```sh
./bin/arknode clone --from https://<mirror-host> --data ./node-data --locales zh-Hans,en
./bin/arknode serve --data ./node-data --addr 0.0.0.0:8080 --lan-discovery
./bin/arknode qr --url http://<your-lan-ip>:8080/
```

Windows PowerShell：

```powershell
.\arknode-windows-amd64.exe clone --from https://<mirror-host> --data .\node-data --locales zh-Hans,en
.\arknode-windows-amd64.exe serve --data .\node-data --addr 0.0.0.0:8080 --lan-discovery
.\arknode-windows-amd64.exe qr --url http://<your-lan-ip>:8080/
```

- 省略 `--locales` 可镜像全部 11 种语言。维护或同步包含 6 个已签名平台二进制的种子节点时，在 `clone`（或 `sync`）命令加上 `--with-binaries`。
- 使用 `8080` 端口无需 root 或管理员权限。

### `arknode serve` 与 `arknode qr` 参数

| 命令与参数 | 默认值 | 说明 |
| --- | --- | --- |
| `serve --addr <host:port>` | `:8080` | HTTP 监听地址（局域网共享请用 `0.0.0.0:8080`） |
| `serve --lan-discovery` | `false` | 通过 UDP `255.255.255.255:47719` 广播与发现同信任根节点并同步（需 `state.json`） |
| `serve --sync-url <url-or-dir>` | 空 | 上游 HTTP/IPFS 地址或本地目录，用于定时同步（需 `state.json`） |
| `serve --sync-interval <dur>` | `5m` | `--sync-url` 定时检查间隔 |
| `serve --captive-portal` | `true` | 将系统 Captive Portal 探测请求重定向至 `/` |
| `serve --local-console` | `false` | 在 `serve` 模式下显式开启仅限 loopback 的 `/_node` 控制台 |
| `qr --url <url>` | 必填 | 编码到终端二维码的 HTTP 地址 |
| `qr --ssid <name>` | 空 | 额外输出一个开放 Wi-Fi 二维码 |
| `qr --plain` | `false` | 输出无 ANSI 彩色的纯黑白 ASCII 二维码 |

---

## 5. U 盘 / SD 卡 / 蓝牙与静默离线克隆

### 单文件离线 HTML（无需启动服务）

每种语言都内置单文件离线版 `/{lang}/offline.html`（例如 `en/offline.html`、`zh-Hans/offline.html`）。可通过 U 盘、SD 卡或系统蓝牙文件传输发送，直接用浏览器以 `file://` 打开阅读。

### 离线目录克隆与增量同步

将已签名快照目录（或解压后的 `survival-guide-static.tar.gz`）拷入 U 盘或 SD 卡。在目标设备关闭无线电后离线执行：

```sh
# First-time clone from USB / SD card
./bin/arknode clone --from /media/usb/survival-guide --data ./node-data --locales zh-Hans,en

# Incremental sync when a newer snapshot arrives (inherits locales from state.json)
./bin/arknode sync --from /media/usb/survival-guide-v2 --data ./node-data

# Expand an existing clone to all 11 locales
./bin/arknode sync --from /media/usb/survival-guide-v2 --data ./node-data --locales all
```

所有文件都会先在暂存目录完成 Ed25519 签名链与 SHA-256 校验，再原子切换上线。若遇到拷贝残缺、文件被篡改或版本降级，同步会自动中止，原有正常快照不受影响。

---

## 6. 离线 SHA-256 校验、首次运行放行与自定义信任根

校验整个快照目录（可选同时校验内置平台二进制）：

```sh
./bin/arknode verify --dir ./snapshot
./bin/arknode verify --dir ./snapshot --locales zh-Hans,en --require-binaries
```

### 各平台哈希校验与首次运行放行

Linux：

```sh
sha256sum arknode-linux-amd64
chmod +x ./arknode-linux-amd64
```

macOS（Gatekeeper）：

```sh
shasum -a 256 arknode-darwin-arm64
xattr -dr com.apple.quarantine <unzipped-folder>
chmod +x ./arknode-darwin-arm64
```

若 macOS 仍拦截首次运行，前往 **系统设置 -> 隐私与安全性** 点击 **仍要允许**（或 **仍要打开**）。

Windows（SmartScreen）：

```powershell
Get-FileHash .\arknode-windows-amd64.exe -Algorithm SHA256
Unblock-File .\arknode-windows-amd64.exe
```

若 Windows SmartScreen 提示风险，点击 **更多信息 -> 仍要运行**。

### 自定义社区信任根

默认情况下，`arknode` 仅信任编译期内嵌的 Ed25519 根公钥，绝不自动读取磁盘上未签名的 `root.pub.b64`。独立社区需显式传入 `--trust-key`：

```sh
./bin/arknode verify --dir ./snapshot --trust-key <base64-root-pubkey>
./bin/arknode sync --from /media/usb/snapshot --data ./node-data --trust-key <base64-root-pubkey>
./bin/arknode serve --data ./node-data --addr 0.0.0.0:8080 --trust-key <base64-root-pubkey>
```

---

## 7. 故障排查

| 现象 | 原因 | 解决方法 |
| --- | --- | --- |
| `git clone` 后提示 `./bin/arknode: No such file or directory` | 构建产物已被 git 忽略 | 先执行第 **0** 节（`node builder/trust.mjs keygen --out keys/local` 再执行 `make build-node build-site KEYS_DIR=keys/local`），或直接下载预编译 Release ZIP。 |
| 右键放行 `2-START-NODE.command` 后 macOS 仍拦截 `bin/arknode` | Gatekeeper 隔离属性仍单独保留在 `bin/arknode` 上 | 执行 `xattr -dr com.apple.quarantine <unzipped-folder>`，或前往 **系统设置 -> 隐私与安全性** 点击 **仍要允许** / **仍要打开**。 |
| Windows SmartScreen 拦截 `2-START-NODE.bat` 或 `arknode-windows-amd64.exe` | 网上下载的未签名可执行文件 | 点击 **更多信息 -> 仍要运行**，或在 PowerShell 中运行 `Unblock-File`。 |
| 端口 `8080..8099` 被占用 | 本地已有其他服务占用了这些端口 | 零参数 `arknode` 会自动回退为系统分配空闲端口；也可显式传入 `--addr 0.0.0.0:<port>`。 |
| 树莓派 Wi-Fi 无法拉起（`rfkill`） | 无线网卡处于软锁状态 | 运行 `sudo rfkill unblock wifi`，然后重启 `survival-hotspot.service`（或重新运行 `deploy/linux-hotspot.sh`）。 |
| `hostapd` 或 `dnsmasq` 启动报错并提示 53/67 端口冲突 | 系统默认 `hostapd` / `dnsmasq` 服务在安装时自启 | 运行 `sudo systemctl disable --now hostapd dnsmasq` 后重试。 |
| `NetworkManager` 抢占 `wlan0` | 无线接口仍由 `NetworkManager` 托管 | 手动模式先运行 `sudo nmcli device set wlan0 managed no`；长期部署改用 `deploy/install-pi-hotspot.sh`（会自动写入 `/etc/NetworkManager/conf.d/99-survival-guide-unmanaged.conf`）。 |
| `manifest` 回滚或签名校验失败 | 新快照版本低于 `state.json`、文件被篡改或来自不同根公钥 | 切勿降级或混用 `vN` 与 `vMAJOR.MINOR.PATCH` 两套发布 Tag 规则。请重新拷贝完整的新版快照，或为自定义社区显式传入对应的 `--trust-key <base64-root-pubkey>`。 |
