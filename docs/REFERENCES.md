# 参考项目与实现依据

- PC: tidain/YunX-Desktop，用户上传的 YunX-Desktop-main.zip。检查 `DownloadManager.kt` 中入队、共享 Semaphore、任务运行与结束机制，`DownloadPathPolicy.kt` 的路径规则，`QuarkResolveRepository.kt` 的分享会话、分页及取链职责。此次没有复制 Kotlin 实现、账号凭证、签名地址、上游品牌图标或用户文件。上游项目采用 AGPL-3.0；FlowGet 自有原创内容现采用 CC BY-NC-SA 4.0。该变更不改变上游许可或此前已授予的 AGPL 权利。若实际引入受 AGPL 约束的代码，必须遵守上游许可，不得直接改为非商业许可。
  https://github.com/tidain/YunX-Desktop
- Android: CYQawa/YunX，master 分支 README、Agent.md 和 `HttpRangePolicy.kt`、`DownloadPathPolicy.kt`。参考单文件任务、分片边界、续传数据、持久化及安全路径的设计。没有完整检出 Android 仓库，也没有移植安卓专用接口或私有网盘协议代码。
  https://github.com/CYQawa/YunX
  https://github.com/CYQawa/YunX/blob/master/Agent.md
  https://github.com/CYQawa/YunX/blob/master/app/src/main/kotlin/com/yunx/app/data/download/HttpRangePolicy.kt
- 原生接口文档（查阅用于编写适配层，尚未用 SDK 编译）：
  - Request Kit: https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-request/
  - RCP: https://developer.huawei.com/consumer/cn/doc/harmonyos-references/remote-communication-rcp/
  - RDB: https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-data-relationalstore-f/
  - 文件操作: https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-file-fs/
  - 保存文件: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/save-user-file/
- UI: 用户发送的两批设计规范，以极简纯色与信息密度优先，部分动效留到后续。示例使用“资料”，不引用私人文件名。

- 抖音/微博/小红书/百度网盘本地解析移植自用户提供的 YunX-master 源码（AGPL-3.0，commit ca44fc2），对应 `entry/src/main/ets/platform/DouyinWeb.ets`、`WeiboResolver.ets`、`XhsResolver.ets`、`BaiduResolver.ets`，这些派生文件保持 AGPL-3.0。
  https://github.com/CYQawa/YunX/tree/master/app/src/main/kotlin/com/yunx/app/data/network/video
