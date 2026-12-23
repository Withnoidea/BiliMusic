# BiliMusic iOS

## 2026-12-23 体验优化（Build 2）

本轮已将资料库概览、显式歌曲菜单与音源详情、封面 / 歌词切换、多选下载及歌单审核落实为原生 SwiftUI。歌单先匹配到本机草稿，核对后由用户确认提交；关闭和进入后台保存草稿，重新打开恢复。下载补充 HTTP / 文件长度核对。实现范围与验证记录见 [IMPLEMENTATION.md](IMPLEMENTATION.md)。

本轮没有加入云端曲库同步、系统文件导入、备份恢复或音频转码。下方旧功能清单与历史基线中的“边匹配边写入”和 Build 1 描述，以本轮记录为准。提交 `d98a465` 的 [CI run 51258555146](https://github.com/Withnoidea/BiliMusic/actions/runs/51258555146) 已全流程通过（189 项单测、9 项 UI 测试、Release、IPA 校验）；新包已下载到 `ios/.artifacts/ios-51258555146/` 并再次校验。未签名包仍需个人签名安装，真机功能待验收。

原生 Swift 6 + SwiftUI（iOS 17.0+、`@Observable`）的 B 站纯音频音乐播放器，无任何第三方依赖。界面与交互参考 Apple Music，业务规则（WBI 签名、音质选择、队列模式、歌词匹配与打分、下载状态机、错误文案）从桌面端 `src/`、`electron/` 移植。

> 当前交付形态：**未签名 Release IPA**（`BiliMusic-unsigned.ipa`，Bundle ID `com.example.bilimusic` 为未注册占位），不能直接安装或上传 TestFlight，需要用户自行用爱思助手「个人签名 / IPA 签名」安装。详见下方「交付与安装」。

## 目录结构

```
ios/
├── project.yml                  XcodeGen 工程定义（scheme: BiliMusic）
├── Config/App.xcconfig          Bundle ID、版本、iOS 17.0、Swift 6、Strict Concurrency
├── BiliMusic/
│   ├── App/                     入口、AppDelegate、AppServices、AppModel、RootView
│   ├── Core/
│   │   ├── Models/              Track / Playlist / LibraryState / AppSettings / 歌词与下载模型
│   │   ├── Networking/          WBISigner、BiliClient、DTO、TrackMapper、MusicFeedFilter、Formatters、BiliError
│   │   ├── Player/              AudioStreamSelector、QueueController、PlaybackEngine、MediaResourceLoader、PlaybackRetryPolicy、PlayerService、RemoteCommandBridge
│   │   ├── Auth/                AuthCookie、KeychainCookieStore、AuthService（扫码登录状态机）
│   │   ├── Import/              PlaylistImportModels、PlaylistImportParser、PlaylistMatchEngine、PlaylistImportService
│   │   ├── Diagnostics/         DiagnosticsLog（脱敏滚动日志）
│   │   ├── Lyrics/              LRCParser、LyricMatcher、LyricsService
│   │   ├── Downloads/           DownloadLogic、DownloadService（后台 URLSession）
│   │   └── Storage/             AppPaths、VersionedJSONFile、JSONStateStore
│   ├── DesignSystem/            Theme、ArtworkLoader、通用组件与 TrackRow
│   ├── Features/                Discover / Search / Library / NowPlaying / Lyrics / Settings / Auth / Import
│   └── Resources/               Info.plist、PrivacyInfo.xcprivacy、Assets.xcassets（AppIcon / AccentColor）
├── BiliMusicTests/              纯逻辑与 URLProtocol 桩单元测试（不访问真实网络）
├── BiliMusicUITests/            启动、Tab、搜索空态、资料库、新建歌单、歌单导入、发现推荐、扫码登录入口、诊断信息等冒烟测试
├── Scripts/
│   ├── install-xcodegen.sh      安装固定版本 XcodeGen（默认 2.49.1）
│   ├── ci-select-simulator.py   从 simctl JSON 选择最新可用 iPhone 模拟器（iOS 17+）
│   ├── package-unsigned-ipa.sh  打包 Payload/BiliMusic.app → BiliMusic-unsigned.ipa + .sha256 + BUILD_INFO.txt
│   └── verify_ipa.py            校验 IPA 结构、Info.plist、arm64 Mach-O、可执行权限与 sidecar 一致性
├── Tests/Tooling/               Python 单测：IPA 校验器、模拟器选择、配置与工作流一致性
├── AGENTS.md / REQUIREMENTS.md / PROMPTS.md   需求与开发规范参考文档
└── README.md
```

CI 工作流位于仓库根目录 `.github/workflows/ios-ci.yml`。

## 功能范围（P0）

- **发现**：默认「推荐」分段——并发拉取 B 站首页推荐流（`rcmd`）、新歌速递与综合热歌榜，过滤广告 / 非音乐分区 / 时长越界 / 教程合集等非音乐内容后合并去重，主源在前、其余两源交错补齐至 30 条；卡片展示真实 B 站标题、UP 主与 BV 号，「换一批」递增 `fresh_idx` 并排除已展示曲目（全部被排除时自动清空已看去重重算）。缓存 30 分钟内直接展示不发请求，超过 30 分钟先展示缓存再后台刷新，7 天后视为过期；同时保留综合热歌榜、新歌速递、音乐区排行（热门 / 原创 / 最新投稿）。缺时长时以 ≤4 并发调用视频详情补齐，不伪造时长（缺失显示 `--:--`）；接口失败时降级到本地缓存并标注缓存时间，全失败显示重试。
- **搜索**：搜歌曲（`tids=3` 音乐分区 + 综合排序 + 时长 1–5 分钟过滤）、搜视频、UP 主；300ms 防抖、分页每页 20、latest-request 语义取消旧请求、滚动加载去重；WBI 签名后**原样发送**签名 query 串；结果展示 UP 主、BV 号与播放量。
- **播放**：AVPlayer 纯音频流；在线音源通过 `AVAssetResourceLoaderDelegate`（`bilimusic-media://` 自定义 scheme + 带 `Referer`/UA 的 `URLSession` 代理转发）加载，不再使用私有键 `AVURLAssetHTTPHeaderFieldsKey`。`resolveAudioCandidates` 先用 `view` 取权威 `cid`，再按音质返回候选流列表；播放失败按「候选流（含 AAC 备用流）→ 重新解析一次 → 降级下一档候选音质 → 报错」重试，并设 20 秒加载超时与 12 秒卡顿检测。队列支持播放全部 / 下一首播放 / 加入队列 / 删除 / 拖动重排 / 清空；播放模式四态（顺序 / 列表循环 / 单曲循环 / 随机），随机顺序持久化并在增删曲目时保持当前曲目；长音频（>15 分钟）记录断点（≥3s 且 < 总长−10s，最多 200 条）。
- **账号**：扫码登录（设置页账号区与发现页登录入口）；二维码生成 / 轮询走 `passport.bilibili.com`，Cookie 仅保存在 Keychain 且只随 `api.bilibili.com` 请求发送；连续 3 次网络错误停止轮询，风控（-352 / 412）立即失败；手机已确认但保存或校验失败时保留「重试完成登录」而无需重新扫码；支持切换账号与退出登录。
- **歌单导入**：在资料库歌单分段或歌单详情中粘贴网易云音乐 / QQ 音乐歌单链接（或纯数字 ID，每行一条，最多 10 条），解析歌单后逐首匹配 B 站音乐视频（标题相似度 + 歌手 + 时长 + 播放量启发式打分），可暂停 / 取消 / 重试 / 行内改选候选 / 手动搜索 B 站；导入不自动播放，批量写入资料库，歌单卡片展示外部封面。
- **系统集成**：`UIBackgroundModes: audio`、`MPNowPlayingInfoCenter` 元数据（标题 / 歌手 / 专辑 / 时长 / 进度 / 封面）、`MPRemoteCommandCenter`（播放 / 暂停 / 切换 / 上一下一首 / 拖拽 seek）、音频中断暂停、拔耳机暂停；音频会话在开始播放前激活。
- **资料库**：最近播放（去重置顶，≤50）、我喜欢（记录 `likedAt` 与删除墓碑）、自建歌单（新建 / 改名 / 描述 / 删除 / 加曲去重 / 移除 / 拖动排序，删除写墓碑）、导入歌单（批量去重追加、替换匹配保留位置）、本地音乐搜索与按标题 / 歌手 / 专辑 / 添加时间排序。
- **歌词**：QQ 歌词（oiapi）优先，失败或为空回退 LRCLIB；标题清洗与候选打分移植桌面端规则（阈值 ≥120 且标题包含或 Dice ≥0.35，或引用标题 ≥0.6）；LRC 解析支持多时间标签、`[offset:ms]`、排序、同时间合并翻译、纯文本降级、`instrumental` 纯音乐；当前行高亮与自动滚动（手动拖动后暂停 3s）、点击行跳转、偏移 ±30s（0.5s 步进）持久化；手动搜索候选覆盖并持久化，可恢复自动匹配。
- **下载**：单曲 / 整批入队，全局 2 并发，`URLSessionConfiguration.background` 后台会话（identifier 由 Bundle ID 派生，懒创建）；状态机 `queued → resolving → downloading → completed | failed`；暂存目录 `.staging/` 落盘后原子移动到 `Downloads/` 再写索引；失败可重试，取消 / 删除清理文件；重启后按 `getAllTasks` 对账恢复，未完成任务标为失败并提示「上次下载已中断，点击重试」；离线优先播放本地文件。
- **设置**：账号（扫码登录 / 退出）、播放 / 下载音质（标准 / 高品质 / 无损）、主题（跟随系统 / 浅 / 深）、歌词显示开关 / 字号 / 对齐、自动续播开关、清除缓存、诊断信息（脱敏日志查看 / 复制 / 清空）、版本信息与隐私说明。
- **持久化**：全部为版本化 JSON（`schemaVersion`），写入流程为「同目录临时文件 → `synchronize` → `rename`」；损坏文件备份为 `.corrupt-<timestamp>` 并回退默认值。`Track` 的 `source / uploaderName / videoTitle` 为可选字段，兼容旧数据。

## 本地数据与隐私

`Application Support/BiliMusic/`：

| 文件 | 内容 |
| --- | --- |
| `library.v1.json` | 最近播放、我喜欢、歌单、墓碑 |
| `settings.v1.json` | 音质、主题、歌词选项、自动续播 |
| `player-state.v1.json` | 队列、当前曲目、进度、模式、随机顺序、断点 |
| `lyrics.v1.json` | 每曲歌词偏移与手动选择结果 |
| `download-jobs.v1.json` / `downloads.v1.json` | 下载任务与本地音乐索引 |
| `auth-profile.v1.json` | 当前登录账号的昵称、UID 与头像 URL（不含凭据） |
| `logs/diagnostics.log` | 脱敏滚动诊断日志（≤256KB，不记录 Cookie、签名参数或完整 URL） |
| `Downloads/`、`Downloads/.staging/` | 下载音频与下载暂存 |

`Caches/BiliMusic/discover-cache.v1.json` 保存榜单缓存（设置中「清除缓存」会清理它、封面内存缓存、歌词内存缓存与 `URLCache`，不影响下载和本地数据）。

- 登录 Cookie（`SESSDATA` / `bili_jct` / `DedeUserID` 等）仅保存在 Keychain（`kSecAttrAccessibleAfterFirstUnlock`），只随 `api.bilibili.com` 请求发送，不发送给音频 CDN、歌词源或网易云 / QQ 音乐；不接入统计 / 广告 SDK；不申请通知、位置、通讯录权限。
- `PrivacyInfo.xcprivacy`：不追踪、不收集数据；当前未使用任何需要声明理由的 API（因此 `NSPrivacyAccessedAPITypes` 为空，改用文件而非 `UserDefaults`）。若后续引入相关 API 必须同步声明。
- 不使用 `NSAllowsArbitraryLoads` 或任何 ATS 例外；图片与 CDN 地址统一规范为 `https://`。

## 工程与配置

- Bundle ID：`com.example.bilimusic`（未注册占位）
- Version `1.0.0` / Build `1`，最低 iOS 17.0，仅 iPhone 竖屏（`TARGETED_DEVICE_FAMILY = 1`）
- Swift 6.0，`SWIFT_STRICT_CONCURRENCY = complete`
- scheme：`BiliMusic`（构建 `BiliMusic`，测试 `BiliMusicTests` + `BiliMusicUITests`）
- 工程文件由 `ios/project.yml` 经 XcodeGen 生成，`ios/BiliMusic.xcodeproj/` 不提交

macOS 本地构建（需要 Xcode 16+、Python 3、XcodeGen）：

```bash
cd ios
bash Scripts/install-xcodegen.sh
xcodegen generate
xcodebuild test -project BiliMusic.xcodeproj -scheme BiliMusic \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -derivedDataPath .artifacts/DerivedData
xcodebuild build -project BiliMusic.xcodeproj -scheme BiliMusic -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath .artifacts/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
bash Scripts/package-unsigned-ipa.sh \
  .artifacts/DerivedData/Build/Products/Release-iphoneos/BiliMusic.app .artifacts/ipa
python3 Scripts/verify_ipa.py .artifacts/ipa/BiliMusic-unsigned.ipa
# 工具脚本单测（不依赖 macOS）
python3 -m unittest discover -s Tests/Tooling -p 'test_*.py' -v
```

## CI 流程

`.github/workflows/ios-ci.yml`（push 到 `codex/ios-mvp` / `master` 且改动 `ios/**`、PR、`workflow_dispatch`；`permissions: contents: read`；按 ref 并发取消旧运行；job 超时 60 分钟）：

1. 输出 runner 与工具链版本；若仓库变量 `IOS_XCODE_VERSION` 非空则切换到 `/Applications/Xcode_<版本>.app`，不存在直接失败。
2. `ios/Scripts/install-xcodegen.sh` 安装固定版本 XcodeGen（`XCODEGEN_VERSION`，默认 `2.49.1`）并 `xcodegen generate`。
3. 校验脚本语法、运行 `ios/Tests/Tooling` 全部 Python 单测、用 Ruby YAML 解析器检查 `project.yml` 与 workflow 语法。
4. 从 `xcrun simctl list devices available --json` 选择最新 iOS 17+ 可用 iPhone 模拟器，`xcodebuild test` 运行单元测试与 UI 测试（结果包 `.xcresult`）。
5. `xcodebuild build -configuration Release -sdk iphoneos -destination 'generic/platform=iOS'`，关闭签名（`CODE_SIGNING_ALLOWED=NO` 等）。
6. `package-unsigned-ipa.sh` 打包并用 `verify_ipa.py` 校验，上传 artifact `BiliMusic-unsigned-ipa`（IPA + `.sha256` + `BUILD_INFO.txt`，保留 14 天）。
7. 失败时上传 `ios/.artifacts/*.log` 与 `.xcresult`（`if: failure()`），不使用 `continue-on-error` 或 `|| true` 绕过失败。

runner 标签由仓库变量 `IOS_RUNNER` 控制，默认 `macos-15-intel`（x86_64 / Xcode 16.x / Swift 6；macOS arm64 runner 池近期容量紧张，15 分钟拿不到机器会被平台取消，Intel 池更稳定，仍可交叉编译 arm64 真机包并运行 x86_64 模拟器测试）；变量未设置或不可用会导致 job 失败并在日志中打印环境，不会静默回退到其他版本。

## 交付与安装

CI 成功后下载 artifact `BiliMusic-unsigned-ipa`，其中：

- `BiliMusic-unsigned.ipa`：未签名 Release 设备包（arm64，`Payload/BiliMusic.app`）
- `BiliMusic-unsigned.ipa.sha256`：`<sha256>  BiliMusic-unsigned.ipa`
- `BUILD_INFO.txt`：Bundle ID、版本 / 构建号、IPA 名称 / 大小 / SHA256、`SIGNED=no`、打包时间、Git commit / ref、run ID 与 Xcode 版本

**限制**：该 IPA 未签名，不能直接安装到 iPhone，也不能上传 TestFlight / App Store。需要用爱思助手等工具，使用用户自己的 Apple ID 进行「IPA 签名 / 个人签名」后安装；签名时会按个人账号调整 Bundle ID（`com.example.bilimusic` 未在 Apple 注册），个人签名通常 7 天后过期需要重签。升级覆盖安装时若签名所用 Bundle ID 未变，本地数据保留。

## 验证状态

| 检查项 | 状态 | 证据 |
| --- | --- | --- |
| 工具脚本 Python 单测（IPA 校验器、模拟器选择、配置一致性） | 本地通过（Windows，Python 3.13） | `python -m unittest discover -s ios/Tests/Tooling -v` |
| 脚本语法（`py_compile`、`bash -n`）、`project.yml` / workflow YAML 解析 | 本地通过（PyYAML） | 命令见提交说明 |
| Swift 编译、`BiliMusicTests`、`BiliMusicUITests` | 上一里程碑 CI 通过（105 项单测 + 5 项 UI 测试，`macos-15-intel`，Xcode 16.4，Swift 6）；本轮播放修复 / 扫码登录 / 歌单导入 / 推荐改动已提交，等待 `ios-ci.yml` 结果 | [run 51028364517](https://github.com/Withnoidea/BiliMusic/actions/runs/51028364517)（提交 `5c94600`） |
| Release 真机无签名编译与 `BiliMusic-unsigned.ipa` 产出 | 上一里程碑 CI 通过：arm64 未签名包 2,367,385 字节，`verify_ipa.py` 校验通过，SHA256 `7b9cb3da9d880352f699cec13f1e72805212631c9107cb8da8070f3510184bde`；本轮产物待新一轮 CI 生成 | 同上 run artifact `BiliMusic-unsigned-ipa` |
| 真机播放 / 锁屏 / 后台 / 中断 / 下载 / 歌词 / 持久化 / 扫码登录 / 歌单导入手动验收 | 未进行（无签名设备包，需用户签名安装后验收） | 见下方验收清单 |

真机验收清单（来自 `REQUIREMENTS.md` 第 10 节）：启动与首屏 · 播放/暂停/切歌/拖动 · 断网与恢复 · 后台音频与锁屏控制 · 来电/耳机中断 · 歌词同步与偏移 · 下载完成与失败重试 · 杀进程恢复 · 深色/浅色 · Dynamic Type XXXL · VoiceOver 主要路径 · 覆盖安装后本地数据保留；新增：点击播放/切歌不闪退、扫码登录与退出、网易云/QQ 歌单链接导入与匹配改选、发现页推荐「换一批」。

## 已知风险与限制

1. **播放与 CDN 请求头**：已移除私有键 `AVURLAssetHTTPHeaderFieldsKey`，改为 `AVAssetResourceLoaderDelegate` 自定义 scheme 代理（`bilimusic-media://`）由 `URLSession` 附加 `Referer` / UA 并支持 Range、重定向。若真机仍出现无法播放或卡顿，需通过设置页「诊断信息」回传日志，并评估降级为 `NWListener` 本地回环代理；FLAC / m4s（fMP4）在自定义 loader 下的兼容性仍需真机验证。
2. **无损 / FLAC**：按桌面端规则优先选择 `id=30251` 或 FLAC / ALAC 流，缺失时回退普通流并在界面标注「（音源未提供无损）」。iOS 17 的 AVPlayer 对 FLAC in MP4 支持因音源封装而异，若无法播放请切换「高品质」并在真机验收中记录。
3. **扫码登录**：二维码生成与轮询依赖 `passport.bilibili.com` 非公开网页接口，可能遇到 `-352` / `-412` 风控或接口变更；此时界面提示失败并可刷新重试。登录凭据存 Keychain，若用户更换 Apple ID 重签导致 Keychain 访问组变化，需要重新扫码登录。搜索等 WBI 接口匿名状态下仍可能遇到 `-352` 风控，界面会显示「请求过于频繁，请稍后再试」；播放链接来自匿名 `playurl`，部分稿件可能无音频流。
4. **后台下载**：依赖系统 `URLSession` 后台会话（identifier 由 `com.example.bilimusic` 派生为 `com.example.bilimusic.downloads` 并由 `Bundle.main.bundleIdentifier` 计算），被系统终止后重启通过 `getAllTasks` 对账，未完成任务标为失败并可手动重试；没有无限后台保活。
5. **第三方歌词源**：oiapi（QQ 歌词）与 LRCLIB 为公开第三方接口，可用性与速率不受控；失败时回退另一源，仍失败则显示搜索入口让用户手动选择。自动匹配依赖视频时长，视频含片头片尾时可能误判，可手动切换。
6. **歌单导入**：网易云 / QQ 音乐歌单接口为非官方公开接口，可能变更、限流或被反爬；解析失败会在导入页提示，可重试。匹配为启发式算法（标题 / 歌手 / 时长 / 播放量），可能误配或找不到，支持行内改选候选与手动搜索；不自动播放，导入过程可暂停 / 取消。
7. **B 站原生推荐**：首页推荐流 `rcmd` 为混合内容，通过分区 ID、关键词与时长规则过滤非音乐，规则为启发式，可能漏掉或误收少量视频；推荐为匿名接口，可能受风控影响，失败时回退新歌 / 综合榜并展示缓存。
8. **Bundle ID 占位**：`com.example.bilimusic` 未注册；个人签名时由爱思按用户账号处理。
9. **时区 / 语言**：界面文案固定简体中文；不随系统语言切换。
10. **.xprivacy 为空声明**：若后续使用 `UserDefaults`、文件时间戳或磁盘空间 API，需要同步补充 `NSPrivacyAccessedAPITypes`。

## 提交与验证约定

- 不提交 `ios/BiliMusic.xcodeproj/`、`ios/.artifacts/`、`*.ipa`、`*.xcresult`、日志或任何账号凭据。
- 修改 `ios/` 下配置时同步更新 `ios/Scripts/verify_ipa.py` 期望值与 `ios/Tests/Tooling/test_config_consistency.py`。
