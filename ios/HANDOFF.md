# BiliMusic iOS 功能交接文档

> **后续进展（2026-12-23）：本页以下为原交接快照。** 已实现原生体验优化并解决下述 CI 阻塞；应用提交 `d98a465`，run `51258555146` 全绿（189 项单测 + 9 项 UI 测试），已生成并在本地校验 `1.0.0 (2)` 未签名 IPA。交付路径 `ios/.artifacts/ios-51258555146/BiliMusic-unsigned.ipa`。大小、SHA256、变更范围及未验证项见 [IMPLEMENTATION.md](IMPLEMENTATION.md)。导入现为先暂存审核、再确认提交，和本文旧版边匹配边写入的描述不同。真机验收仍待进行。

更新日期：2026-12-23
分支：`codex/ios-mvp`
当前 HEAD：`920b6d1`（已推送 `git@github.com:Withnoidea/BiliMusic.git`）

## 1. 本次任务目标

修复真机“点击播放/切歌闪退”“无法播放音乐”，并补齐：

- 设置页与发现页的 B 站扫码登录
- 网易云 / QQ 音乐歌单链接导入并按标题匹配到 B 站歌曲
- B 站原生推荐（首页推荐流 + 音乐中心），过滤非音乐内容，卡片展示真实 B 站标题、UP 主与 BV 号

## 2. 已完成的功能与代码

以下代码均已提交到 `codex/ios-mvp`，只改动了 `ios/` 目录。

### 2.1 播放稳定性与诊断

- `ios/BiliMusic/Core/Player/MediaResourceLoader.swift`
  - 使用 `bilimusic-media://stream/<id>/audio.<ext>` 代理受保护的 CDN 音频，通过 `AVAssetResourceLoaderDelegate` 注入 Referer / User-Agent 并转发 Range 请求，不再使用私有键 `AVURLAssetHTTPHeaderFieldsKey`。
  - 主机白名单、HTTP→HTTPS 升级、重定向跳数与主机校验、Content-Range 解析、Content-Type UTI 回退（忽略动态 UTI）。
- `ios/BiliMusic/Core/Player/PlaybackEngine.swift`
  - 播放代际校验，切换/停止时释放 `MediaResourceLoader`，避免旧回调影响新资源。
- `ios/BiliMusic/Core/Player/PlaybackRetryPolicy.swift`、`PlayerService.swift`
  - 候选地址降级、重新解析音频地址、20 秒加载超时、12 秒卡顿检测。
- `ios/BiliMusic/Core/Downloads/DownloadService.swift`
  - 后台 `URLSession` identifier 由 Bundle ID 派生，懒创建会话；启动时通过 `getAllTasks`（回调转 continuation）对账持久化任务。
- `ios/BiliMusic/Core/Diagnostics/DiagnosticsLog.swift`、`ios/BiliMusic/Features/Settings/DiagnosticsView.swift`
  - 脱敏诊断日志（去掉 query / Cookie），设置页可查看、复制、清空。

### 2.2 扫码登录

- `ios/BiliMusic/Core/Auth/{AuthCookie,KeychainCookieStore,AuthService}.swift`
  - Cookie 仅存 Keychain；仅向 `api.bilibili.com` 发送 Cookie；处理 `passport.biligame.com` 回调 URL 白名单与 Cookie 合并、过期校验。
- `ios/BiliMusic/Features/Auth/QRLoginView.swift`
  - 二维码生成、轮询、已扫描/已确认/过期/风控状态展示与重试。
- 入口：设置页账号区与发现页右上角登录按钮。

### 2.3 歌单导入

- `ios/BiliMusic/Core/Import/{PlaylistImportModels,PlaylistImportParser,PlaylistImportService,PlaylistMatchEngine}.swift`
  - 解析网易云（含 `#/playlist?id=` 与 `/playlist/<id>`）、QQ 音乐（歌单/歌单广场/分享短链 `u?__=`）链接及纯数字 ID；去重、非法行收集、最多 10 条链接 / 1000 首。
  - 非官方接口抓取网易云 / QQ 歌单并抓取分享短链跳转目标；按标题/歌手/时长启发式评分匹配 B 站视频。
  - 批量写盘；不自动播放。
