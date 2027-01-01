# FlowGet 项目恢复摘要

## 1.6.1（1006001）分享卡片兼容

- 旧包在模拟器 Share Kit 面板中仅匹配超链接，含同一链接的纯文本、通用文本均未显示。拆分超链接、文本、MIME 注册，并补齐 general.text。接收仍只解析显式 HTTP(S) 文本内容。
- 原模拟器覆盖安装因签名不一致失败（9568332），未卸载原应用。使用独立包名的验证副本与独立发送端复测，三种分享卡片均可见，已移除两个测试副本。未验证真机、特定第三方自建面板和实际下载。
- 69 项核心测试通过。签名 APP 已构建并核对包内注册，未重新上传或修改推送策略。若同号测试版本已占用，提交新构建需递增版本号。

## 进入前台清理通知

- 冷启动和从后台返回时调用 notificationManager.cancelAll() 清理 FlowGet 已发通知，不停止下载或长时任务，后续进度更新仍可发出新通知。签名构建和通知模拟测试通过（含清理失败后再次进入前台），模拟器未连接，未验证系统通知栏实际表现。

## 默认跟随系统外观

- 无外观偏好时默认跟随系统（2），显式深色（0）与白色（1）保留。模拟启动与系统切换测试、签名构建通过，模拟器覆盖安装并启动，未清数据做全新安装。

## 相册标题与网盘文件管理器

- 系统相册拒绝 displayName（401）时，下载本身可能已经完成。导入改用最多 64 个中英文、数字及安全分隔符作为标题，仅创建请求时遇到名称校验错误才回退系统命名，不重复提交。旧失败任务可点“重试存相册”。
- 夸克、UC 多文件或含目录分享按层浏览，分页读取并缓存当前目录，跨层勾选，父目录覆盖子项。确认后仅展开选中树，保留相对路径，调度时按文件身份即时取链。文件夹内媒体留在下载目录以免相册迁移破坏层级。单文件维持原流程，混合输入逐个选盘，手动操作最后统一预览。其他网盘未新增目录接口。
- 68 项核心测试和签名调试构建通过。模拟器用临时样例验证多层进入、返回、父项选择及长中文标题创建请求，未提交媒体写入。横屏压缩布局后重新构建并覆盖安装正常包，启动正常。未复测横屏最终布局、真实网盘取链和抖音原文件入相册。未发布市场版本。

## 下载列表顺序与另存操作

- 下载页对筛选副本倒序后分页，新任务在前。调度队列和文件页顺序不变。下载页与文件页共用蓝底白字的“另存”，相册重试移至失败提示旁。
- 360 vp 模拟器使用三条虚构任务验证顺序、另存和重试布局。移除样例后重新签名构建成功，65 项核心测试通过，含 52 条任务分页和筛选。未发布。

## 2026-12-31 交互光感

- 保留按钮与卡片底色，增加主操作和选中项的斜向渐变、按压时的 HDS 边缘光、卡片上缘高光与输入焦点阴影。中性按钮继续使用系统材质。未改布局和下载逻辑。
- API 26.0.1 模拟器检查深浅色、筛选按压及切换、启动弹窗和横屏键盘焦点。签名构建、64 项核心测试及公告、统计、实况窗测试通过。未连接真机，未发布。

## 2026-12-31 模拟器布局复测与修正

- HarmonyOS 7.0 API 26.0.1 平板镜像复现了材质着色失效、主按钮与选中项对比度不足、设置卡片标签缺失、下载统计越界、低高度横屏侧栏入口被裁切。主操作和卡片恢复实色，设置采用原生文字和开关，保留 HDS 导航、中性按钮及菜单材质。单独设置边框宽度和颜色以保留圆角。
- 360 × 800 vp 竖屏、800 × 360 vp 横屏和 1440 × 960 vp 宽屏检查，验证了浅深色、线程切换、下载筛选、设置标签、侧栏和日志弹窗。自动审批拦截模拟器输入测试链接，未截图验证解析结果列表。签名构建、64 项核心测试及公告、统计、实况窗测试通过。未连接真机，未发布。

## 2026-12-31 HDS 与 ArkUI 系统材质

- 宽屏侧栏接入 HdsSideMenu，竖屏沿用 HdsTabs。通知、相册和剪贴板设置采用 HdsListItemCard 与 SuffixSwitch，日志和联系入口使用 SuffixArrow。无相应能力时回退至 ArkUI。
- 按钮、线程选项、筛选、输入、搜索、菜单及卡片按能力启用 API 26 系统材质。移除自绘按钮触摸动画，文件选择改用 Checkbox。弹窗保留实色底板与 HDS 边缘光。
- 首轮构建发现 ArkTS 不支持构造参数声明字段，改为显式字段后签名构建通过。64 项核心测试及公告、统计、实况窗测试通过，含模拟权限拒绝后开关恢复与着色对比度测试。按要求未调试真机，未验证运行时画面。未发布。

## 2026-12-31 系统分享至 FlowGet

- EntryAbility 冷启动和再次唤起通过 Share Kit 获取分享文本及超链接。按接收顺序在前台消费，保留提取码和重复链接，单次最多 100 个链接。忽略文件 URI、标题和预览元数据。
- 复用平台暂停、授权、预检、入队和相册设置。系统分享默认将全部无冲突结果加入队列，授权成功后继续。手动粘贴和剪贴板弹窗仍走预览。未修改生产配置。
- 已签名构建，63 项核心测试通过，含模拟页面初始化、强制更新阻拦、连续分享及授权恢复。无连接设备，系统分享菜单展示、不同来源应用的实际数据格式及端到端下载仍待实测。

## 2026-12-31 B 站伴音与剪贴板解析

- 新建任务预览和入队时复制 audioUrl，避免重命名时丢失 DASH 伴音。列表快照隐藏音频地址。已生成的无声文件需重新下载。
- 剪贴板回填统一换行，忽略重复文本及提取码回调。解析前后按实际输入和提取码比对，输入变化时提示重新解析。模拟重复回调时旧版静默退出，新版显示预览，真实修改仍取消旧结果。
- 签名调试包构建成功，60 项核心测试通过。用 3 秒 H.264 和 AAC 分轨样片验证项目混流器，双轨均可解码，合并前后解码音频哈希一致。无连接设备，待真机验证外部复制、B 站实际下载和相册播放。线上 B 站开关保持暂停，未发布新包。

## 2026-12-27 竖屏悬浮导航、沉浸光感与弹窗底板

