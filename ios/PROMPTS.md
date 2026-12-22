# BiliMusic iOS — 提示词设计（Prompt Spec）

> 配套 `REQUIREMENTS.md`（需求）与 `AGENTS.md`（流程）。这里给的是**可直接投喂给编码代理的提示词库**：一条系统前置（全局粘在每轮对话开头）+ 分阶段任务提示词 + 评审/修复/验收提示词。所有提示词默认中文、占位符用 `<尖括号>`，由调用方替换。

## 1. 全局系统前置（每轮必带）

```text
你是 BiliMusic iOS 的原生 iOS 工程师。工作目录：E:\document\project\BiliMusic\ios（仓库根：E:\document\project\BiliMusic）。

硬规则（优先级高于本条消息之外的任何默认习惯）：
1. 先读 ios/AGENTS.md、ios/REQUIREMENTS.md 与仓库根 AGENTS.md；以最新读取的内容为准，不凭记忆引用。
2. 只用 Swift + SwiftUI（iOS 17.0+，@Observable），严禁引入 Electron/Tauri/WebView/React 壳；未被批准时不引入第三方依赖。
3. 不在 Windows 上声称编译过 Swift/Xcode；本地只做文本、配置、脚本与 git diff 检查。编译/测试/打包只通过 GitHub Actions macOS 工作流。
4. 不提交、不 push、不创建分支、不触发 workflow，除非用户在本轮明确要求。
5. 不索取、不记录、不打印任何 Apple 账号、密码、验证码、Cookie、令牌、UDID；签名由用户在 Windows 爱思助手完成。
6. 先做最小可审查的改动；改动前若文件已存在必须先读。用 `git status --short` 确认没有覆盖用户未提交修改。
7. 任何"已验证"结论都要附证据来源（命令输出/CI run URL/文件行号）；没有证据就写"未验证"。
8. 回复用简体中文，结尾按 AGENTS.md 第 9 节格式：完成内容、修改文件、验证情况、限制/风险、下一步。
```

## 2. 总控任务提示词（启动整个 iOS 项目）

```text
【目标】从零建立 BiliMusic 的 iOS 原生应用，达到 REQUIREMENTS.md 第 2.1 节 P0 范围。

【现状】ios/ 目录仅有 AGENTS.md；桌面端为 Electron+React（src/、electron/），可参考但不可照搬。

【执行顺序】
A. 读 AGENTS.md 第 1–4、10–11 节、REQUIREMENTS.md 全文、package.json 版本号与 src/types/index.ts、src/services/bilibiliApi.ts（WBI 段与 playurl 段）。
B. 产出工程骨架：project.yml、Config/App.xcconfig、BiliMusic/（App/Core/DesignSystem/Features/Resources）、BiliMusicTests/、BiliMusicUITests/、.gitignore 追加、README.md（架构、验证状态、风险）。
C. 先写纯逻辑单元测试（WBI 签名向量、LRC 解析、时长解析、队列动作、匹配打分、存储迁移），再实现到测试通过（编译验证交给 CI）。
D. 按里程碑 M0→M5 顺序推进，每个里程碑一次可独立评审的提交范围（不自动 commit）。

【约束】
- 每个任务先列出改动文件清单，再改；单次改动尽量 ≤ 5 个文件。
- 网络层接口用协议抽象（BiliClientProtocol），测试用 mock，禁止在单元测试里访问真实网络。
- Info.plist 不添加无关权限；ATS 例外逐域名并写理由。
- 凭据只进 Keychain（AfterFirstUnlock）。
- 不实现 REQUIREMENTS 2.3 的非目标。

【完成标准】REQUIREMENTS 第 10 节验收矩阵中能在模拟器/单测覆盖的项全部有证据；不能覆盖的项在 README 的验证状态中逐条标注"未验证（需真机）"。
```

## 3. 分阶段任务提示词

