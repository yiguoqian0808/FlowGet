# FlowGet 完整技术与交付文档

- **项目名称**：FlowGet（鸿蒙原生高性能下载管理器）
- **当前版本**：`1.5.0 beta`（`versionCode: 1005000`，`bundleName: com.flowget.download`）
- **目标平台**：HarmonyOS 6.0（API 20）手机、平板、PC / 2in1 统一工程
- **技术栈**：ArkTS + ArkUI（Stage 模型）、`@kit.RemoteCommunicationKit`（RCP）、`@kit.BasicServicesKit`（`request.agent`）、`@kit.NetworkKit`、`@kit.CoreFileKit`、`@kit.ArkData`、`@kit.AccountKit`、`@kit.CryptoArchitectureKit`、`@kit.LiveViewKit`、`@kit.NotificationKit`、`@kit.ArkWeb`
- **云端配套**：Cloudflare Workers + D1 SQLite（数据存储）+ 腾讯云 EdgeOne Pages 海外可用区（国内直连代理与静态分发）
- **许可说明**：原创内容采用 CC BY-NC-SA 4.0；参考上游 `CYQawa/YunX` 的派生文件保留 AGPL-3.0 协议头（`DouyinWeb.ets`、`WeiboResolver.ets`、`XhsResolver.ets`、`BaiduResolver.ets`）。

---

## 1. 项目目录结构