- `ios/BiliMusic/Features/Import/{PlaylistImportView,PlaylistImportViewModel}.swift`
  - 链接粘贴/解析、匹配结果选择/重试/确认。
- 入口：资料库页“导入歌单”按钮与歌单详情页“导入到本歌单”。
- `ios/BiliMusic/Core/Models/Models.swift`
  - `LibraryState.replaceTrack` 保留位置，目标已存在时仅移除旧条目；`Track` 新字段均为可选并兼容旧 JSON。

### 2.4 原生推荐与搜索

- `ios/BiliMusic/Core/Networking/MusicFeedFilter.swift`
  - 音乐区 TID 白名单、非音乐区关键词规则、排除词、时长 60–600 秒、BV 号格式校验；音乐中心条目使用放宽规则（30–900 秒 + 黑名单）。
- `ios/BiliMusic/Features/Discover/{DiscoverView,DiscoverViewModel}.swift`
  - 默认“推荐”分区：并发抓取 `rcmd`、新歌、综合热歌榜，三源交错、去重、最多 30 首；支持“换一批”（`fresh_idx` 递增并排除已展示）、缓存 30 分钟新鲜 / 7 天过期、过期后台刷新、失败保留旧缓存。
  - 保留原有排行榜分区与“综合热歌榜 / 新歌速递 / 音乐区排行”。
- `ios/BiliMusic/Core/Networking/{BiliClient,BiliDTO,TrackMapper}.swift`
  - 新增推荐/音乐中心/登录/搜索接口与映射，`Track` 记录 `source`、`uploaderName`、`videoTitle` 等。
- `ios/BiliMusic/Features/Search/{SearchView,SearchViewModel}.swift`
  - 综合/视频/用户搜索分类与“搜索音乐”筛选。

### 2.5 新增/更新的测试

- 新增单测：
  - `ios/BiliMusicTests/AuthCookieTests.swift`
  - `ios/BiliMusicTests/AuthServiceTests.swift`
  - `ios/BiliMusicTests/DiscoverViewModelTests.swift`（14 项，含本次唯一未解决的崩溃用例）
  - `ios/BiliMusicTests/DownloadSessionConfigTests.swift`
  - `ios/BiliMusicTests/MediaLoaderLogicTests.swift`
  - `ios/BiliMusicTests/MusicFeedFilterTests.swift`
  - `ios/BiliMusicTests/PlaybackRetryPolicyTests.swift`
  - `ios/BiliMusicTests/PlaylistImportMatchTests.swift`
  - `ios/BiliMusicTests/PlaylistImportParserTests.swift`
  - `ios/BiliMusicTests/PlaylistImportServiceTests.swift`
- 更新：
  - `ios/BiliMusicTests/{BiliClientTests,PersistenceTests}.swift`
  - `ios/BiliMusicUITests/BiliMusicUITests.swift`（新增推荐分区/登录 sheet/设置账号与诊断/导入 sheet 等 UI 测试，共 9 项）
  - `ios/README.md`

## 3. 提交记录

| commit | 说明 |
| --- | --- |
| `acbd999` | feat(ios): 播放修复、扫码登录、歌单导入、原生推荐及测试 |
| `bd5eb86` | fix(ios): 修复 `URLSession.getAllTasks` 与 `detail` 重名编译错误 |
| `35c490b` | fix(ios): 修复测试参数顺序与未使用变量警告 |
| `1795921` | fix(ios): 修复网易云解析正则、动态 UTI 回退、测试预期与非法 BV 号用例 |
| `920b6d1` | test(ios): 加固推荐 30 首上限用例，避免下标越界崩溃 |

## 4. 验证情况

### 本地（Windows，只能验证非 Swift 部分）