- 基线 59e6fa0，保持 1.6.0（1006000）与最低 API 20。浅深色分别使用局部顶部环境光，输入框聚焦和按钮触点有独立反馈。导航和按钮用原生焦点框，避免切换主题时把系统恢复的焦点显示成第二个选项。
- 按应用窗口宽高切换导航。竖屏采用华为 UIDesign Kit 的 HdsTabs、barFloatingStyle 和 BottomTabBarStyle，系统图标配文字，绿色选中。API 20–22 或 HDS 能力不足时使用 ArkUI 原生模糊圆角栏。滚动内容或分页控件预留底栏和手势区，横屏保留原导航。
- API 26 支持系统材质时，背景颜色和清晰度下拉菜单、中性按钮启用 uiMaterial。模拟器虽报告支持沉浸材质，但自定义弹窗仅用 systemMaterial 时出现底板透明、文字叠在下层的问题。10 个弹窗统一使用 dialogPanel 的实色主题底板，HDS 只照亮边缘。
- 已签名构建，59 项核心测试及公告、统计、实况窗测试通过。HarmonyOS 7.0（API 26.0.1）平板模拟器验证了横竖屏、窄窗、五个入口、设置页末尾、两种主题、跟随系统、Tab 与 Enter、触摸滑动取消和菜单。逐一检查了 10 处弹窗样式调用，实际打开了日志和联系作者弹窗，验证了日志弹窗在浅深色和旋转后的底板。旧版系统和真机的材质表现仍待实测。未发布应用。

## 2026-12-26 浅色模式并发线程选项与顶部光感

- 基线 c6b16b5，1.6.0（1006000）。白色模式的线程选项用浅蓝灰底和描边，选中用品牌蓝底白字，触控光波减弱并将点光照明限制到边缘。背景顶部淡蓝渐隐至白色，跟随系统浅色时同样生效。
- 保留原深色参数、十档线程值及下载调度。assembleHap 签名成功，58 项逻辑测试通过，静态文字对比度约 5.17:1（选中）、16.20:1（未选）。HDC 无设备，浅深切换、按压和窄屏布局仍需真机复核。未安装或发布。

## 2026-12-26 视频高码率选流修复（解决画质被压到 ~2MB 问题）

- **抖音**（`DouyinWeb.ets`、`VideoResolver.ets`、`RangeEngine.ets`、`AgentEngine.ets`）：
  - `probeDouyinPlay` 的 `PLAY_RATIOS` 首位新增 `default`（原视频档），在「最高清晰度（默认）」下并发探测 `default / 1080p / 720p / 540p / 360p` 并取实测字节最大的一路（实测 `ratio=default` 可返回未二次压缩的原画高码率流，而 `ratio=1080p` 为二压小体积流）；选择固定上限档位（如 `1080p/720p`）时仍严格遵循上限并向下降级；命中 `default` 时标注 `原画`。
  - `DOUYIN_READY_JS` 在桌面页仅拿到单路预览流时额外等待最多 `3.2s`；`DOUYIN_EXTRACT_JS` 为每个 `bit_rate` 档位保留最多 2 个镜像地址；`resolveDouyin` 复用共享 `rcp.Session` 并发探测最多 10 路流，对 `-web.douyinvod.com` 使用桌面 UA 并在 403/401 时切换 UA 重试，下载引擎同步对齐桌面 UA。
- **B 站原画（DASH 双轨无损混流）**（`Fmp4Muxer.ets`、`DashMuxer.ets`、`BiliQuality.ets`、`BilibiliResolver.ets`、`DownloadService.ets`、`Models.ets`）：
  - 新增纯 ArkTS 流式 ISO BMFF fMP4 混流器 `Fmp4Muxer.ets`（256 KiB 分块流式写出、无需 C++/NDK、零重编码、不整文件载入内存）及平台层 `DashMuxer.ets`。
  - `BilibiliResolver.ets` 并发请求 `fnval=4048&fourk=1&try_look=1`（DASH）与 `fnval=1&fourk=1&platform=html5&high_quality=1`（单文件），当 DASH 提供更高清晰度（如 `1080P / 1080P+ / 1080P 60帧 / 4K / HDR / 杜比视界 / 8K`）时优先选择 DASH 视频轨（同档优先 H.264/HEVC 兼容性）与最高码率伴音轨，视频主轨下载完成后自动拉取伴音并无损混流为标准 `.mp4`，并支持失败重试刷新 `audioUrl`。
- **小红书**（`XhsResolver.ets`）：由盲取 `group[0]` 改为汇总 `h265/h264/av1/h266` 全部流的宽高与字节大小/码率，按 `streamOrder` 选择最高清晰度或按偏好向下逐级降级，并回填真实 `size` 与 `qualityLabel`。
- **微博**（`WeiboResolver.ets`）：补全 `page_info.media_info.playback_list` 与 `mp4_1080p_mp4` 解析，`resolveWeiboFid` 按分辨率标签（4K/2K/1080P/720P/480P/360P）与 `streamOrder` 选流，不再盲取 `urls` 首个键。
- **快手原画**（`VideoPage.ets`、`VideoResolver.ets`）：同时采集 `photo.manifest`、`photo.manifestH265`（含 `backupUrl`）与 `photo.mainMvUrls` 全部候选，复用共享 `rcp.Session` 并发 `HEAD` / `Range:0-1` 探测真实字节大小并按 `streamOrder` 选出最大原画/偏好档位，标注 `原画` 或实际分辨率。
- **验证**：核心纯逻辑测试 **58 / 58 通过**（含 `Fmp4Muxer`、`pickBiliDashVideo/Audio` 与快手 `manifestH265` 回归）；本地 Hvigor Debug `assembleHap` 全量构建通过（12.3s，0 errors）；已通过 `hdc install -r` 覆盖安装并拉起至真机（`59GYD26318200361`）。待真机实测 B 站 DASH 1080P+/4K 混流后在系统相册与播放器中的音画同步播放，以及快手原画实测体积。

## 2026-12-26 授权提示与允许重复下载

- B 站普通 BV/av 长链、b23.tv 和 bili2233.cn 短链未授权时可选确认登录或游客解析。粘贴按钮、文本框粘贴和解析入口共用检查。平台明确要求登录时传递出错链接对应的账号类型，避免多链接中错选第一个平台。授权后输入未变则继续解析。抖音和小红书保留游客优先策略。
- 新建批次使用 planNewDownloads，保留每次提交，目标同名时自动追加编号，确认入队在锁内重新检查。预览按目标路径独立勾选，200 项一页。旧任务重试仍走 planRecovery。云盘分页仍过滤接口重复返回的同一条记录，独立文件与重复输入按多份处理。
- sourcePath 保留原分享路径用于重试校验，临时转存目录按任务 ID 清理，共享同一文件的任务不提前释放授权。重复下载会增加流量和占用的存储空间。
- 初次编译因异步闭包中的异常类型未被 ArkTS 接受而失败，已改为传递平台键并重建异常。最终 52 项逻辑测试通过，assembleHap 签名成功，未安装本次构建或发布。真机待测 B 站授权页、混合平台授权后继续、并行重复下载和云盘清理。

## 2026-12-26 夸克 FG-2005 真机复测

- 旧修订的直链和临时转存两次均被系统下载器报 Http protocol error，零字节。06c53ad 兼容 Set-Cookie 数组和制表符格式，临时响应只合并到请求内存中。
- 经授权覆盖安装诊断包，原失败任务走临时转存路径，探测 HTTP 206，分片下载完成，实际字节数等于预期。未做内容哈希比对。新会话和网络也可能影响结果，不能断定唯一原因。
- 提取函数时遗漏局部数组导致首次测试编译失败，补齐后 47 项通过，assembleHap 签名成功。已移除诊断输出，覆盖安装最终包后确认完成记录仍在。未重复下载同一文件，未复现 FG-2002，未测试其他分享、抖音高清或发布新版本。