```text
FlowGet/
├── AppScope/                             # 应用级配置与分层图标资源
│   ├── app.json5                         # bundleName、versionCode、versionName
│   └── resources/base/                   # 应用名称与 1024×1024 分层图标
├── build-profile.json5                   # 工程构建与产品目标配置（不含签名密钥）
├── hvigorfile.ts                         # Hvigor 构建脚本
├── oh-package.json5                      # 根依赖声明（零第三方 ohpm 依赖）
├── entry/                                # 主 HAP 模块
│   ├── build-profile.json5               # 模块构建配置
│   ├── oh-package.json5                  # 模块依赖声明
│   └── src/main/
│       ├── module.json5                  # Ability、权限与网络配置
│       ├── resources/                    # 颜色、文案、页面路由、实况窗图标（rawfile）
│       └── ets/
│           ├── entryability/
│           │   └── EntryAbility.ets      # 应用生命周期、全屏安全区、通知点击路由
│           ├── pages/
│           │   └── Index.ets             # 主界面（首页/下载/文件与历史/账号/设置、弹窗队列、无头抖音探测、登录 WebView）
│           ├── design/
│           │   ├── Tokens.ets            # 深色/浅色设计令牌、间距、圆角、阴影
│           │   └── LiquidButton.ets      # 液态按压回弹按钮组件
│           ├── core/                     # 纯领域逻辑层（无鸿蒙系统 API 依赖，可独立单测）
│           │   ├── Models.ets            # DownloadTask、HistoryEntry、TransferSpec、BatchSummary 等模型
│           │   ├── PathPolicy.ets        # 安全相对路径规范化、防目录穿越、直链域名校验
│           │   ├── Recovery.ets          # 预检规划、去重、本地冲突检测与补下载规划
│           │   ├── Scheduler.ets         # 并发调度队列与补位选择
│           │   ├── ShareText.ets         # 中文分享文案拆链、提取码自动识别、TSV 批量解析
│           │   └── VideoPage.ets         # 视频平台页面 HTML/JSON 媒体提取与域名白名单
│           ├── providers/                # 网盘抽象与递归扫描层
│           │   ├── Provider.ets          # LinkKind 链接分类与 CloudProvider 接口定义
│           │   └── CloudScan.ets         # 网盘 BFS 递归目录扫描（保留原目录树、防循环与重名冲突）
│           ├── services/
│           │   └── DownloadService.ets   # 核心下载编排服务（双引擎调度、5 秒滑窗测速、持久化、云同步桥接）
│           └── platform/                 # 鸿蒙系统能力与平台解析适配层
│               ├── LinkResolver.ets      # 统一解析路由（并发解析多链接、分流直链/视频/网盘）
│               ├── QuarkResolver.ets     # 夸克 / UC 网盘登录态解析、免转存直取与临时转存兜底
│               ├── BaiduResolver.ets     # 百度网盘解析模块（当前客户端已屏蔽，保留源码供后续评估）
│               ├── VideoResolver.ets     # 抖音/快手本地视频与图集解析
│               ├── DouyinWeb.ets         # 抖音隐藏 WebView XHR 钩子与 SSR/DOM 提取（AGPL-3.0）
│               ├── BilibiliResolver.ets  # B 站公开 Web 视频解析
│               ├── WeiboResolver.ets     # 微博视频与九宫格原图解析（AGPL-3.0）
│               ├── XhsResolver.ets       # 小红书短链、图文与视频解析（AGPL-3.0）
│               ├── GitHubResolver.ets    # GitHub Release 资产解析
│               ├── RangeEngine.ets       # 标准 HTTP Range 多分片并发流式引擎（RCP Keep-Alive 长连接）
│               ├── AgentEngine.ets       # 鸿蒙系统托管下载引擎（request.agent，作为单连接与降级兜底）
│               ├── RcpProbe.ets          # RCP 轻量 HEAD 状态探测
│               ├── LocalStorage.ets      # 系统下载目录（Download/FlowGet）持久授权、逐级建目录与沙箱降级
│               ├── TaskStore.ets         # RelationalStore（SQLite）任务表与下载历史表持久化
│               ├── AccountStore.ets      # 第三方平台 Cookie 沙箱存储与 AES-256-GCM 端到端加解密
│               ├── HuaweiAccount.ets     # 华为账号授权登录（Account Kit）与头像本地缓存
│               ├── CloudSync.ets         # 跨设备双向云同步客户端（自动 DoH 兜底）
│               ├── LiveProgress.ets      # 实况窗（LiveViewKit）与通知栏进度/完成横幅降级
│               ├── PasteboardWatcher.ets # 剪贴板链接识别与合规授权引导
│               └── UpdateChecker.ets     # 多源版本清单检查与 72 小时免打扰
├── cloud-sync/                           # 云同步后端（Cloudflare Workers + D1）
│   ├── schema.sql                        # D1 表结构（download_history、account_sync）
│   ├── worker.js                         # /health 与 /v1/sync 双向合并接口
│   └── wrangler.toml                     # Wrangler 部署与 D1 绑定配置
├── edge-functions/                       # 腾讯云 EdgeOne Pages 边缘代理函数
│   ├── health.js                         # 转发 /health 至 Cloudflare Worker
│   └── v1/sync.js                        # 转发 /v1/sync 至 Cloudflare Worker
├── docs/                                 # 官网静态页、版本清单与架构文档
│   ├── index.html                        # 官网与华为应用市场内测引导页
│   ├── version.json                      # 客户端在线版本检查清单
│   ├── ROADMAP.md                        # 路线图与验收标准
│   ├── REFERENCES.md                     # 参考项目与合规声明
│   └── DELIVERY.md                       # 本交付文档
├── tests/
│   └── run-core-tests.cjs                # core/ 与 providers/ 纯逻辑回归测试脚本
├── AGENTS.md                             # AI 协作开发约定
├── DESIGN_SYSTEM.md                      # 视觉与交互设计规范
├── PROJECT_STATE.md                      # 阶段状态与迭代档案
└── README.md                             # 项目说明
```

---

## 2. 原理结构与分层架构

FlowGet 采用 **“纯逻辑核心 + 鸿蒙系统能力适配 + 双引擎下载 + 边缘代理云同步”** 的五层解耦架构：

