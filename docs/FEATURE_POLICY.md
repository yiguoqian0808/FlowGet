# 云端功能暂停

FlowGet 通过 `GET https://flowget.xn--6or.gay/feature-policy.json` 获取功能配置。接口只提供读取，运营人员通过现有网站发布流程更新 `docs/feature-policy.json`。客户端在启动、回到前台及持续前台使用时检查，前台定时检查间隔为 45 秒。

```json
{
  "revision": 2,
  "disabled": ["quark", "cloud-sync"]
}
```

- `download` 暂停新建下载与重试。
- `direct`、`quark`、`uc`、`douyin`、`kuaishou`、`bilibili`、`weibo`、`xhs`、`github-release`、`dropbox`、`peertube` 分别暂停对应来源的新解析、入队与重试。
- `cloud-sync` 暂停云同步。本机历史和账号功能仍可使用。
- `clipboard-auto` 暂停自动剪贴板检测。手动输入和粘贴仍可使用。

每次变更都要提高 revision。恢复功能时移除对应编号并发布更高的 revision。已经入队的下载保持原有行为。客户端拒绝旧配置，并在超时、HTTP 错误或无效配置时保留上次有效配置，显示「服务器繁忙，其他功能可继续使用」。没有缓存时所有开关默认开启。
