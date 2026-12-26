# FlowGet · HarmonyOS 原生链接解析与高速下载管理器

当前工程版本：**`1.5.1 beta`**（`versionName: 1.5.1` / `versionCode: 1005002`）。采用 HarmonyOS 原生 ArkTS + ArkUI（HarmonyOS 6.0 / API 20），手机、平板、PC/2in1 统一工程，零广告公益项目。独立品牌，非云析（YunX）官方客户端，不包含跨设备任务协同。

## 华为官方内测与交流

- **华为应用市场官方邀测直链（点击加入内测直接安装）**：
  https://appgallery.huawei.com/link/invite-test-wap?taskId=19535aa56656406d27c940f3c1fbd87d&invitationCode=NqF6bJSxI8
- **官方内测引导页（GitHub Pages）**：https://yiguoqian0808.github.io/FlowGet/
- **官方交流 QQ 群**：`1140143559`（获取最新内测动态、版本更新与问题反馈）
- **作者联系**：QQ `2710920337` / 邮箱 `ygq8@outlook.com`

## 已实现功能（v1.1.1）

### 1. 智能链接分离与纯端侧本地解析
- 直接粘贴各平台分享文案（含中文说明、埋点、换行与提取码），本地自动提取 URL、分离提取码并保留重复下载项，不依赖第三方解析站或共享账号池。
- **社交图文与视频**：
  - **抖音**：无水印原画视频与高清图集，基于鸿蒙 ArkWeb 原生自洽环境，支持桌面/移动双端 SSR 与详情接口捕获、`aweme/v1/play` 多清晰度探测及匿名 `ttwid` 分享页兜底。
  - **快手**：视频与图集本地解析。
  - **小红书**：短链单跳展开保留 `xsec_token`，支持登录后图文原图与视频解析。
  - **微博**：视频与九宫格原图解析。
  - **哔哩哔哩**：公开/登录态 Web 视频解析。
  - **PeerTube / GitHub / 通用直链**：支持 GitHub Release/Raw 文件、Dropbox 单文件分享及多行 HTTP/HTTPS 直链批量导入。
- **网盘分享解析**：
  - **夸克网盘**：游客直取 + 登录态免转存及临时转存兜底。
  - **UC 网盘**：游客与登录态分享文件解析。
  - **百度网盘**：登录态目录递归遍历、临时转存取链与自动清理。

### 2. 官方网页登录与账号会话
- 内置「账号」页官方网页登录，支持 **夸克网盘、UC 网盘、百度网盘、抖音、小红书、哔哩哔哩** 自动捕获会话 Cookie，保存前弹窗核对确认，所有凭证仅保存在本地应用沙箱。

### 3. 下载调度与文件管理
- 基于 HarmonyOS Request Kit 系统托管下载，支持独立批次 UUID 管理、同名文件自动编号、冲突不覆盖、暂停/继续、失败重试与 ArkData RDB 持久化恢复。
- 支持 **1 ~ 512 并发线程数** 配置、实时单任务及全局下载速度监控。
- 支持持久化授权直存系统 **`Download/FlowGet`** 目录（未授权时自动降级至应用沙箱），支持应用内另存、删除文件以及「已下载文件 / 下载历史」双视图切换。

### 4. HarmonyOS 原生系统能力与沉浸暗夜 UI
- **剪贴板智能识别**：切回前台自动检测剪贴板中的分享链接并弹窗引导一键解析。
- **华为账号与历史同步**：接入 Account Kit 支持华为账号登录与下载历史同步。
- **实况窗与完成通知**：优先尝试 Live View Kit 实况窗单聚合进度（未获批权益或不支持设备自动降级为系统通知栏进度），下载完成支持横幅提醒、2 秒批量防刷屏合并及点击直达文件页。
- **暗夜沉浸光感**：全局暗夜模式，适配 HarmonyOS 6 沉浸光感描边与控制中心风格液态回弹按钮（`LiquidButton`），窄屏底部导航 / 宽屏侧边导航自适应。

## 后续规划与待完善项

- 自研 RCP 高速分片流式传输引擎与断点续传（当前以 Request Kit 系统托管为主）。
- B 站 DASH 音视频分轨合轨、AcFun HLS 流下载合并，以及迅雷 / 139 / 123 / 115 / 光鸭 / 蓝奏等更多网盘接入。
- 实况窗 AGC 权益正式获批后的实机卡片联调、完整文件哈希校验、跨设备云端历史同步（CloudDB）及 PC/2in1 键鼠精细化交互优化。

## 在 DevEco Studio 打开与构建

1. 克隆或下载仓库后，用 DevEco Studio（支持 HarmonyOS 6.0 / API 20 及以上 SDK）打开根目录。
2. `AppScope/app.json5` 当前包名为 `com.flowget.download`，如需使用你自己的 AGC 应用签名请替换为对应包名。
3. 在 `File > Project Structure > Signing Configs` 配置你自己的调试证书与 Profile（仓库不含任何私钥、证书、签名密码或个人 Cookie）。
4. 连接鸿蒙真机并点击 Run。如遇已安装不同签名类型包（错误码 `9568286`），请先卸载设备上的旧版本再运行。

## 批量输入格式

支持直接粘贴包含多个链接的中文分享文案，也支持每行 `URL<Tab>相对路径<Tab>预期字节数` 的 TSV 清单（以下为虚构占位地址）：

```text
https://example.test/a.zip	资料/a.zip	1024
https://example.test/b.jpg	资料/b.jpg
```

## 权限说明

- `ohos.permission.INTERNET`：网络解析与文件下载。
- `ohos.permission.FILE_ACCESS_PERSIST`（已获批 ACL）：持久化访问用户授权的系统下载目录 `Download/FlowGet`。
- `ohos.permission.READ_PASTEBOARD`（已获批 ACL）：前台自动识别剪贴板中的分享链接并弹窗引导。
- `ohos.permission.LINKTURBO`（已获批 ACL）：多网并发加速预留能力。
- 所有受限能力均具备降级方案，未获授权时不影响基础解析与沙箱下载。

## 许可证与免责声明

FlowGet 自有、具有合法授权权利的原创内容采用 [CC BY-NC-SA 4.0 国际许可协议](https://creativecommons.org/licenses/by-nc-sa/4.0/)（署名—非商业性使用—相同方式共享）。完整协议见 [LICENSE](LICENSE)。

此前已经依 AGPL-3.0 发布的版本及合法取得的授权不被撤销；部分参考并派生自上游 YunX（AGPL-3.0）的解析器源码（如 `DouyinWeb.ets`、`WeiboResolver.ets`、`XhsResolver.ets`、`BaiduResolver.ets`）继续遵循 AGPL-3.0-or-later，不以 CC 协议替代上游许可。参考来源见 [docs/REFERENCES.md](docs/REFERENCES.md)。

FlowGet 与参考项目、各网盘及内容平台无官方隶属关系。仅用于有合法访问与使用授权的个人/公开资源下载管理，遵守适用法律与平台服务限制；不提供公共解析服务、共享账号池，亦不用于绕过访问控制或付费权益。