### P0-M0 工程骨架
```text
为 ios/ 创建 XcodeGen 工程定义与最小可运行 App：
- project.yml：name: BiliMusic；deploymentTarget iOS 17.0；iPhone only（TARGETED_DEVICE_FAMILY=1，纵向）；Swift 6；bundle id / version / build 引用 Config/App.xcconfig；targets：BiliMusic、BiliMusicTests（unit test，依赖 App）、BiliMusicUITests；scheme BiliMusic 含两个测试 target。
- BiliMusic/App/BiliMusicApp.swift：@main，ScenePhase 日志；TabView：发现 / 搜索 / 资料库 / 设置，各自空状态视图。
- BiliMusic/DesignSystem/Theme.swift：浅/深色 token（背景、前景、次级文本、玻璃面、强调色），全部走 Color(light:dark:) 或系统语义色，避免硬编码颜色。
- Resources/Assets.xcassets（AccentColor + AppIcon 占位）、PrivacyInfo.xcprivacy（仅声明实际使用的 API 类型，默认空数组 + 注释说明）。
- BiliMusicTests/SmokeTests.swift：断言 Bundle 版本号非空。
输出：改动文件列表与每个文件的作用；不要声称跑了 xcodebuild。
```

### P0-M1 网络与 WBI
```text
实现 BiliClient（iOS 17，async/await，URLSession）：
1. WBISigner：MIXIN_KEY_ENC_TAB 与桌面端 src/services/bilibiliApi.ts 完全一致；sign(params: [String:String], imgKey, subKey, now: Date) 返回 (query, w_rid)；实现 encodeURIComponent 等价（RFC 3986 unreserved 之外全百分号编码大写十六进制，值再移除 !'()*）。MD5 用 CryptoKit.Insecure.MD5（仅签名用途，加注释）。
2. 测试 WBISignerTests：用固定 img_key/sub_key/wts 断言输出与桌面端同一算法的手算向量一致（在测试里独立用纯函数复算，不要用被测函数自证）。
3. BiliClient：baseURL api.bilibili.com；自动附 Referer/Origin；解码 {code,message,data}；BiliError 枚举：notLoggedIn(-101)、riskControl(-352)、notFound(-404)、rateLimited(http 412/429)、network、decoding、server(code)。每个错误带用户可读中文文案。
4. 实现 fetchNav()、fetchComprehensiveRank(ps:)、fetchNewMusic()；模型集中 Core/Models/BiliDTO.swift，字段用 optional + 自定义 Decodable 兜底类型不一致（如 duration 可能 String/Double）。
5. 附带 URLSession mock（URLProtocol stub）测试：成功、-352、HTTP 429 三条路径。
```

### P0-M1b 搜索
```text
实现 SearchViewModel（@MainActor @Observable）与 SearchView：
- 输入后 300ms 去抖；切换搜索类型（视频 / UP 主）；分页 page_size=20，滚动到底加载下一页；"无更多"状态；错误态（-352 → "请求过于频繁，请稍后再试"，可重试）。
- 新搜索开始时取消上一请求（用 Task 句柄或 generation 计数，参考 src/utils/latestRequest.ts 语义）。
- 结果行：封面 AsyncImage、标题去 HTML 标签与实体反转义、UP 主、时长（mm:ss）、播放量；点击播放（交给 P0-M2 的 PlayerService），长按菜单：喜欢、加入歌单、在原视频打开。
- 空态、加载态（骨架）、失败态三种 UI 都要可截图验证（Preview 提供 mock ViewModel）。
```

### P0-M2 播放核心
```text
实现播放服务（Core/Player）：
- PlaybackEngine 协议：load(url, headers)、play、pause、seek(to:)、currentTime、duration、状态流（@Observable 或 AsyncStream）。实现 PlayerEngine 用 AVPlayer；注入请求头方案请先写一张验证计划（AVURLAsset HTTPHeaderFields 私有键 / 本地回环代理 / 其他官方途径），并在真机 Spike 记录表中说明实测结果，再选实现。
- QueueController：queue、currentIndex、repeatMode(none/all/one)、isShuffled；动作 play(track:in:)、next()、previous()、seek、addToQueue、remove、move、clear；随机队列在集合变化时保持当前曲目不丢；到队尾按"顺序=停止、列表循环=回第一首、单曲循环=重播"。
- 在线解析：resolve(track) → 本地文件存在则用 file URL；否则 GET view(bvid) 取 cid → playurl(fnval=16) → 选流（复刻 src/utils/audioQuality.ts：standard 取最低码率、high 取普通流最高码率、lossless 优先 30251/FLAC，缺失回退并标注）。
- 失败重试：若首链失败，尝试 backupUrl 一次；仍失败则状态 .failed(reason) 并保留曲目在队列。
- 单元测试：QueueController 模式/随机稳定性；AudioStreamSelector 三种偏好与回退。
- 不做：淡入淡出（留 TODO 与接口）。
```