## 2026-12-26 背景、抖音选源、夸克故障和相册清理

- 以远端 c87f772 为基线。设置增加深色（原默认）、白色、跟随系统，持久化后同步系统栏。保留 1.5.1 / 1005002。
- 抖音增加网页多码率候选，与播放接口结果比较。实链跳转超时，尚未验证目标作品的高码率。最高按可访问候选的实测字节数选择，无法保证源站提供原片。
- 旧包真机记录显示 FG-2005 对应系统下载 0 字节 HTTP 协议错误，未取得具体 HTTP 状态。FG-2002 无详细原因。入队改为等待锁，夸克取链复用，限制并发，分片失败和系统下载失败分别处理。个人盘临时转存可能占用空间。
- 相册清理核对路径、inode、文件大小和时间。旧任务缺少完整身份时保留原件。保护多帧 WebP，保留原历史账号与时间。
- 首轮 ArkTS 结构类型错误已通过统一 DouyinStream 修复。最终 assembleHap 含签名成功，纯逻辑 46 项通过。仅读取旧包诊断，新包未安装、未发布，待真机回归。详情见 docs/HANDOFF_ALBUM_QUALITY_2026-12-25.md。

## 2026-12-25 相册自动保存与视频清晰度设置

- 新增 `entry/src/main/ets/core/MediaFormat.ets`：按真实文件头魔数识别 JPEG、PNG、GIF（动图）、静态/动态 WebP（`ANIM`）、BMP、AVIF/AVIS、HEIC/MSF1、MP4、MOV、WebM，不信任扩展名或链接 `mime_type` 参数；非媒体或未知格式保持在下载目录。
- 新增 `entry/src/main/ets/platform/AlbumImporter.ets` 并在 `module.json5` / `string.json` 声明 `ohos.permission.WRITE_IMAGEVIDEO`：先查询设备 `getSupportedPhotoFormats`，不支持的静态图（如 WebP/AVIF）经 ImageKit 转为 PNG 再通过 `MediaAssetChangeRequest` 写入相册（动态 GIF/WebP 或不支持的视频保留原件）；非沙箱文件先拷贝至 `cacheDir/FlowGetAlbum` 校验后再导入。
- `LocalStorage.ets`、`Models.ets`、`DownloadService.ets`：下载完成先走原有 `finish()` 与持久化，记录文件 `inode` 与 `albumPending` 后在服务锁外异步导入相册；确认 `asset.uri` 成功后写历史 `status='album'` 并按 `inode + 大小` 精确删除下载目录副本；失败或拒绝权限时保留原文件，停止重试风暴并支持手动点击「存相册」重试。
- `VideoResolver.ets` 与 `Index.ets`：设置页新增「自动存入系统相册」开关（默认关闭，开启时请求权限，若系统未弹窗则兜底 `requestPermissionOnSetting`）及「视频清晰度」下拉选择（默认最高，可选 `highest/1080p/720p/540p/360p`，接入抖音 `probeDouyinPlay` 与 YouTube `selectYoutubeProgressive` 多档选择）；「已下载文件」列表自动排除已转存并清理副本的相册条目，下载页与历史页均标示「已存相册」并禁用已删副本的「另存/删除」。
- 交互与默认配置优化：
  - 首次解析到可存入相册的图片或视频且尚未开启相册保存时，先通过 FIFO 弹窗队列展示应用内说明弹窗（`albumPermModal`，持久化至 `flowget_onboarding.album_prompted` 仅提示一次），用户点击「授权并开启」后再拉起系统 `WRITE_IMAGEVIDEO` 权限请求。
  - `MediaFormat.pickQualityIndex` 统一多清晰度自动向下逐级降级逻辑（如选 `720P` 而视频仅有 `1080P/540P/360P` 时自动降级至 `540P`；若全部档位均高于上限则保底取最低可用档位），接入 `VideoResolver.ets` 与 `YouTubeResolver.ets`。
  - 首次安装默认分片并发线程数由 `3` 调整为 `8`（对齐设置页档位按钮组 `[1, 2, 4, 8, ...]`）。
  - 精简首页「新建下载」卡片，移除标题下方的平台与目录说明文字并微调上下间距。
- 验证：核心纯逻辑测试 42 项通过（含 `MediaFormat` 签名与清晰度降级回归），本地 Hvigor debug `assembleHap` 全量编译打包签名通过（14.9s，含既有警告）。尚未在真机验证 `WRITE_IMAGEVIDEO` 授权弹窗（AGC 已于 2026-12-25 审核通过）与相册可见性。

## 2026-12-23 授权引导、公告与历史用户修复

- 账号页只列出本机已有的授权会话，显示遮掩后的主域名；旧 Cookie 存储键和云同步格式不变。解析错误明确要求登录时弹出授权提示并进入官方网页，检测到完整 Cookie 后自动保存；首次授权且未登录华为账号时引导登录。夸克和 UC 的现有游客解析流程不做预先拦截。
- 新增按一个或多个内部版本号投放的公告，支持只弹一次或每次进入前台弹一次；确认后记录已读。公告默认空，旧版客户端忽略新配置。Cloudflare Worker 和 EdgeOne 后台已部署；只读核验公告列表为空，线上静态更新清单仍是 1.5.0 / 1005000。
- 历史用户统计改为 `analytics_users`、`account_sync`、`download_history` 三表账号并集。部署前生产库统计表 13 个账号、云同步两表并集 14 个，其中 3 个云账号未被统计表收录；部署后只读查询当前并集为 17。旧客户端同步产生的账号会进入累计，不会凭空归入某日新增；历史新增日期无法回算。
- YouTube 增加免登录公开视频链接解析，仅接受播放器页面直接给出的、可验证来源和长度的完整 MP4 单文件；需要登录、只提供分离音视频或服务器自适应流的内容会明确拒绝。一个公开样本只返回自适应流，未验证成功下载样本，不能宣称完整 YouTube 支持。
- 核心纯逻辑测试 40 项、`node tests/run-metrics-tests.mjs`、`node tests/run-announcement-tests.mjs`、后台 JS 语法检查通过；debug `assembleHap` 全量构建成功（有既有警告）。未真机验证授权页、弹窗和 YouTube 下载。生产公告未发布内容；未上传新版安装包。

归档时间：2026-12-10
仓库： https://github.com/yiguoqian0808/FlowGet
当前工作分支：main（此前提出 develop/feature/fix 分支方案，尚未实际启用）
归档前 HEAD：e3e14d353a875312c94fd8ac9857c1999e713ef3
当前工程版本：1.6.0 / versionCode 1006000
恢复时重新读取实际 HEAD，不将本摘要中的提交号当作永久最新值。

## 目标和用户要求
独立品牌 FlowGet，鸿蒙原生高性能下载管理器；核心价值是稳定、快速地下载有合法授权的网盘及普通 HTTP/HTTPS 文件。支持手机、平板、PC/2in1，不做跨设备协同。以原生系统能力为主，不照搬 Android UI 或实现。用户已提供两批 UI 设计要求，冲突由开发者选择更适合工具软件的方案，见 DESIGN_SYSTEM.md。用户负责 DevEco Studio 本地构建、签名和真机反馈，AI 修改仓库、用户 git pull。

