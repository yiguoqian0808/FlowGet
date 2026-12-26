# FlowGet 相册自动保存与清晰度设置交接（2026-12-25）

> 12 月 26 日后续复测以 PROJECT_STATE.md 顶部记录为准。06c53ad 已修复会话响应解析。真机原夸克失败任务已完整下载，去掉诊断的最终包已覆盖安装。下方“未安装”描述的是此轮复测之前的状态。

## 用户要求

1. 下载图片或视频后可自动保存到系统相册，设置页提供开关。
2. 相册保存成功后删除刚下载到 FlowGet 下载目录的副本；失败或权限不足时必须保留原文件。
3. 设置页提供清晰度下拉选项，默认最高；用户可选择其他档位。
4. 识别 WebP 等平台媒体格式，避免下载成功但在相册中找不到。
5. 不干扰用户正在进行的下载，不覆盖用户已有文件；兼容旧版任务与历史数据。

## 2026-12-26 背景、抖音选源、夸克故障和相册清理

- 以远端 c87f772 为基线。设置增加深色（原默认）、白色、跟随系统，持久化后同步系统栏。保留 1.5.1 / 1005002。
- 抖音增加网页多码率候选，与播放接口结果比较。实链跳转超时，尚未验证目标作品的高码率。最高按可访问候选的实测字节数选择，无法保证源站提供原片。
- 旧包真机记录显示 FG-2005 对应系统下载 0 字节 HTTP 协议错误，未取得具体 HTTP 状态。FG-2002 无详细原因。入队改为等待锁，夸克取链复用，限制并发，分片失败和系统下载失败分别处理。个人盘临时转存可能占用空间。
- 相册清理核对路径、inode、文件大小和时间。旧任务缺少完整身份时保留原件。保护多帧 WebP，保留原历史账号与时间。
- 首轮 ArkTS 结构类型错误已通过统一 DouyinStream 修复。最终 assembleHap 含签名成功，纯逻辑 46 项通过。仅读取旧包诊断，新包未安装、未发布，待真机回归。详情见 docs/HANDOFF_ALBUM_QUALITY_2026-12-25.md。

### 变更定位及复测清单

1. 50c7e8e 的 EntryAbility、Tokens、Index 负责外观。检查浅色状态栏对比度、深浅模式即时切换、重启保持、跟随系统时前台和后台切换。白色使用纯白底与卡片边线。
2. 4530798 的 DouyinWeb 和 VideoResolver 保留主地址存在时的多码率候选。分享页抢先返回视频时额外等待网页最多 4.5 秒，图片不额外等待。最多探测六个去重的网页候选，另探测原播放接口。竖屏按短边选档，同档按实测大小比较。用同作品、同账号测试最高与 720p，核实分辨率、码率、时长和文件可播放性。尚未验证平台实链，不能把请求的 ratio 当成实测分辨率。
3. 3b2074e 和 51ad81b 在 DownloadService、Scheduler、RangeEngine、AgentEngine、QuarkResolver 处理下载。前台确认入队等待锁释放并在锁内重新预检。每轮按最多两个并行夸克任务调度，每个最多两路分片。探测和系统下载共用一次取链，核对 Content-Range，旧分片写入者退出后才允许回退。零字节分片失败尝试单连接，已收到分片时保留失败状态，用户手动重试改用单连接。
4. 旧包系统下载器连续零字节失败，原因文本为 Http protocol error。系统任务明确失败、当前有登录态和分享会话、此前没有临时转存时，移除旧系统任务并改用个人盘取链一次。旧任务重试先恢复分享并核对身份，含提取码分享可能需要重新解析。测试单文件、大文件、多选、同名冲突、未登录、空间不足、退出重启、旧失败任务重试及临时目录清理。不得通过删除状态未知的任务来重试。
5. ca4b37b 的 LocalStorage、AlbumImporter、MediaFormat 和 DownloadService 加强相册来源核验。验证伪装扩展名、动画 WebP、权限拒绝、导入中换目录、同名替换、系统相册确认后清理。旧版只记录 inode 时无法安全自动清理。系统写入与任务数据库无法跨库原子提交，进程中断后仍需检查有无重复相册项。
6. 测试入口为 tests/run-core-tests.cjs，需设置 FLOWGET_TSC 指向 DevEco 内置 TypeScript 编译器。运行 assembleHap 还需配置 DEVECO_SDK_HOME。测试中的模拟网页覆盖主地址与多档共存，不代表真实平台或手机通过。