- `python -m unittest discover -s ios/Tests/Tooling -p "test_*.py"`：46 项通过。
- `python -m py_compile ios/Scripts/*.py ios/Tests/Tooling/*.py`、`bash -n ios/Scripts/*.sh`：通过。
- PyYAML 解析 `ios/project.yml`、`.github/workflows/ios-ci.yml`：通过。
- 本地无法编译 Swift，所有 Swift 编译与测试均依赖 GitHub Actions `ios-ci.yml`（`macos-15-intel`，Xcode 16.4，iOS 26.2 模拟器）。

### GitHub Actions 结果

| run | commit | 结果 |
| --- | --- | --- |
| `51060236036` | `acbd999` | 编译失败：`DownloadService.getAllTasks` 缺少回调参数；`PlaylistImportService` 中 `detail` 重名（已修） |
| `51063231162` | `bd5eb86` | 测试 target 编译失败：`MusicFeedFilterTests` 参数顺序错误（已修） |
| `51065367064` | `35c490b` | 编译通过；UI 测试 9/9 通过；单测 13 处断言失败（解析正则、`replaceTrack` 测试预期、动态 UTI、扩展名用例、推荐用例 BV 号长度），已全部修复；同时发现 `testRecommendedCapsAtThirtyTracksWithPrimaryFirst` 进程异常退出 |
| `51223964080` | `1795921` | 单测其余全部通过（`Executed 136 tests, with 0 failures`）、UI 测试 9/9 通过（419s），但 `DiscoverViewModelTests.testRecommendedCapsAtThirtyTracksWithPrimaryFirst` 触发 `Restarting after unexpected exit, crash, or test timeout`，被列为 Failing tests，整轮判失败 |
| `51229781225` | `920b6d1` | 同上，加固断言后仍未到达断言，仍为进程级异常退出/超时，整轮失败 |

说明：

- 上述失败的 run 都没有执行后续的 Release 构建、IPA 打包与 `verify_ipa.py` 步骤（workflow 中测试失败即中止），因此**本次功能没有对应的新 IPA 产物**。
- 最近一次全绿且产出 IPA 的基线是 run `51031518228`（commit `322fd1e`，不含本次改动）：
  - `BiliMusic-unsigned.ipa` 大小 2,367,385 字节
  - SHA256 `7b9cb3da9d880352f699cec13f1e72805212631c9107cb8da8070f3510184bde`
- CI 失败时 `Upload logs and xcresult on failure` 步骤实际没有上传成功（日志显示 `No files were found with the provided path`，artifact 列表为空），所以没有拿到 `xcresult` 崩溃报告。

## 5. 当前唯一阻塞项

`ios/BiliMusicTests/DiscoverViewModelTests.swift` 中的
`testRecommendedCapsAtThirtyTracksWithPrimaryFirst` 在模拟器上每次都会导致测试进程异常退出或超时，xcodebuild 报：

```
Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.
Failing tests:
    DiscoverViewModelTests.testRecommendedCapsAtThirtyTracksWithPrimaryFirst()
```

已排除/已做：

- 该用例的数据本身合法（10 条推荐 + 15 条新歌 + 15 条榜单，BV 号均为 12 位合法格式）。
- 已把测试中的 `String(format:)` 替换为手动补零的 `indexedBVID`。
- 已增加 `guard ids.count >= 30` 与失败诊断信息，避免断言失败时下标越界；已把该用例的 `waitUntil` 超时放宽到 10 秒。
- 加固后仍然在到达断言前进程退出，且日志中没有 `XCTFail` / `Fatal error` 输出，说明更可能是：
  1. 主线程/MainActor 在某处同步阻塞（被系统 watchdog 终止），或
  2. URLSession 自定义 `URLProtocol` 的回调线程/桩数据路径发生崩溃。