```mermaid
flowchart TD
    subgraph UI["UI 表现层 (ArkUI)"]
        Index["Index.ets\n首页 / 下载 / 文件与历史 / 账号 / 设置\nFIFO 弹窗队列 · 单文件实时进度条 · 左滑删除"]
        Design["Tokens.ets / LiquidButton.ets"]
    end

    subgraph SVC["服务编排层"]
        DS["DownloadService.ets\n独立批次 UUID · 并发调度 · 5s 滑窗测速 · 生命周期管理"]
    end

    subgraph CORE["纯领域核心层 (无平台依赖)"]
        Models["Models / PathPolicy / Recovery / Scheduler / ShareText / VideoPage"]
        Scan["Provider / CloudScan (BFS 递归目录树)"]
    end

    subgraph PLAT["鸿蒙平台能力层"]
        Resolver["LinkResolver\n夸克 / UC / 抖音 / 快手 / 微博 / 小红书 / B站 / GitHub / 直链"]
        Range["RangeEngine (RCP)\nHTTP Range 多分片 Keep-Alive 并发"]
        Agent["AgentEngine (request.agent)\n系统托管单连接 / 自动降级兜底"]
        Storage["LocalStorage (CoreFileKit)\nDownload/FlowGet 逐级建目录 / 沙箱降级"]
        DB["TaskStore (RDB SQLite)"]
        Acc["HuaweiAccount + AccountStore (AES-256-GCM)"]
        Sync["CloudSync (系统 DNS + AliDNS/DNSPod DoH)"]
        Sys["LiveProgress / PasteboardWatcher / UpdateChecker"]
    end

    subgraph CLOUD["云端服务层"]
        EO["腾讯云 EdgeOne Pages (海外节点)\nflowget.xn--6or.gay (Let's Encrypt HTTPS)"]
        CF["Cloudflare Workers + D1 SQLite\ndownload_history / account_sync"]
    end

    Index --> DS
    Index --> Resolver
    Index --> Acc
    Index --> Sys
    DS --> CORE
    DS --> Range
    DS --> Agent
    DS --> Storage
    DS --> DB
    DS --> Sync
    Resolver --> Scan
    Sync --> EO
    EO --> CF
```

---

## 3. 核心模块实现方法

### 3.1 链接识别与多平台本地解析
- **文案清洗与拆链（`ShareText.ets`）**：从中文分享文案中自动提取 HTTP(S) 链接与 4 位提取码，保留编码查询参数并过滤追踪埋点。
- **统一路由（`LinkResolver.ets`）**：按 `Provider.ets` 分类并发解析多个链接：
  - **夸克 / UC 网盘（`QuarkResolver.ets`）**：使用已登录的平台 Cookie，优先走免转存直取接口；超过免转存大小限制（如 >100 MB）时自动转存至个人盘唯一临时子目录，使用 Electron 桌面端 UA 取直链，下载完成后自动清理临时子目录。
  - **抖音 / 快手 / 微博 / 小红书 / B 站**：本地解析媒体直链与图集；抖音通过隐藏 1×1 透明 ArkWeb 注入 XHR 钩子捕获作品详情并兜底移动分享页。
  - **网盘递归目录保留（`CloudScan.ets`）**：BFS 递归遍历多级子目录，不套外部伪目录，按网盘原始相对路径（如 `资料/一年级/上册/文件.pdf`）生成 `TransferSpec`，同时做目录深度、循环引用与路径冲突保护。
  - **百度网盘**：当前版本已在客户端侧屏蔽入口并自动清理历史同步的 `baidu` Cookie，避免限速与旧任务异常。

### 3.2 双引擎下载与多线程分片加速
- **优先引擎：`RangeEngine.ets`（标准 HTTP Range 多分片并发）**
  - 当设置页线程数 > 1 时，先发 `Range: bytes=0-0` 探测服务端是否返回 `206 Partial Content` 且携带有效 `Content-Range` 总长度（≥ 512 KiB）。
  - 根据文件大小与用户选择的线程数动态切片（1～4 MiB），启动并发工作协程；**每个协程复用 1 条持久 Keep-Alive `rcp.Session` 长连接**，通过工作窃取队列并发拉取分片，按精确字节偏移量调用 `fs.write(fd, body, { offset, length })` 写入临时 `.part` 文件，内存占用严格受控。
  - 支持单分片最多 5 次退避重试、暂停中止、恢复续跑与任务取消清理。
- **兜底引擎：`AgentEngine.ets`（`request.agent` 系统托管）**
  - 当线程数为 1、文件 < 512 KiB、或目标服务端不支持 `206 Range` 时，自动无缝降级为鸿蒙系统托管下载，并附带各平台所需 `Referer` / `User-Agent` / `Cookie`。
- **平滑实时测速（`DownloadService.ets`）**
  - 采用 **5 秒滑动窗口平均算法**计算每个任务的实时速度，消除分片整块落盘带来的瞬时锯齿抖动；「下载」页取消总进度条，每个文件卡片独立展示实时线性进度条、百分比、已下载/总大小与当前速度，并支持原生左滑删除。