## 已核对的 HarmonyOS SDK 能力

- 本机 SDK 位于 `D:\yiguoqian\HongMeng\DevEco Studio\sdk`。`@kit.MediaLibraryKit` 导出 `photoAccessHelper`。
- `photoAccessHelper.getPhotoAccessHelper(context)`、`PhotoAccessHelper.createAsset()`、`MediaAssetChangeRequest.createAssetRequest()` / `addResource()` / `applyChanges()` 可写入系统相册；自动写入需要 `ohos.permission.WRITE_IMAGEVIDEO`。SDK 预览系统权限定义将它标为 `user_grant`、`system_basic`，实际安装包能否取得授权仍须真机及发布签名验证。
- `showAssetsCreationDialog()` 不需要长期写入权限，但每次可能显示用户确认，不能宣称“自动保存”。`SHORT_TERM_WRITE_IMAGEVIDEO` 只在确认后约 5 分钟免重复弹窗，不能满足永久自动模式。若长期权限不可用，应关闭自动模式并保留下载文件，或经用户选择使用系统确认弹窗。
- `MediaAssetChangeRequest.addResource()` 要求源文件为应用沙箱 URI。若完成文件已在授权的系统下载目录，需复制到应用沙箱临时导入目录，导入成功且确认后再删除原文件。也可在 `LocalStorage.finish()` 前从 `.part` 导入，但不能在 `tick()` 锁内执行长时操作；要处理恢复与幂等。
- `photoAccessHelper.getSupportedPhotoFormats(PhotoType)` 可查询设备支持的扩展名。WebP、AVIF、HEIF 等需先按文件签名识别；不受相册直接支持时尝试 Image Kit 解码并编码为 PNG，再导入。若转换不支持或失败，保留原件。GIF 动画不能静默转为单帧图片。
- SDK 的 `@kit.CoreFileKit` 支持 `fileIo.read(fd, ArrayBuffer)`、`copyFile`、`fileUri.getUriFromPath`；Image Kit 支持 `createImageSource()` 和 `ImagePacker.packToFile()`。

## 最初设计及验收边界（当前实现以上述进度为准）

1. 增加纯逻辑文件签名识别（JPEG、PNG、GIF、WebP、HEIF/AVIF、MP4/MOV、WebM 等），优先真实内容而非扩展名；未知格式继续留在 FlowGet 目录。用虚构字节样本做小型测试。
2. 设置新增“自动存入系统相册”（默认关）及视频清晰度下拉菜单（默认最高）。开启相册开关时请求 `WRITE_IMAGEVIDEO`；拒绝则维持关闭并说明，不能删除副本。清晰度仅对可选择多档的解析器生效。
3. 完成下载先保持原有 `finish()` 与持久化步骤，再在服务锁外异步导入相册。任务中持久化待导入状态供重启恢复；导入失败停止重试风暴，保留文件并允许手动重试。
4. 导入后核实系统调用成功及相册资源存在，再删当前任务的精确本地副本。避免“相册写入成功但状态未记载”崩溃窗口产生误删；允许少量重复副本，绝不丢数据。
5. 相册成功后的任务/历史 UI 要显示“已存相册”，从“已下载文件”本地列表移走，禁用会操作不存在副本的“另存/删除”。云端历史可保留状态字符串，但旧客户端应能安全显示。
6. 全量 ArkTS/Hvigor 构建及纯逻辑回归，真机验证授权、系统相册可见性、WebP、HEVC MP4、批量、断网/拒绝授权、应用重启和低存储。

## 不能误判的前提

- 清晰度选择无法提升源站未提供的画质。先前实测同一抖音作品，现有 `aweme/v1/play` 最高约 2.62 MB；用户给的小程序直链约 32.12 MB、1080×1920、HEVC、约 7.21 Mbps。该高码率直链是一次性签名地址，现有公开分享页未给出相同高码率候选，不能靠提高下载并发或保存相册获得它。
- 系统相册导入是否成功必须以 API 结果和资源可访问性为准；仅 `applyChanges()` 无异常仍需真机验证系统相册可见性。
- 文件扩展名可能与实际 MIME 不一致。WebP 保存为 JPEG/PNG 时若涉及动画、透明度或色彩空间，需明确转换限制；不要把下载链接中的 `mime_type` 参数当作最终文件格式证据。
