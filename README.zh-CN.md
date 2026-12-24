<p align="center">
  <img src="./docs/icon.png" width="96" height="96" alt="Crisp Liquid Glass App Icon" />
</p>

<h1 align="center">Crisp</h1>

<p align="center">
  <a href="./README.md">English</a> | <strong>简体中文</strong>
</p>

基于 **Rust 存储与模糊检索引擎** + **macOS 26/27 原生 Liquid Glass 悬浮分岛界面** 打造的极速剪贴板工具。保留了 Maccy 纯键盘肌肉记忆的速度，彻底解决了截图看不清、`file://` 路径干显、长文本腰斩省略与大规模历史检索卡顿的问题。

![Crisp 双栏高清预览](./docs/preview.png)

---

## 核心特性

- **截图不再是 30px 的模糊色块**：左侧列表采用 `126×70` Retina 智能裁切缩略图卡片，右侧实时联动高清大图舞台；喜欢极简窄窗也可随时按 `⌘\` 切换单栏紧凑模式。
- **搜图里的字（Apple 神经网络引擎离线 OCR）**：图片入库后后台自动调用 macOS 原生 `Vision.framework` 离线识别中英文（几乎零 CPU 占用）。搜索框输入截图里的任意文字即可命中对应图片，按 `⇧⌘C` 直接一键提取图内文字。
- **`file://` 与本地媒体文件一等公民化**：无论是 Finder 复制文件还是复制 `file:///Users/.../录屏.MP4` 文本路径，自动解码为干净文件名、体积标签与 `QuickLook` 真实缩略图 / 视频首帧预览。
- **`BLAKE3` 内容寻址 + 64-bit `dHash` 感知去重**：通过 `ImageIO` 硬件层将剪贴板笨重的原始 TIFF 截图无损转为紧凑 PNG 与 Retina 缩略图，按 `BLAKE3` 哈希去重落盘，并对 5 秒内连续重复截图做感知去重。
- **5 万条记录亚毫秒检索**：内存热索引 + 64-bit Unicode 字符布隆过滤器 + Helix 编辑器同款 [`nucleo-matcher`](https://github.com/helix-editor/nucleo) 模糊匹配引擎 + SQLite (`WAL` + `mmap`)。
- **三种呼出定位模式随切随用**：支持 **屏幕中央（Spotlight 式）**、**跟随鼠标光标（自动多屏边缘防裁切）**、**屏幕右上角 / 菜单栏下方** 三种弹出位置，可在搜索胶囊右侧定位菜单、菜单栏右键或偏好设置（`⌘,`）一键切换。
- **原生内置 AI Agent 接入（`crisp` CLI + 全局 Skill + `crisp mcp`）**：应用包自带轻量 Rust 二进制，在 `⌘,` 设置里一键安装 `~/.local/bin/crisp` 与全局 `SKILL.md`（并支持 `crisp mcp` 标准 `stdio` 协议），让 Claude Code / Codex / Antigravity 直接看你刚截的图与历史记录，同时默认物理过滤 API Key 等敏感密钥。
- **一键迁移 Maccy 历史**：在偏好设置（`⌘,`）点击 `Import Database…`，即可无损导入现有 Maccy 的文本、链接、置顶与历史图片，并为导入的图片自动补齐离线 OCR 索引。

---

## 使用场景：把素材留在剪贴板，一句话交给 AI

平时做调研或写方案时，你通常会顺手复制几样零散资料：一份本地文件、一段论文摘要、几段网页正文，还有聊天里的关键讨论记录或截图。

以前要在几个窗口之间来回切，把这些内容一条条粘贴进 Codex、Claude 或聊天框里，再补上提示词。开启 Crisp 的 AI 接入后，边看边复制就行，最后直接对 Agent 说一句：

> 「参考剪贴板里的资料，帮我整理一份调研总结。」

按 `⌘,` 打开设置，勾选 **Enable AI Agent Access** 即可启用或随时关闭。这个开关默认关闭；开启后为了更省事，会让本地 Agent 通过 Skill 读取你的剪贴板（API Key 和密码仍默认屏蔽）。

---

## 实测性能基准（Apple Silicon · 50,001 条混合记录）

本地可随时运行 `make bench`（`cargo run --release --example bench_search`）复现：

| 检索场景（50,001 条内存热索引） | 耗时 (µs) | 耗时 (ms) |
| :--- | ---: | ---: |
| 空查询面板唤醒（Top 80） | **49.2 µs** | **0.049 ms** |
| 中文短语检索（`精准验证矩阵`） | **88.5 µs** | **0.088 ms** |
| 截图内 OCR 文字检索（`information-presentation`） | **91.3 µs** | **0.091 ms** |
| 多核模糊代码检索（`srchfzzyidx`，命中 8,334 条） | **3,450.6 µs** | **3.451 ms** |

- **应用包体积**：`Crisp.app` 仅 **4.3 MB**（无 WebView / Electron / Tauri 运行时）
- **原生唤醒与滚动**：非抢焦点 `NSPanel` + `NSTableView` 单元复用，支持 120Hz ProMotion 满帧滚动

---

## 安装

### 一行命令安装（推荐）

自动下载最新 Apple Silicon + Intel 通用包到 `/Applications/Crisp.app` 并启动，不触发浏览器下载的 Gatekeeper 拦截弹窗：

```bash
curl -fsSL https://raw.githubusercontent.com/star-evan/crisp/main/install.sh | bash
```

### 手动下载（GitHub Releases）

从 [GitHub Releases](https://github.com/star-evan/crisp/releases/latest) 下载 `Crisp-macos-universal.zip`，拖进 `/Applications` 后，在终端执行一行清掉浏览器隔离标记即可直接打开（个人开源项目，未购买付费 Apple Developer 证书）：

```bash
xattr -cr /Applications/Crisp.app
```

## 编译与运行

仅依赖 macOS 上的 **Rust (`cargo`)** 与 **Xcode / Swift 5.10+**，无任何第三方代码生成工具依赖：

```bash
git clone https://github.com/star-evan/crisp.git
cd crisp

# 编译打包 dist/Crisp.app
make app

# 启动并呼出主面板
make run

# 安装到 /Applications/Crisp.app
make install

# 构建 Apple Silicon + Intel 通用二进制发行包
make universal
```

---

## 快捷键一览

| 快捷键 | 功能 |
| :--- | :--- |
| `⇧⌘V` *(可在设置中切换)* | 全局呼出 / 隐藏 Crisp |
| `↑` / `↓` 或 `⌃P` / `⌃N` | 上下切换记录（焦点始终留在搜索框） |
| `↩` | 粘贴选中项到当前活动窗口 |
| `⇧↩` | 强制以**纯文本**粘贴（若选中图片则直接粘贴图内 OCR 文字） |
| `⌘1` … `⌘9` | 一键粘贴第 `1…9` 条记录 |
| `⇧⌘C` | 一键复制图片内的 **OCR 文字** 或文件的**完整路径** |
| `⌘D` | 置顶 / 取消置顶 |
| `⌘R` | 在 Finder 中定位原文件或缓存图片 |
| `⌘E` | 显隐自动脱敏的密钥（`sk-...`、`ghp_...`、`AKIA...`、JWT、私钥） |
| `⇥` / `⇧⇥` | 切换分类筛选（全部 / 图片 / 文本代码 / 文件 / 链接与色值 / 置顶） |
| `⌘\` | 切换 **双栏高清预览** / **极简窄单栏** 模式 |
| `⌘⌫` / `⌥⌘⌫` | 删除当前项 / 清空所有非置顶记录（自动回收无引用图片文件） |
| `⌘,` | 打开偏好设置 & **Maccy 一键导入** |

---

## 开源协议

[MIT](./LICENSE) © [star-evan](https://github.com/star-evan)
