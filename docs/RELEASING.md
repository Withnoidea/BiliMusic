# Withnoidea/BiliMusic 发布与检查更新

## 更新源

- 仓库：https://github.com/Withnoidea/BiliMusic
- 正式发布页：https://github.com/Withnoidea/BiliMusic/releases
- OTA 清单：https://github.com/Withnoidea/BiliMusic/releases/latest/download/ota.json
- 无 OTA 时的回退检查：https://api.github.com/repos/Withnoidea/BiliMusic/releases/latest
- 运行时地址统一在 `src/config/project.ts`，打包发布配置在 `package.json` 的 `build.publish`，测试检查两者一致。

当前 fork 若没有正式 Release，检查更新会提示暂无发布。GitHub 网络错误、限流和清单损坏会明确报错；清单和发布检查各有 15 秒超时，可再次点击检查。不会连接原作者仓库寻找更新。

## 发布流程

1. 同步修改 `package.json` 与 `package-lock.json` 的版本，例如 `1.1.0`，运行 `npm test`、`npm run lint`、`npm run build`。
2. 本地 Windows：`npm run electron:build` 生成 `release/win-unpacked`、安装包、`latest.yml` 和 blockmap。`npm run build:ota` 生成 `release/ota/ota.json` 与 `renderer-<版本>.asar`。
3. 推荐在本 fork 启用 Actions，推送与 package 版本一致的 `v<版本>` tag（例如 `v1.0.4`）。`.github/workflows/build.yml` 构建多平台产物并发布到触发工作流的仓库。手动 workflow_dispatch 只构建，不发布 Release。
4. 若手动发布，把安装包、对应的 `latest*.yml`、blockmap、`ota.json` 和 `renderer-<版本>.asar` 全部上传到同一个正式 Release 的附件根目录。不要只上传源代码 zip 或把 OTA 附件藏在子目录中。
5. 发布为非 draft、非 prerelease，版本使用 `v主版本.次版本.修订号`。检查 `latest/download/ota.json`、`latest.yml` 和清单中安装包地址可访问。

若默认 macOS 构建机长时间排队，可在 Actions 的 Build Multi-Platform 中选择 Run workflow，在 `master` 上将 `macos_runner` 设为 `macos-15-intel`。手动构建仍生成三个平台的产物，不自动发布。补发已有标签时，先确认构建提交与标签的应用源码、依赖和打包配置一致，再按第 4 步合并产物。只上传 `latest*.yml` 更新清单，排除 `builder-debug.yml`。

## 客户端行为

- 检测到更高的外壳版本时优先升级整包，避免只热更界面而遗漏扫码、窗口等主进程修复。
- Windows/Linux 打包版通过 electron-updater 下载整包；未签名 macOS 及未打包运行时引导到本 fork 发布页手动下载。
- 外壳满足要求时才下发界面补丁，验证文件名和 SHA-512 后暂存，可立即重载或下次启动生效。补丁未回报启动成功则回滚。
- `minShellVersion` 默认当前 package 版本。只有确认旧外壳兼容时才通过 `OTA_MIN_SHELL` 降低，不应默认设置为 1.0.0。
- OTA 使用 `userData/ota/Withnoidea-BiliMusic` 独立目录；旧上游补丁不再加载，过期或低于内置版本的补丁也不加载。不删除歌单、下载或登录数据。
- 尚未提供 OTA 清单但存在较新正式 Release 时，引导手动下载。检查更新不等于自动为仓库创建 Release。

## 发布前验证

```powershell
npm test
npm run build
npm run electron:build
npm run build:ota
```

使用隔离数据目录运行 `scripts/smoke-electron.cjs --packaged` 验证实际 ASAR，包含删除后导航、缺失歌单、fork 更新提示、扫码 Cookie 重试、播放队列与桌面歌词。未签名包可能触发 Windows SmartScreen；不要把未进行的真实安装或手机扫码称作已验证。

### 正在运行旧版时：独立目录打包

不要强制终止用户播放器，也不要尝试覆写被占用的 `release/win-unpacked`。v1.1.0 的完整检查示例：

```powershell
npm test
npm run lint
npm run build
npx electron-builder --win nsis --x64 --publish never --config.directories.output=release/1.1.0
.\node_modules\electron\dist\electron.exe scripts/smoke-electron.cjs --packaged --release-dir=release/1.1.0 --allow-hotkey-conflict
.\node_modules\electron\dist\electron.exe scripts/smoke-local-music.cjs --packaged --release-dir=release/1.1.0
$env:OTA_MIN_SHELL='1.1.0'
node scripts/build-ota.mjs release/1.1.0
Compress-Archive -Path .\release\1.1.0\win-unpacked\* -DestinationPath .\release\1.1.0\BiliMusic-1.1.0-win-x64-portable.zip -CompressionLevel Optimal
node scripts/verify-release.cjs release/1.1.0
```

`--allow-hotkey-conflict` 仅适用于明确确认旧版占用媒体键的验收，报告必须保留跳过项；无占用时不要用它隐藏注册失败。若环境设置了 `ELECTRON_RUN_AS_NODE`，启动 GUI 测试前仅在测试子进程移除此变量。

整包检查与本地音乐检查报告必须同时匹配当前 ASAR 的 SHA-256，不能复用旧包截图或旧报告。后者涵盖时长、封面、本地／内嵌／在线回退歌词、断网后重试、手动匹配、搜索筛选、窄窗口和分批加载。截图需要等待动效稳定，并实际检查文字可见性。

本次新增主进程 IPC 和原生环境下使用的元数据依赖，因此 `minShellVersion` 必须为 `1.1.0`，不得把界面补丁下发给旧外壳。手工上传同名产物时应防止 tag CI 同时覆盖已验证的安装包和 `latest.yml`；发布后重新核对 GitHub 附件大小、摘要、tag 目标及 latest 更新入口。