已通过的其他 Discover 用例包括：默认推荐三源交错、推荐过滤、部分源失败、全源失败、换一批排除已看、已看去重、缓存命中不发请求、过期缓存后台刷新、刷新失败保留缓存、7 天过期丢弃、综合/新歌分区、resetCache、`deduplicatedByID`。

建议排查顺序：

1. 在该用例与 `DiscoverStubURLProtocol.startLoading` 中用 `NSLog` 打关键节点（测试开始、install、handler 命中、请求返回、收到 `result`、`buildRecommended` 前后、断言），或临时把 rcmd/new/rank 数量改为 2/2/2、5/5/5、10/15/15 二分定位触发点。
2. 检查 `DiscoverViewModel.buildRecommended` / `MusicFeedFilter` 在该数据规模下是否有可能的同步死循环或越界；重点核对 `withTaskGroup` 汇合后的 MainActor 路径。
3. 修复 CI 失败产物上传路径（`ios/.artifacts/*.log` 与 `TestResults.xcresult` 实际未找到），以便获取 `.xcresult` 里的崩溃栈。
4. 若确认为测试桩/模拟器问题而非业务代码问题，可改为直接测试 `DiscoverViewModel` 的构建/截断逻辑（抽出纯函数）并保留少量端到端断言。

## 6. 已知风险与限制

- 真机“点击播放/切歌闪退”的确切原因尚未通过真机日志确认；当前实现已移除私有 API 用法、增加代际校验与重试/超时诊断，但仍需真机验证。
- `AVAssetResourceLoader` 对 B 站 m4s/fMP4 分片 Range 请求的兼容性需真机确认；若仍有问题，可通过设置页“诊断信息”导出日志定位。
- 扫码登录接口可能触发 B 站风控（`-352` / `-412`），UI 已有失败提示与重试。
- 网易云 / QQ 音乐歌单接口为非官方接口，可能随时变更或需要登录/签名；当前按页面/接口公开数据解析。
- 标题/歌手/时长匹配为启发式，可能误配；导入结果页支持手动重试/跳过，但尚无逐首手动搜索替换。
- 使用爱思等工具个人签名重打包会改变 Bundle ID；后台下载 session identifier 已按 Bundle ID 派生以降低崩溃风险，但 Keychain 访问组与既有数据可能受影响。
- iOS README 中的验证状态仍停留在旧基线描述，需在 CI 全绿、生成新 IPA 后更新。
- UI 测试单轮耗时较长（本次约 7 分钟）加上模拟器启动与单元测试，整轮 CI 约 20–30 分钟。

## 7. 下一步

1. 优先解决 `testRecommendedCapsAtThirtyTracksWithPrimaryFirst` 崩溃（见第 5 节），重新推送并跟进 `gh run list -R Withnoidea/BiliMusic --workflow ios-ci.yml` 直到 `xcodebuild test`、Release 构建、IPA 打包与 `verify_ipa.py` 全流程通过。
2. 全绿后下载并校验新 IPA：
   ```bash
   gh run download <runId> -R Withnoidea/BiliMusic -n BiliMusic-unsigned-ipa -D ios/.artifacts/ios-<runId>
   python ios/Scripts/verify_ipa.py ios/.artifacts/ios-<runId>/BiliMusic-unsigned.ipa
   ```
   记录新 IPA 的路径、大小、SHA256、commit 与 run ID。
3. 真机安装验收：
   - 登录：发现页/设置页扫码登录，重启后保持登录，退出登录后 Cookie 清除。
   - 播放：搜索/推荐/资料库点击播放、切歌、拖动进度、切后台/锁屏/耳机控制，观察是否闪退或 20 秒超时；异常时到“设置 → 诊断信息”复制日志回传。
   - 导入：分别验证网易云、QQ 歌单链接与纯数字 ID，检查匹配结果并导入到新歌单/已有歌单。
   - 推荐：首页推荐加载、换一批、30 分钟缓存、弱网/风控下错误提示与重试。
4. CI 全绿后更新 `ios/README.md` 中的验证状态与 IPA 信息。
