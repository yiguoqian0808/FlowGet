# 在线更新发布

FlowGet 通过现有 HTTPS 版本清单接收更新策略。用户点击更新后打开 downloadUrl，安装华为应用市场或测试分发提供的新版签名包。

新版客户端优先读取 https://flowget.xn--6or.gay/v1/control?config=version&public=1；后台未下发新版时该接口返回 404，再回退到 https://flowget.xn--6or.gay/version.json 及仓库镜像。旧客户端直接读取静态清单。本仓库的 docs/version.json 用于网站和镜像。发布前先确认目标安装包已可下载，并确保清单中的 versionCode 与实际安装包一致。当前后台版本配置为空，静态清单为已上架的 1.5.0（1005000），尚未正式推送的 1005001 不应写入任何线上清单。

- forceUpdate 为 true 时，将本次 versionCode 设为最低可用版本。
- forceUpdate 为 false 时，最新版为普通更新。保留上一次强更的 minSupportedVersionCode，低于它的客户端仍须更新。
- 例如 1005001 是强更，随后 1005002 是普通更新，第二份清单的 minSupportedVersionCode 仍为 1005001。

以当前已部署清单为基准更新 docs/version.json。以下命令预览新清单，加上 --force 即为强制更新。命令只输出 JSON，核对后再部署。

```sh
node tools/prepare-update.cjs --code 1005001 --name 1.5.1 --url https://example.test/update --notes "修复已知问题" --force
```

客户端在启动、回到前台及持续前台使用时检查。强更界面拦截低于已知最低版本的客户端，并在本机记住已收到的最低版本。网络不可用且从未收到强更策略时允许离线使用。最低版本在已经收到策略的客户端只会提高。发布修复版应使用更高版本号。旧客户端需先安装支持这套策略的版本，才能响应该配置。