### 3.3 系统下载目录安全落盘
- **`LocalStorage.ets`**：通过 `DocumentPickerMode.DOWNLOAD` + `fileShare.persistPermission` 持久化获取 `Download/FlowGet` 读写权限；未授权时自动降级到应用沙箱目录。
- **逐级创建多级目录**：`ensureTargetParent()` 从已授权根目录开始逐层 `fs.mkdir(cur)`，避免鸿蒙 `fileShare` 目录下递归 `mkdir` 从 `/` 探测触发权限拒绝。
- **完整性校验与不覆盖**：下载完成后校验 `.part` 大小与预期一致，目标路径已存在时拒绝覆盖；跨文件系统复制后二次核验文件大小再删除临时分片。

### 3.4 跨设备自动实时云同步
- **身份与加密（`HuaweiAccount.ets` + `AccountStore.ets`）**：
  - 使用 `@kit.AccountKit` 华为账号登录获取稳定 `unionId` 作为多端主键；
  - 网盘 Cookie 在本机使用 `SHA256(unionId + salt)` 派生密钥经 **AES-256-GCM** 加密后才上传，服务端仅存储密文，无法还原明文 Cookie。
- **自动实时触发（`Index.ets`）**：应用启动、切回前台、文件下载完成、删除文件、平台账号登录/退出以及前台每 45 秒均自动静默双向合并同步（带防抖与并发锁），设置页保留「立即同步」兜底。
- **国内直连与 DoH 兜底（`CloudSync.ets` + EdgeOne + Cloudflare）**：
  - 链路：`App` → `https://flowget.xn--6or.gay`（腾讯云 EdgeOne 海外可用区 + Let's Encrypt 托管证书，免 ICP 备案）→ `Cloudflare Worker` → `Cloudflare D1`。
  - 当本机 Wi-Fi/运营商 DNS 无法解析域名（`2300006`）时，自动切换阿里 DoH（`https://223.5.5.5/dns-query`）和腾讯 DoH（`https://1.12.12.12/dns-query`）重试。

---

## 4. 完整运行流程

### 4.1 启动、解析、下载与云同步全链路

```mermaid
sequenceDiagram
    actor User as 用户
    participant UI as Index.ets (UI)
    participant LR as LinkResolver / CloudScan
    participant DS as DownloadService
    participant ENG as RangeEngine / AgentEngine
    participant FS as LocalStorage / TaskStore
    participant CLOUD as EdgeOne → Worker → D1

    Note over UI,CLOUD: 1. 应用启动与自动同步
    UI->>FS: 初始化本地账户、任务库、系统下载目录
    UI->>CLOUD: 已登录华为账号时静默双向同步历史与加密 Cookie
    UI->>CLOUD: 静默检查 /version.json（命中新版本入 FIFO 弹窗队列）

    Note over User,FS: 2. 粘贴分享链接与预检
    User->>UI: 粘贴链接/分享文案（自动提取提取码）并点击「解析并检查」
    UI->>LR: 并发解析链接，网盘按 BFS 递归扫描保留原目录树
    LR-->>UI: 返回 TransferSpec 列表（含相对路径与真实大小）
    UI->>DS: preview() 检查本地已存在/冲突/待下载项
    User->>UI: 按目录筛选或勾选文件，点击「开始下载」
    UI->>DS: enqueue() 生成独立 Batch UUID 并写入 SQLite

    Note over DS,FS: 3. 双引擎下载与实时进度
    DS->>ENG: 线程数>1 时先由 RangeEngine 探测 206 Range
    alt 支持 206 且 ≥512 KiB
        ENG->>ENG: 多协程 Keep-Alive 长连接并发拉取分片并按偏移写 .part
    else 不支持 Range 或单线程
        ENG->>ENG: 自动降级为 AgentEngine 系统托管下载
    end
    loop 每秒 tick()
        DS->>ENG: inspect() 获取已下载字节与状态
        DS->>DS: 5s 滑动窗口计算单文件实时速度
        UI-->>User: 刷新单文件实时进度条与速度（后台不触碰 busy，无闪烁）
    end
    ENG-->>DS: 下载完成
    DS->>FS: 核验大小 → 逐级建目录 → 落盘 Download/FlowGet → 清理临时分片与网盘临时目录
    DS->>CLOUD: 防抖触发自动实时云同步上传历史记录
```