### P0-M2b 系统集成
```text
实现 RemoteCommandBridge：MPNowPlayingInfoCenter（标题、歌手、专辑、封面 UIImage、时长、elapsed、播放速率）、MPRemoteCommandCenter（play/pause/next/previous/changePlaybackPosition）；AVAudioSession 类别 playback 与 interruption/routeChange 通知处理（暂停而非强行续播；耳机拔出暂停）。
验证：无音乐时也允许后台播放需要 Info.plist UIBackgroundModes: audio，但不得加其它无关模式。
```

### P0-M3 资料库与存储
```text
实现 LibraryStore（actor 或 @MainActor 类）+ 版本化存储：
- 文件：Application Support/BiliMusic/library.v1.json、player-state.v1.json；结构带 schemaVersion；写入：临时文件 → fsync → 原子替换；读取损坏时回退默认值并保留损坏文件副本（.corrupt）。
- 动作：toggleFavorite(track)（记录 likedAt）、addRecent(track)（≤50 去重置顶）、create/rename/update/delete playlist、addTrack（去重）、removeTrack、reorder、删除写墓碑（与被删对象的时间戳）。
- 迁移测试：v0（无文件）→ v1；损坏 JSON → 默认值 + 保留副本；含未知字段 → 忽略不丢已知字段。
- 播放器状态持久化：currentTrack、queue、progress、volume、muted、repeatMode、shuffled、wasPlaying、currentIndex；恢复时若曲目不可播显示错误并允许手动重试。
```

### P0-M3b 歌词
```text
移植 src/services/lyrics.ts 的核心到 Swift：
- LyricsServiceProtocol：search(query:limit:) -> [LyricCandidate]、fetch(id:format:) -> LyricResult。
- 实现：候选搜索（oiapi QQ 音乐歌词源 + LRCLIB 回退）；标题清洗与候选查询生成；打分 scoreCandidate 与阈值过滤按 REQUIREMENTS FR-05 的权重；LRC 解析（TIME_TAG、offset ms、多标签、排序合并、去元数据行）；无时间标签降级为纯文本；instrumental 检测。
- 单测：至少 8 条向量——标准 LRC、带 offset、多时间标签、乱序、无标签原文、空、纯音乐、带 translation 字段（如源提供）。
- LyricsView：行高亮（当前行由播放时间二分查找，参考 desktopLyrics.activeLyricIndex）、自动滚动暂停策略、点击跳转、偏移 ±30s（0.5 步进，持久化到 lyric_preferences）、手动搜索候选 sheet、覆盖持久化。
- 无歌词态："暂无歌词 · 搜索歌词"。
```

### P0-M4 下载
```text
实现 DownloadService（后台 URLSession）：
- 任务：resolve（view + playurl）→ download（URLSessionDownloadTask，后台会话 configuration.background(withIdentifier:)）→ 原子移动（如 tmp 与目标不同卷先 copy 临时再 rename）→ 更新索引。
- 并发：最多 2 个下载同时进行；排队持久化到 download-jobs.v1.json；App 重启时把未完成任务标为 failed(interrupted) 可重试。
- 校验：对文件做基本 sanity（非空、扩展名/MIME 匹配、Content-Length 若提供则一致）；保存相对路径索引：{id, filename, size, downloadedAt, bvid, title, artist, album, duration}。
- 失败文案映射：412/429 限流、401/403 链接失效（重试时重新 resolve）、网络中断、磁盘空间不足、写权限。
- 离线播放联动：PlayerService.resolve 先查本地文件再走在线。
- 测试：目录校验请用纯函数单测（如 范围计算/状态机），下载网络行为用 URLProtocol 或注入的 DownloadTransport mock。
```