## 工程现状
- ArkTS + ArkUI、Stage。暂定包名 com.flowget.download，实际 AGC 注册包名尚未在此档案中确认；暂定 HarmonyOS 6.0 API 20，须以用户本地 SDK 核对。
- entry/src/main/ets/：core（Models、PathPolicy、Recovery、Scheduler），providers（Provider、CloudScan），platform（AgentEngine、LocalStorage、TaskStore、RcpProbe），services（DownloadService），design（Tokens），entryability，pages（Index）。
- 当前源码写有直接下载、批量预检、独立批次、暂停继续重试、RDB 持久化、Request Kit 托管、沙箱存储、FilePicker 导出、窄屏/宽屏 UI。
- 网盘已有类型识别、CloudProvider 抽象、模拟分页扫描和去重；尚无真实登录、授权取链及直链刷新。RCP 仅 HEAD 探测与纯逻辑分片规划，不是高速传输引擎。
- 纯逻辑测试记录 18 项通过，见 tests/run-core-tests.cjs 和 docs/core-test-results.txt。测试包括 3825 唯一文件、3286 已有、539 缺失、额外 100 重复条目和万级模拟预检。不是实际设备下载测试。
- 当前无可确认的 ArkTS/Hvigor 全量编译、HAP 生成、签名或真机测试结果。首次开发环境未安装 SDK/Hvigor。所有平台 API 代码仍需本地验证。

## 技术思路和关键约束
- 下一阶段分层：common/core（纯逻辑、状态机、调度）、providers（平台授权适配）、services（业务和后台生命周期）、platform（鸿蒙文件/网络/数据库能力）、design/entry（UI）。现有目录先增量演进，不为拆模块而重写。
- RCP 作为自研高性能流式引擎候选，Request Kit 托管作为基础及后台方案；切换必须先停旧写入者、保存 checkpoint，不能两个引擎同时写同一目标。只有性能剖析证明必要才引入 C++。
- 按文件稳定 ID 保存身份，扫描时只列目录，不提前获取全部短期下载地址；执行前即时取链。过期、401/403、429 和网络失败分类处理，退避并尊重服务端限制。校验 206、Content-Range、文件长度和 ETag/Last-Modified；不允许把整份大文件读入内存。
- 独立 batch UUID；新补下载不能追加到旧批次。路径按完整相对路径比对，不能仅按文件名。遍历去重、目录循环保护；本地大小匹配只说明大小一致，不代表哈希一致。未知大小或大小不符必须提示，不能静默覆盖、生成重名副本或假完成。
- 并发自适应，限制全局/主机/文件；首版仅同时提交 3 个系统任务。此前手机 4 单文件/16 全局/3 文件、平板 8/32/4、PC 16/64/6 为待实测的设计假设，不是平台限制。UI 节流、分页或虚拟化，数据模型与 UI 生命周期分离。
- 权限：当前仅 INTERNET。统一 Core File Kit / FilePicker / 持久授权；不依赖 PC 专属下载、文档、桌面和用户文件权限。FILE_ACCESS_PERSIST、LINKTURBO、READ_PASTEBOARD 按实际能力与批准结果接入；实况窗面向用户主动下载任务，单聚合进度，按支持设备及权益降级。批准状态尚未核实。凭证计划使用 Asset Store/HUKS；不记录敏感链接。
- 许可证：原创内容 CC BY-NC-SA 4.0，既有 AGPL 授权及上游许可不撤销。源码公开不等于 OSI 开源。参考与免责声明见 README、LICENSE、docs/REFERENCES.md。

## 已知缺陷/待验证
- 页面轮询驱动调度，应用退出后待提交任务不能自动接续；系统任务和 RDB 存在崩溃窗口，需要孤儿任务恢复、取消和清理机制。
- 目标目录当前是应用沙箱，公共目录持久授权及真正本地补下载待实现。临时文件、最终文件、RDB 完成状态之间的一致性必须测试。
- 直接链接暂存 RDB，签名可能敏感；需要凭证加密和过期治理。重试目前是重新开始。
- 真实网盘及高速分片、实况窗、多网加速、完整深浅色及高级动效、PC 键鼠均未完成。大型真实压力测试尚未执行。
- 原参考项目暴露的缺陷必须防回归：同批多个根拆分、活动任务重复入队、错误大小生成副本、取消清理、进度不同步、退出过早、测试未注册、文档陈旧。禁止使用原私人日志及路径作公开测试数据。

## 下一步（优先级）
1. 用户本地 DevEco Studio 编译/签名/真机运行基础工程，获取实际错误并修复；先小文件测试。
2. 下载服务独立于 UI，建立持久调度、取消、重启一致性、孤儿任务恢复与失败清理。
3. RCP 流式分片引擎、可靠续传、真实范围响应验证、全局并发及退避。
4. 合规网盘适配：优先夸克，随后根据授权评估百度、迅雷、UC、123；登录、分页、即时授权取链与过期恢复。
5. 授权目录、补下载、系统能力及 UI 完善，真机和压力测试后再发布。
完整验收条件以 docs/ROADMAP.md 为基础。任何后续工作先验证真实状态，不重复生成已存在代码。

## 2026-12-22 数据监控

- 按北京时间记录已登录华为账号的每日活跃、每日新增与成功解析操作次数；同一 UnionID 跨设备按一个用户计，一次成功解析预览计一次，历史同步账号只计入累计基数。
- 已部署 Cloudflare D1 统计表、Worker `/v1/metrics` 和 EdgeOne 管理后台。生产核对：统计起点 2026-12-22，迁移时累计历史账号 7；未授权查询返回 401。静态版本清单仍为 1.5.0 / 1005000。
- `node tests/run-metrics-tests.mjs` 通过；ArkTS 无增量全量编译通过。尚未将包含统计上报的新版安装包发布或在真机验证。
- 当前上报接口仅接收客户端 UnionID，没有服务端华为身份验证，统计可被伪造，故后台标记近似统计。正式发布新版客户端前须更新华为隐私声明，建议文案见 `docs/METRICS_PRIVACY_UPDATE.md`。

## 2026-12-11 首次本地编译反馈
- DevEco Studio 已进入 CompileArkTS，尚未构建成功。日志统计 ERROR:3 WARN:52，实际提供两条 10605025（arkts-no-ctor-prop-decls）。
- 已修复 LocalStorage.ets、AgentEngine.ets 的构造函数参数属性：显式声明 context 字段并在构造函数赋值。检查现有 14 个 ArkTS 文件，未发现其他同类构造函数参数声明。源码修复提交：99bf763bc2090d8c9c6ffef65d81d201b6c30b13。
- 下一步拉取 main 并重新编译；未展示的第三条错误和 52 条警告仍需根据完整日志核查。未修改本地 SDK、签名或运行配置，未声称编译通过。