---

## 5. 构建、部署与完整交付流程

### 5.1 客户端构建与签名交付（DevEco Studio）
1. **同步最新代码**：在本地仓库执行 `git pull origin main`。
2. **环境核对**：使用 DevEco Studio（HarmonyOS 6.0 / API 20 SDK），在 `File → Project Structure → Signing Configs` 配置正式签名证书（签名文件放于 `.sign/`，已由 `.gitignore` 排除，严禁提交）。
3. **编译与真机回归测试**：
   - 验证首页粘贴解析、提取码自动识别、网盘多级文件夹递归保留目录结构下载；
   - 验证「下载」页单文件实时进度条、5 秒平滑网速、左滑删除、按钮无闪烁；
   - 验证「设置」页分片并发线程数切换、华为账号登录、跨设备自动实时云同步（可在 Cloudflare D1 Console 核对入库行数）；
   - 验证更新检查弹窗与首次启动 QQ 群弹窗排队展示正常。
4. **打包发布**：通过 `Build → Build Hap(s)/APP(s) → Build APP(s)` 生成正式 `.app` 包，上传至华为 AppGallery Connect（AGC）邀请测试或正式发布。

### 5.2 云端服务维护与更新部署
- **Cloudflare Workers + D1（数据层）**：
  - 数据库：`flowget-sync-db`（表定义见 [cloud-sync/schema.sql](file:///c:/Users/Lenovo/DevEcoStudioProjects/FlowGet/cloud-sync/schema.sql)）。
  - 修改 [cloud-sync/worker.js](file:///c:/Users/Lenovo/DevEcoStudioProjects/FlowGet/cloud-sync/worker.js) 后，在 `cloud-sync/` 目录执行 `wrangler deploy` 更新。
- **腾讯云 EdgeOne Pages（国内直连代理与静态站）**：
  - 项目：`flowget`（海外可用区 `overseas`，绑定自定义域名 `https://flowget.xn--6or.gay`）。
  - 修改 `docs/` 或 `edge-functions/` 后，将 `docs/*` 与 `edge-functions/` 合并打包，通过 `edgeone makers deploy <bundleDir> -n flowget -a overseas --platform skill-unknown --json` 发布。
  - **证书续期**：`flowget.xn--6or.gay` 使用 Let's Encrypt 托管证书（90 天有效），到期前通过 HTTP-01 重新签发并上传至腾讯云 SSL 证书管理后在 EdgeOne 域名管理替换绑定。
- **手机开发者后台**：`https://flowget.xn--6or.gay/admin`。先在现有 Cloudflare 账号对 `flowget-sync-db` 执行 `control.sql`，为现有 Worker 配置至少 32 字符的 `FLOWGET_ADMIN_TOKEN` Secret，再部署 `cloud-sync/` 和包含 `docs/admin/`、`edge-functions/v1/control.js` 的 EdgeOne 静态站。密钥只在页面登录时输入，不写入仓库。后台初始不下发新版，也不暂停功能；已有安装包仍使用旧版静态配置，需包含新版客户端读取逻辑的安装包才能接收后台策略。发布时核对实际绑定的旧项目及账号，保留 `docs/version.json` 当前内容。

### 5.3 发版前必查清单
- [ ] **版本号复原**：[docs/version.json](file:///c:/Users/Lenovo/DevEcoStudioProjects/FlowGet/docs/version.json) 当前为测试弹窗值（`1001003`），发正式内测版前必须改为正式 `versionCode` / `versionName` / 更新日志，并重新部署 EdgeOne 与推送 GitHub。
- [ ] **敏感信息检查**：确认 `git status` 无 `.sign/`、`*.p12`、`*.key`、`*.pem`、`.env`、`.edgeone/`、`.wrangler/` 或真实 Cookie / 私人分享链接。
- [ ] **文档同步**：发版后同步更新 [PROJECT_STATE.md](file:///c:/Users/Lenovo/DevEcoStudioProjects/FlowGet/PROJECT_STATE.md) 中的最新版本号与真机测试结果。