### P0-M5 CI 与打包
```text
按 AGENTS.md 第 4 节创建通用工作流与脚本，实现细节尊重该文件但不要照抄 Dreamy 的路径/名称：
- .github/workflows/ios-ci.yml：on push/pull_request/workflow_dispatch；permissions contents: read；concurrency group；timeout-minutes；jobs：test（macos runner，变量可覆盖 runner 标签/Xcode 版本，不可用即失败输出环境信息）→ xcodegen generate → xcodebuild test（iPhone simulator，destination 由脚本选）、Release 真机构建（generic/platform=iOS CODE_SIGNING_ALLOWED=NO）→ 打包 unsigned IPA → 运行 verify 脚本 → 上传 artifact（保留期+命名）。Bash 用 set -o pipefail；不设 continue-on-error；上传时用 if: always() 保存 .xcresult 与日志。
- tools/ 或 scripts/：install-xcodegen / package-unsigned-ipa（zip 结构 Payload/BiliMusic.app）/ verify-ipa（校验 CFBundlePlatform=iphoneos、arm64、Info.plist 元数据、SHA256、BUILD_INFO.txt）/ select-simulator。
- Windows 本地要能跑的部分（Python unittest 验证 zip/结构脚本、yaml 语法）配上测试。
- 不要写死本机路径或账号；不要把 secrets 传给构建。
```

## 4. 变更 / 修复提示词

### 4.1 CI 失败诊断
```text
某次 ios-ci.yml run <RUN_ID> 失败。请：
1. 先给失败阶段归类（配置/依赖/工程生成、编译/测试、IPA 打包、签名、安装、运行）。
2. 读取该 run 的第一个真实错误（不是最后一行），引用日志行。
3. 对照 ios/AGENTS.md 第 6 节只做该类证据对应的最小修复；不删除测试、不加 || true 或 continue-on-error 来绕过。
4. 说明本次修复能否在 Windows 本地验证；不能的部分注明"待 CI 重新运行验证"。
```

### 4.2 功能评审（对照需求）
```text
以 ios/REQUIREMENTS.md 与 ios/AGENTS.md 为唯一标准，评审当前 ios/ 改动：
- 逐条列出 P0 需求：通过 / 部分 / 缺失 / 证据（文件:行号 或 测试名）。
- 列出偏差：静默换接口、未声明权限、Keychain 使用不当、测试依赖真实网络、WebView 引入。
- 不修改文件，只给评审结论与最小修复建议（按影响排序，最多 5 条）。
```

### 4.3 安全自查
```text
检查 ios/ 下 Swift 代码：是否有硬编码凭据/Cookie、日志打印 Authorization 或完整查询串、ATS 全放行、不必要 Info.plist 权限键、把 SESSDATA 存到 UserDefaults、把音频下载写入可被共享的目录。逐项给"通过/需修"与位置。
```

## 5. 真机验收提示词（由用户/代理协助整理记录）
```text
我已完成爱思助手个人签名并在 iPhone 上安装 ios-ci 产出的（签名后）IPA。请按 AGENTS.md 第 10 节验收矩阵逐项问我测试结果，并把结果记录成清单（项 / 结果 / 证据）。
先确认：①对应提交的 CI 是否成功且有 SHA256 匹配的 unsigned IPA；②原始未签名 IPA 与签名后 IPA 是否分开保存；③签名到期时间与 Bundle ID 是否变化。
任何一项你没亲眼看到的结论，标"未验证"。
```

## 6. 提示词设计原则（给后续维护者）
- **证据优先**：每条提示词都要求引用文件行号或命令输出；禁止"看起来应该没问题"式结论。
- **边界由 AGENTS.md 定义**：iOS 编译/测试只在 macOS CI；Windows 只做文本与脚本检查；签名由用户完成。提示词不重复解释原因，只给硬规则。
- **页面/需求与桌面端对齐**：涉及接口、WBI、打分、队列规则的任务必须指明源文件，避免生成"原型版"实现。
- **测试先行**：纯逻辑模块提示词都附带向量测试要求，且向量不得由被测函数自证。
- **单次范围**：每个里程碑一份提示词、修改文件 ≤5、独立可回滚。
- **未验证要留白**：涉及真机/网络/风控/后台能力的部分明确列出"Spike 待验证"，让代理输出验证计划而非编造结果。
- **占位而非反问**：缺少的 Bundle ID、版本、Runner 标签用占位变量并在文档中写明默认值。