## 2026-12-11 第二轮开发：混合链接与平台解析
- 用户确认第一版已通过本地构建、签名与部署阶段；未提供完整功能回归结果。已报告权限审批通过，具体权限项及新调试 Profile 内 ACL 仍需核实。此轮暂不修改签名、SDK 或受限权限声明。
- 已新增 core/ShareText.ets：从中文分享文案、同一行多个地址及 Markdown 链接中提取 HTTP(S) URL，识别常见提取码，保留旧 TSV 批量格式及编码查询参数。原始未编码中文路径存在分界歧义，建议使用百分号编码 URL。
- 已新增 platform/LinkResolver.ets：Dropbox 单文件分享使用官方 dl=1 方式且 HEAD 确认附件；PeerTube 视频详情 API 检查公开/不公开列出、非直播及 downloadEnabled，选择可直接下载的完整视频文件。真实平台尚未联调，不支持 HLS/DASH 合并。
- 首页展示识别数量、解析与预检，编辑输入后使旧预览失效；队列保留 provider 身份。已识别夸克、百度、UC、迅雷等网盘及国内外常见视频平台页面，尚未完成这些平台的授权解析；不能将识别等同于下载成功。若批次任一链接解析失败，目前整个批次不入队。
- 追加 7 项纯逻辑回归用例（总计 25 项），未执行本轮测试，亦未使用 ArkTS 编译器验证新增网络 API。需拉取后重新编译。
- 官方参考：https://help.dropbox.com/share/force-download 、https://docs.joinpeertube.org/api-rest-reference/api/models/videodetails.html 。后续优先国内网盘和视频的正式授权接口、RCP 分片传输、持久目录授权及多网加速；不复制第三方私有密钥。

## 安卓参考解析架构核对
- 已实际读取 CYQawa/YunX master 的 ShareLinkParser、VideoLinkParser、VideoParsers、VideoParser、VideoParseRepository、QuarkResolveRepository、BaiduResolveRepository、QuarkApi 和 BilibiliParser、DouyinParser。安卓本地解析不等于必须申请独立开发者 API Key：有公开网页及 Web 接口、用户登录会话等路径。
- 独立编写 BilibiliResolver.ets，普通 BV/av 完整地址通过公开 Web 视频信息与播放接口取单文件，匿名请求低清，不处理会员/课程/番剧、短链、多 P、分轨或风控绕行。仅接收 bilivideo.com HTTPS 文件，AgentEngine 按该 provider 与目标域名添加正常 Referer。尚未真机编译与联调，不宣称已可下载所有 B 站视频。
- 夸克安卓实现含游客、登录免转存、转存三条路径；游客服务端有大小/登录限制，且 CDN 需要服务端会话。后续优先实现正常游客/用户登录会话、按目录列文件、用户确认后按文件即时取链。当前未移植游客取链、Cookie 保存或转存逻辑，不能下载夸克分享。
- 抖音上游注释记录纯 HTTP 分享页受 JS 验证阻挡。后续考虑正常 Web 登录/公开页面和允许下载的媒体，不移植风控规避与水印规避。无需用户提供第三方解析站 API Key。
- 源码参考路径：https://github.com/CYQawa/YunX/tree/master/app/src/main/kotlin/com/yunx/app/data/network/video 、https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/repository/QuarkResolveRepository.kt 。此轮按接口事实独立实现，不直接复制 AGPL 代码；若以后直接移植，需解决 FlowGet 当前许可证与上游 AGPL 兼容性。

## 抖音本地解析（2026-12-11，移植 YunX 安卓版）
- 根因：上一版写了 VideoResolver.resolveLocalVideo，但 LinkResolver 从未调用，抖音链接一律提示“未接入”并引导网页授权下载（即打开抖音网页）。已接入。
- 做法照搬安卓 DouyinParser 主路线：隐藏 1x1 透明 Web 组件（Index.ets douyinProbe）用桌面 UA 打开 www.douyin.com/{video|note}/{id}，javaScriptOnDocumentStart 注入 XHR 钩子截获页面自己的 aweme/v1/web/aweme/detail 响应，兜底 SSR #RENDER_DATA 和 DOM 作品图；取 play_addr，Range 0-1 探测大小；下载带 Referer www.douyin.com + 移动 UA。图集按多文件入队。onLoadIntercept 拦截非 HTTPS（唤起 App 的 scheme）。
- platform/DouyinWeb.ets 为 AGPL-3.0 派生文件（含上游版权头），不适用 CC BY-NC-SA。
- 抖音/快手本地解析（2026-12-11，对照用户上传的 YunX-master 源码）：
  - 已彻底移除首页的可见内置浏览器（“网页授权下载”按钮、`webPage`、`DownloadService` 中 `beginWeb/updateWeb/finishWeb/failWeb`），不再跳转或展示网页浏览器。
  - 抖音主路线照搬 `DouyinParser.kt` + `HeadlessWebView.kt`：隐藏 1×1 全透明不可点击组件在后台加载 `www.douyin.com/{video|note}/{id}`，注入 XHR 钩子读取详情并兜底 SSR/DOM，支持 `/playwm/`→`/play/` 与标题命名，支持视频和图集多文件入队；未包含 `navigator.platform` 伪装和实况动图合成。
  - 修复 `VideoResolver.ets` 中 `reply.effectiveUrl`（`URL | undefined` 转字符串）与快手移动端 UA / `/fw/long-video/`→`/fw/photo/` 跳转处理。
  - 抖音实测通过（真机图文分享链解析成功）。
  - 继续按 `YunX-master` 补齐：快手视频+图集（`VideoPage.ets` `kuaishouResult` + `VideoResolver.ets`）、微博视频/九宫格原图/转发回退（`WeiboResolver.ets`，AGPL-3.0）、小红书短链保留 `xsec_token` + `explore`/`discovery` 双路径及登录墙检测（`XhsResolver.ets`，AGPL-3.0）。
  - 未接入：AcFun（产出 m3u8/HLS 流，待后续接入分片合并）、Pixiv（需要登录 Cookie 账号体系）。
  - 账号 Cookie 沙箱存储（`AccountStore.ets`）与测试版 UI 优化（`Tokens.ets`、`Index.ets`）：按 `DESIGN_SYSTEM.md` 补齐语义状态色、首页便当格（宽屏 4 列 / 窄屏 2 列 + 最近下载卡片 + 结构化预检面板）、下载页 Progress Fill 进度底色与点击展开 Peek 详情抽屉、文件页扩展名徽标与总大小统计、顶部语义提示条。
  - 待后续完成：将已保存的账号 Cookie 接到夸克/UC/小红书/B 站登录态，并复刻百度网盘登录态解析。
  - 2026-12-12 新增能力（基于已获批 ACL 权限 `FILE_ACCESS_PERSIST`、`READ_PASTEBOARD`、`LINKTURBO`）：
    - 华为账号一键登录（`HuaweiAccount.ets`，`@kit.AccountKit`）与下载历史绑定/同步（同步文件 `Download/com.flowget.download/flowget-history-sync.json`；若需跨设备自动云端同步，需在 AGC 开通 CloudDB 并配置 `client_id`）。
    - 系统下载目录直存（`LocalStorage.ets`，`DocumentPickerMode.DOWNLOAD` + `fileShare.persistPermission/activatePermission`，未授权时降级到应用沙箱）。
    - 应用内删除已下载文件（同步移除磁盘文件与任务项，保留记录到 `history` 表）及「文件与历史」双视图切换。
    - 剪贴板自动检测（`PasteboardWatcher.ets`，`onPageShow` 检测链接并弹出引导下载弹窗）。
    - 第三方平台官方网页登录抓取 Cookie（`AccountStore.ets` + `Index.ets` `loginSheet`，通过 `WebCookieManager.fetchCookieSync` 自动采集夸克/UC/百度/小红书/B 站登录会话，并接入 `QuarkResolver`、`XhsResolver`、`BilibiliResolver`、`AgentEngine`）。
    - 实况窗与通知栏单聚合进度（`LiveProgress.ets` + `rawfile/live_capsule.png`、`live_node.png`）：优先尝试 `@kit.LiveViewKit` `liveViewManager`（锁屏进度卡片 `LAYOUT_TYPE_PROGRESS` + 状态栏胶囊 `CAPSULE_TYPE_TEXT`，遵守 12s/10% 频控），在未获批 AGC 实况窗权益或不支持设备上自动无缝降级为 `@kit.NotificationKit` `downloadTemplate` 系统下载进度通知，并在「账号」页提供状态展示与开关。
    - 百度网盘登录态解析（`BaiduResolver.ets`，AGPL-3.0）：使用「账号」页官方登录采集的 `BDUSS` 会话，支持提取码校验、目录递归遍历、下载前临时转存至 `/FlowGet临时转存` 并通过 `filemetas` 取链，`finally` 自动清理临时文件。
    - 夸克网盘登录态转存兜底（`QuarkResolver.ets`）：登录态免转存直取失败时自动回退至 `FlowGet临时转存` 唯一子目录转存、轮询取链并在下载完成后自动删除临时子目录。
    - 实时下载速度与「设置」选项卡（`Models.ets`、`DownloadService.ets`、`LiveProgress.ets`、`Index.ets`）：按任务计算实时平滑速度（`speedBps`）及全局总速度并在首页、下载总览、任务行与实况进度中展示；新增独立「设置」一级选项卡，集中提供下载线程数（1/2/4/8/16/32/64/128/256/512 持久化）、华为账号登录与下载历史同步、系统下载目录授权、实况窗与完成通知开关/测试/系统通知设置直达与关于信息。
    - 本地通知闭环与沉浸光感视觉（`LiveProgress.ets`、`EntryAbility.ets`、`Tokens.ets`、`Index.ets`）：完成通知切换至支持顶部横幅的 `SOCIAL_COMMUNICATION` 通道并显式注册 Slot，加入 2 秒批量完成合并防刷屏限流，点击完成通知经 `WantAgent` 直达「文件与历史」页；窗口开启 `setWindowLayoutFullScreen(true)` 与动态安全区避让，全局暗夜模式（`#101114`），并加入顶部漫射微光层、`backgroundBlurStyle` 玻璃导航栏与剪贴板弹层、高光描边及液态回弹按钮 `LiquidButton`。
  - 2026-12-13 抖音视频解析超时修复（对照 `YunX` `DouyinParser.kt` / `HeadlessWebView.kt` 与真机诊断 `hook=0 | rd=210240(app) | imgs=11`）：
    - 根因：`douyinProbe` 强制调用 `setCustomUserAgent(DOUYIN_UA_DESKTOP)` 固定 Windows Chrome 131 UA，与鸿蒙 ArkWeb 真实内核版本及 `Sec-CH-UA-Platform: OpenHarmony` 客户端提示冲突，导致抖音仅返回空壳 `#RENDER_DATA`（无 `app.videoDetail`）且 `detail` 接口返回空包（`hook=0`）；同时 `<video>` 在 `blob:` 流模式下跳过了 `<source>` 子节点遍历。
    - 修复：移除隐藏解析 Web 组件的自定义 Windows UA 覆盖以保持 ArkWeb 原生自洽指纹，补齐 `WebCookieManager` Cookie 开关、`mediaPlayGestureAccess(false)`、全尺寸透明布局与视频自动静音；`DouyinWeb.ets` 同时覆盖 PC 端（`#RENDER_DATA` / `SSR_RENDER_DATA` / `detail`）与移动 H5 端（`window._ROUTER_DATA` / `iteminfo` / `slidesinfo`）及 `<video>/<source>` 遍历；若桌面页停滞在空壳状态则自动切换 `m.douyin.com` 分享页，并在 `VideoResolver.ets` 补齐 `aweme/v1/play` 多清晰度探测与 `ttwid` + `iesdouyin` 分享页 HTTP 回退；「账号」页新增抖音可选官方登录入口（使用原生 UA），「联系作者」弹窗补充官方交流群。
  - 状态：上述 2026-12-13 修复已通过 Node V8 脚本语法与模拟提取校验，待用户在 DevEco Studio 重新编译与真机实测。
  - 2026-12-16 审核合规、华为云空间同步、网盘登录修复与新版本检查：
    - 审核合规与提速：`READ_PASTEBOARD` 改为仅用户主动点击或手动开启开关时申请；替换为 1024×1024 分层图标；补齐全部滚动容器 `EdgeEffect.Spring`；优化抖音/小红书/微博探测与多链接并发解析速度。
    - 华为账号与原生云空间同步：`HuaweiAccount.ets` 升级为 `createAuthorizationWithHuaweiIDRequest`（`profile` 作用域）+ 应用内确认框 + 沙箱头像缓存与昵称/脱敏 ID 展示；`TaskStore.ets` 接入鸿蒙原生 `relationalStore` `DISTRIBUTED_CLOUD` 端云同步（后台容器 `FG`、数据类型 `history`），合并旧版同步文件确保旧用户历史零丢失。
    - 网盘与登录修复：补齐夸克/UC `User-Agent`、修正服务端新 Cookie 覆盖优先级与 CDN 重定向；修复百度提取码 `randsk` 二次编码、`fsidlist` 整型数组、`share/init?surl=` 识别及 `dlink` 下载 `BAIDU_UA_NETDISK`；网页登录层开启 `multiWindowAccess(false)`、增加后退/刷新与 `saveCookieAsync`。
    - 新版本检查：新增 GitHub Pages 清单 `docs/version.json` 与 `UpdateChecker.ets`，启动自动静默检查及设置页「检查新版本」按钮；发现新版本时弹出提醒窗口，支持「立即更新」（通过 `openLink` / `viewData` 跳转下载页）、「三天内不提醒」（本地持久化 72 小时静默期）与「关闭」。
    - 状态：上述修改尚未在当前环境执行 `hvigor` 编译与真机实测，需用户在 DevEco Studio 拉取 `main` 后编译验证。
  - 2026-12-17 ~ 2026-12-18 云同步架构定型、交互与网盘体验完善、仓库安全清理：
    - 跨设备云同步定型：因华为 AGC Serverless 已于 2026-10-28 停止新应用接入、且不依赖华为云空间会员，改用 **Cloudflare Workers + D1**（`cloud-sync/worker.js`、`cloud-sync/schema.sql`，纯原生 `@kit.NetworkKit` + `@kit.AccountKit`，零第三方 ohpm 依赖）+ **腾讯云 EdgeOne Pages 海外可用区代理**（`edge-functions/v1/sync.js`、`edge-functions/health.js`，生产域名 `https://flowget.xn--6or.gay`（配 Let's Encrypt 托管 HTTPS 证书，免 ICP 备案且国内真机直连无 401 限制））；实测 `/health`、`/version.json` 与 `POST /v1/sync` 全链路返回 200 OK。
    - 账号与加密同步：`AccountStore.ets` 新增基于华为 `unionId` 派生密钥的 AES-256-GCM Cookie 端到端加密云同步，移除手动填写 Cookie 入口，网盘解析强制要求已登录平台 Cookie（抖音豁免）；`ShareText.ets` 与首页补充网盘提取码识别与手动输入框。
    - 弹窗队列与 UI 完善：`Index.ets` 引入 FIFO 弹窗队列避免叠层冲突；新增首次解析完成后剪贴板授权引导弹窗（含 `requestPermissionOnSetting` 兜底）、首次启动官方 QQ 群（`1140143559`）欢迎弹窗、多文件及网盘文件夹勾选/子目录筛选/搜索选择器，并修复窄屏及大字号文字折行截断。
    - 仓库安全清理：审计全部跟踪文件与 Git 历史未发现私钥、签名文件、Cookie、Token 或 `agconnect-services.json` 泄露；完善 `.gitignore` 覆盖证书、密钥、`.env*`、`.dev.vars`、`.wrangler/`、`.edgeone/` 等本地敏感状态，移除临时域名验证文件。
    - 待办提醒：`docs/version.json` 当前临时设为 `1001003`（`1.1.3 (测试弹窗)`）用于真机验证更新弹窗，正式发版前需改回正式版本号并重新部署 EdgeOne；2026-12-16 后的客户端改动仍需在 DevEco Studio 执行 `hvigor` 全量编译与真机回归测试。

### 2026-12-18 夸克分片测速
- RCP 分片按接收回调统计新增字节，保留 5 秒测速窗口。重试去重，缺失回调在整片写入后补计。持久化进度与完成判定仍使用原有落盘逻辑。系统单连接仍使用系统进度。
- 本地 Hvigor debug assembleHap 成功（有警告），核心测试 29 项通过，含双分片合计 500 KiB/s、停流归零和重试去重。
- 尚未用真实夸克文件做真机回归。若 SDK 不回报分片进度或响应长度不可用，读数仍可能跳变。网络、服务端限速及真实停顿需另行核实。

### 2026-12-18 前台已下载量刷新
- 首页和下载列表有运行任务时每 250 毫秒读取内存进度，页面隐藏或空闲时停止快刷。分片使用去重接收量，系统托管使用 progress 回调，缺少回调时依赖原进度轮询。持久化、实况窗与完成判定沿用原逻辑。暂停时显示已保存进度，可能小于接收量。
- Hvigor debug assembleHap 编译成功（有警告），核心测试 30 项通过，包括整片写入前多次更新及显示边界。未实测真机回调频率及列表渲染。

### 2026-12-18 更新日志与图标
- CHANGELOG.md 收录分片测速及前台进度刷新等改动。按实际代码描述本机加密，账号标识和固定字符串派生的密钥不足以证明服务端无法解密。未修改版本号及在线更新配置。
- docs/FlowGet-1024.png 按 layered_image 配置原尺寸合成，已回读确认 PNG 1024 × 1024 并检查缩略图。仅文档和导出资源变更，未重新构建应用。

- 更新日志另存为 CHANGELOG.txt，已检查 13 条内容及 Markdown 标记清除情况。原 Markdown 文件保留。

### 2026-12-18 版本调整
- 工程版本 1.5.0，versionCode 1005000，应用内五处统一读取安装包版本并追加 beta。在线更新清单仍为测试配置，待新版可下载后再更新。
- Hvigor debug assembleHap 成功（有警告），回读签名 HAP 的 module.json 确认版本名及版本代码。未进行真机 UI 验证。

### 2026-12-18 分片下载系统通知
- 仅改 LiveProgress 和模块声明。使用 KEEP_BACKGROUND_RUNNING（本机 SDK normal/system_grant）和 dataTransfer，在实况进度开启且有 RCP 分片下载时，通过系统返回的通知 ID 更新系统实况下载模板。拒绝或撤销时回退原通知。未改下载引擎、队列、测速、调度或系统托管任务配置。
- Hvigor debug assembleHap 通过，签名 HAP 声明已核对。30 项核心测试通过。模拟系统接口检查了 ID 复用、进度变化、暂停恢复、撤销、拒绝、结束和托管分流。未安装、未实测后台切换和锁屏，通知仍依赖原有 tick 及整片落盘，系统可限制长时任务。需用授权测试文件验证超过 10 分钟的后台通知。
- 隐私声明修订建议另存本机，未发布。现行纯本地表述与云同步不符。发布前需核实账号隔离、登录会话单独授权、云端删除、地域及保存期限，并补充后台通知说明。

### 2026-12-19 下载实况窗与刷新
- 按本机 Live View Kit SDK 修正能力名为 SystemCapability.LiveView.LiveViewService，下载使用 PROGRESS 场景。保留 API 20 兼容性，不依赖新版 subEvent。分片传输仍维护 dataTransfer 必需的系统通知，应用独立发布一个聚合实况窗，系统可能同时展示两者。两种通道都不可用时才发送普通进度通知。
- DownloadProgress 仅统计当前一轮活动任务，使用内存接收量显示进度，保存确认前最多 99%。大小未知时隐藏实况窗进度条。实况窗采用 12 秒或变化 10 个百分点的刷新策略，系统通知变化时最快每秒更新，分片系统通知 30 秒保活。通知异步串行发布，合并积压进度和 2 秒内的完成横幅。未调整下载引擎、调度、续传、持久化和页面定时器。
- 重试结束实况窗时曾出现 ArkTS 10605087，显式指定异常类型后 Hvigor debug assembleHap 成功。34 项核心测试和 5 组模拟 Kit 测试通过。可用 FLOWGET_TSC 指向 TypeScript 的 bin/tsc 后分别运行 node tests/run-core-tests.cjs 和 node tests/run-live-progress-tests.cjs。
- HDC 无连接设备。待验证应用进度场景权益、不同设备上双通道实际展示、锁屏点击和超过 10 分钟的后台运行。实际刷新仍受原有任务轮询、设备调度和系统限流影响。

### 2026-12-19 真机有下载通知但无胶囊
- 用户确认已开通测试权益。系统传输通知不证明应用实况窗创建成功。HDC 真机离线，无法确认真机系统开关、实况窗授权结果或最后显示状态。模拟器安装时间不能用于判断真机版本。
- 已知大小时改用 ProgressCapsule，API 26.0.0 以上同时标注 DOWNLOAD 子场景，仍以 PROGRESS 申请。401 或胶囊部分失败（4）时尝试简版文字胶囊。系统拒绝权益（1003500005）时本轮不重复尝试。设置增加「检查实况窗」读取系统开关和当前活动胶囊，同一应用进程保留最近提交结果。FlowGetLive 日志仅记录阶段和结果。未更改下载流程。
- 首次构建有 subEvent API 兼容警告，增加分层版本判断后该警告消失。调试 HAP 构建成功，34 项核心测试与 8 组模拟测试通过。待在真机真实下载时检查系统返回码、切回桌面的胶囊状态和测试授权范围。

### 2026-12-19 本地错误日志与前台提醒
- ErrorJournal 与 AppLog 记录最近 100 条错误，按错误类型及编号合并相隔不到 60 秒的重复事件。错误码优先取系统编号、HTTP 状态或明确标注的编号，其余使用 FG- 模块编号。只在应用私有 Preferences 中保存错误类别、编号、记录时间、次数和已读状态。系统日志仅输出固定标题与编号，不保存原始异常、堆栈、文件名、网址或账号凭证，不接入云同步。
- 下载、实况窗、通知、解析、账号、同步及文件等业务错误接入现有弹窗队列。前台显示，后台暂存，回到前台补报。设置可查看、复制编号及二次确认清空应用内日志。监听未处理的 Promise 异常，使用 HiAppEvent 接收系统崩溃和冻结事件，提示时间取决于系统回报，不能保证在进程退出前弹窗。未修改下载引擎和调度。
- Hvigor debug assembleHap 通过，37 项核心测试、9 组日志及通知模拟测试通过。HDC 当前无在线设备，待核对真机弹窗排队、横竖屏、系统事件上报和实际持久化。

### 真机三类错误回查
- 真机持久化日志记录 FG-2005、FG-2001 和 1003500005。关联任务确认 FG-2005 来自升级后旧 RCP 会话失效。冷启动断开明确失效的自有分片任务 ID，保留状态不明的任务。用户发起重试时重新确认原分享文件身份、目标路径及已知大小。需要提取码的分享可重新解析后入队。
- FG-2001 合并了 18 次，原日志未保留具体失败阶段。预览改为只读，入队仍重新校验。绑定当前输入及提取码，拒绝过期结果和非前台触发，预检错误独立编号。夸克明确返回的错误码随提示保留。
- 1003500005 由系统返回。进程内不再重复尝试被拒的实况窗权益，可重新开启开关重试，系统通知持续降级。实际胶囊仍依赖华为测试权益命中。
- 签名调试 HAP 和发布 APP 均构建通过。已解包核对发布包包含错误日志与实况窗代码。38 项核心测试及 9 组通知和日志模拟测试通过。修复版本待真机复测。

### 暂停应用实况窗
- 默认关闭应用自建实况窗及胶囊，隐藏检查入口。保留分片下载的系统传输通知、普通进度通知和完成提醒。待按华为调测设备流程验证后可恢复功能开关。
- 签名 APP 构建成功，38 项核心测试和 10 组模拟测试通过。模拟验证默认关闭时不调用 Live View Kit，分片与托管下载通知继续发布。未覆盖安装真机。

### 在线更新与最低可用版本
- 版本清单增加 forceUpdate 和 minSupportedVersionCode。客户端记住已收到的最低可用版本，继续拦截低于该版本的客户端。普通更新可暂缓。强更通过独立页面阻止进入应用，打开官方更新页后等待安装新版。首次无法取得策略且无历史强更记录时允许离线使用。
- 发布方法见 docs/UPDATE_POLICY.md。准备清单的命令会沿用上一份清单的最低可用版本。当前默认清单保持普通更新，未发布线上策略。
- 签名 APP 构建成功，有既有 SDK 异常处理警告。40 项核心测试和 10 组模拟测试通过。未在真机覆盖安装，待验证强更页与应用市场跳转。

### 正式版候选包
- 正式候选包显示 1.5.0，内部版本号 1005001。签名 APP 构建成功，解包确认包名、版本号和非调试构建。
- AGC 已有 1.5.0（1005000）正式版等待审核，设置为审核通过立即上架。保留现有审核状态。正式下载地址可用后再发布线上清单，并以实际分发包版本号为准。未上传候选包或修改线上清单。

### 云端暂停功能
- 加入只读 feature-policy.json，使用 revision 控制发布先后。可暂停指定下载来源、新建下载与重试、云同步或自动读取剪贴板。已入队任务继续处理。
- 配置请求失败时提示服务器繁忙，保留最近的有效配置，其他功能可继续使用。默认禁用列表为空。发布方法见 docs/FEATURE_POLICY.md。
- 签名 APP 构建成功，40 项核心测试与 11 组模拟测试通过，其中覆盖断网、只禁用指定功能、旧配置及解除禁用。未上传 AGC、未部署线上配置、未覆盖安装真机。

### 2026-12-20 手机开发者后台（待上线）
- 新增 `/admin` 手机页面、EdgeOne `/v1/control` 代理及 Cloudflare Worker 控制接口。后台可暂停或恢复功能、下发普通或强制更新；普通更新继续保留已下发的最低可用版本。配置保存在独立的 D1 `release_control` 表；初始状态不下发新版，也不暂停功能。
- 客户端优先读取控制接口，旧版静态配置仍作为兼容来源。旧安装包不会读取新接口，需要后续发布包含此逻辑的客户端。
- 本地 JavaScript 语法检查通过。未部署：EdgeOne Makers CLI 授权未完成；现有 Cloudflare CLI 登录账号对生产 Worker/D1 返回 10000 权限错误。线上 `/admin` 当前为 404。待恢复正确账号权限后执行 D1 迁移、设置 Worker Secret、部署两端并核对线上响应。未修改线上版本清单或现有同步数据。

### 2026-12-20 启动版本检查与配置缺失提示
- 线上实测 `/version.json` 返回 200，控制接口的功能和版本配置返回 404，`/feature-policy.json` 也返回 404。启动时的“正在检查版本”来自客户端等待联网的启动页；“服务器繁忙”来自未部署的可选功能配置被当成服务故障。
- 移除启动版本等待页，普通启动完成初始化后静默检查；本机已有的强制更新要求仍立即显示拦截页。自动检查期间不改变设置页手动检查按钮的加载状态。两个功能配置地址均为 404 时保留本机策略并继续使用；真实连接错误及非 404 服务错误仍显示繁忙提示。
- debug assembleHap 构建成功；未安装真机，也未部署网站。已安装的旧包仍需后续更新才能获得此修复。

### 2026-12-21 云端部署与旧版兼容
- Cloudflare 生产 `flowget-sync-db` 新增独立 `release_control` 表；现有 `download_history`、`account_sync` 表保留。`flowget-cloud-sync` Worker 已部署控制接口并配置管理 Secret，未下发版本策略或功能禁用。管理密钥仅保存于本机用户文档目录，不入库。
- 复用 EdgeOne 现有 `flowget` 项目部署 `docs/` 静态站和代理函数。实测自定义域名 `/admin`、`/health`、`/version.json`、`/feature-policy.json`、公开功能配置均返回 200；公开版本配置返回 404（尚未下发）；后台授权读取成功，未授权返回 401。
- 用户确认已上架的最高版本是 1.5.0（1005000）。静态清单已改为该版本、非强制、最低版本 0，因此 1005000 与尚未正式推送的 1005001 均不收到更新提示。旧版继续使用静态清单与功能配置；新版优先访问控制接口。静态清单暂沿用原有华为邀请测试下载地址，待取得正式版下载链接再替换。GitHub main 已正常推送，Raw 地址确认版本清单为 1005000；GitHub Pages 与 CDN 传播尚未单独核实。
- 本次只部署云端；启动静默检查及 404 处理的客户端修复仍需后续安装包分发和真机复测。
