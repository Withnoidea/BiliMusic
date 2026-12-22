# BiliMusic iOS — 需求分析与设计基线 v0.1

> 状态：**提案（待确认）**。基于仓库 `master`（HEAD `ca2a4a8`，桌面端 v1.4.3）源码分析产出。
> 本文档只定义 **做什么 / 不做什么 / 怎样算做完**；提示词见同目录 `PROMPTS.md`，开发流程遵循 `AGENTS.md`。

## 1. 背景与目标

- 现状：`ios/` 仅有开发规范 `AGENTS.md`，尚未创建 Xcode 工程。
- 桌面端：Electron 36 + React 19/TypeScript + Vite 的 B 站「视频转音乐」播放器；核心逻辑大量写在 renderer 与 Electron 主进程（IPC 网关、Cookie 会话、FFmpeg、WebDAV/S3）。
- 目标：做一个**原生 Swift + SwiftUI 的 iPhone 音乐播放器**——从 B 站取音频流，以 Apple Music 风格的浏览、搜索、歌单、歌词、下载体验听歌；复用桌面端已经验证过的数据模型、匹配规则与错误语义，而不是复用 Electron 壳。
- 一句话验收：在 iPhone 上能搜索并播放 B 站音乐视频的纯音频，能管理本地歌单与喜欢，能离线播放已下载曲目，锁屏/控制中心可控。

## 2. 范围

### 2.1 MVP（P0，首个真机可验收版本）
1. 发现：音乐中心综合热歌榜 / 新歌速递 + 音乐区排行榜（`hot/original/latest`）。
2. 搜索：视频（歌曲）、UP 主，分页；结果可直接播放、收藏、加入歌单。
3. 播放：纯音频流播放（AVPlayer），队列、上一首/下一首、进度拖动、音量不独立（跟随系统）、播放模式四态（顺序 / 列表循环 / 单曲循环 / 随机）、失败重试与换源。
4. 资料库：最近播放（上限 50）、我喜欢、自建歌单（新建 / 改名 / 描述 / 删 / 增删曲目 / 重排）。
5. 歌词：按「曲名 + 歌手 + 时长」检索并自动选择候选（LRCLIB / QQ 歌词源），行级同步高亮、当前行/下一行预读、手动搜索与切换、偏移 `±30s`（0.5s 步进）、纯文本 / 纯音乐 / 找不到的降级态。
6. 下载：单曲与整张歌单队列下载（全局 2 并发），后台完成后入库「本地音乐」，离线优先播放。
7. 设置：音质偏好（标准 / 高品质 / 无损）、主题（跟随系统 / 浅 / 深）、歌词显示选项、自动续播开关、清除缓存入口。
8. 系统集成：后台音频、锁屏/控制中心「正在播放」、耳机线控、音频中断处理、系统媒体会话元数据（标题、歌手、封面）。
9. 持久化：全部本地数据版本化原子写入；进程被杀后可恢复上次队列与进度。
10. 工程：XcodeGen + 真机无签名 Release + 模拟器 XCTest + CI 产出 unsigned IPA（按 `AGENTS.md` 第 4/9/10 节）。

### 2.2 v1.1（P1，MVP 稳定后）
- 外部歌单导入：网易云 / QQ 音乐歌单链接解析 → 逐曲 B 站模糊匹配 → 候选人工确认。复用桌面端 `playlistMatch` 的置信度模型（`exact/cover/remix/live/weak/none`）与 `musicIdentity` 打分思路。
- 榜单推荐：读取网易云热歌/新歌榜与 QQ 热歌榜（各前 80 候选）→ 匹配 B 站单曲 → 推荐页按最近收听歌手加权；4 并发、150ms 间隔、结果缓存（命中曲 24h、未命中 20min）。
- 本地文件导入：通过「文件」App 选择音频（mp3/m4a/flac/aac/wav/ogg/opus），读取元数据、封面、内嵌歌词。
- WebDAV 同步歌单 / 喜欢（`sync.json`，带墓碑合并 + 并发写保护）。
- 手动修正歌词偏移的云端偏好同步、专辑封面在线补全（仅上传曲目信息）。
- 桌面端已有、移动端明确延后：云同步 S3/文件夹、音频云上传与恢复、QQ 音乐风格桌面歌词、MP3 转码与 ID3 写入、整站推荐 feed。

### 2.3 非目标（首个 iOS 版本）
- Electron / Tauri / WebView 壳、桌面歌词浮窗、OTA 热更新、托盘、多窗口。
- 视频画面播放、直播、弹幕、评论。
- 付费 Apple Developer 能力（推送、App Groups、Sign in with Apple 强制项、TestFlight 自动上传）。
- 绕过签名、审核或用户授权的任何实现。

## 3. 角色与用户故事

| 角色 | 故事 | 优先级 |
| --- | --- | --- |
| 通勤听众 | 打开 App 即在「发现」看到今日热歌榜并能一键播放 | P0 |
| 找歌的人 | 输入关键词，按歌曲/UP 主看分页结果，点歌直接听 | P0 |
| 收藏者 | 喜欢任意一首歌、可离线听，歌单可自建可编辑 | P0 |
| 跟唱的人 | 进全屏播放页看到同步歌词，找不到时可手动搜索 / 调整偏移 | P0 |
| 离线用户 | 下载单曲或整张歌单，飞行模式下全部可播 | P0 |
| 迁移用户 | 粘贴网易云/QQ 歌单链接，逐首确认匹配并生成 B 站歌单 | P1 |
| 多设备用户 | WebDAV 同步歌单与喜欢，删除不「复活」 | P1 |

## 4. 功能需求（逐项可验证）

### FR-01 发现（P0）
- 拉取综合热歌榜（默认 30 首）与「新歌速递」，每曲展示标题、歌手、封面、时长、来源标签；标题去 HTML 标签并反转义实体。
- 曲目需可播放：音乐中心综合榜取 `related_archive.bvid`，无则用顶层 `bvid`；同时保留顶层 `aid+cid` 作为回退。
- 时长解析兼容数字秒、`mm:ss`、`hh:mm:ss`；缺失时并发（≤4）拉详情补齐并缓存未知不伪造（显示 `--:--`）。
- 榜单接口失败按模块降级（保留上次缓存并标注「缓存」），全失败给出重试按钮。
- **验收**：有网时看到 ≥1 榜单且可播；断网时看到缓存或空状态提示，无崩溃。

### FR-02 搜索（P0）
- 关键词搜索视频与 UP 主，分页（默认 20/页），支持取消旧请求（latest-request 语义）与滚动加载更多。
- 搜索走 WBI 签名；错误码 `-352` 显示「请求过于频繁，稍后再试」而非空结果；`-101` 视为未登录。
- 每条结果有行内操作：播放、喜欢、加入歌单、跳转 B 站原视频（`UIApplication.open`）。
- **验收**：输入即时去抖（≥300ms），清空回初始态；翻到最后一页不重复追加。

### FR-03 播放（P0）
- 播放源优先级：本地已下载文件（缓存校验通过）→ 在线 CDN 流（AVAudioEngine/AVPlayer + 自定义 HTTP 头注入 Referer）。
- 切歌、换链失败自动重试 1 次；指数退避不叠层；播放错误从队列中不删除曲目。
- 进度显示以播放器实际时间为准；长音频（>15 分钟）记录断点（≥3s 且 < 时长−10s 才记，最多 200 条）。
- 队列操作：播放全部、下一首播放、加入队列、删除、拖拽重排、清空；随机队列在增删曲目时保持当前曲目不动。
- 播放模式循环：顺序 → 列表循环 → 单曲循环 → 随机；到队尾行为按桌面端 `trackEndAction` 规则。
- 淡入淡出 ≥150ms 以避免爆音（可后置，但接口先留）。
- **验收**：锁屏/切后台音频继续；来电中断恢复后按 Apple 规则处理（暂停不自动续放或按 `interruptionOptions`）；耳机拔断暂停。

### FR-04 资料库（P0）
- 最近播放：按播放开始记录并去重置顶。
- 我喜欢：可切换；记录 `likedAt` 供同步合并。
- 歌单：新建 / 改名 / 描述 / 删除 / 添加去重 / 重排；删除写墓碑。
- 筛选与排序：本地音乐支持按标题/歌手/专辑/添加时间排序与搜索。
- **验收**：杀进程重开数据仍在；删除歌单在同步后不复活（P1 起）。

### FR-05 歌词（P0）
- 自动匹配：清洗标题噪声词（官方/MV/翻唱/现场/伴奏/歌词版等）→ 生成查询候选 → 搜索 → 按 `scoreCandidate` 权重打分（标题 360/180，歌手 280/180，时长 ±4/±10/±25s 加分，偏差过大扣分，长视频过滤短歌，伴奏/翻唱惩罚）→ 阈值 ≥120 且满足标题包含或 Dice ≥0.35（或引用标题 ≥0.6）。
- 解析 LRC：支持多时间标签行、`[offset:ms]`、时间排序与同时间合并；无时间标签降级为纯文本；`instrumental` 标记纯音乐。
- 展示：当前行高亮、自动滚动（用户手动滚动后暂停 3s 自动定位）、点击某行跳转；偏移 `±30s` 本地持久化。
- 用户可手动搜索候选并覆盖自动选择；覆盖持久化在本地歌词偏好。
- **验收**：同步歌词与播放进度偏差 ≤0.3s；无歌词曲目显示可搜索入口。

### FR-06 下载（P0）
- 任务状态机：`queued → resolving → downloading → transcoding（仅 P1 MP3）→ completed | failed`；失败可重试；取消会删除临时文件。
- 并发 2，总队列持久化；App 退到后台时任务继续在系统给予的时间内执行；被系统挂起后未完成任务在重启时标记「上次已中断，点击重试」。
- 原子落盘：下载到临时目录 → 校验（大小与扩展名/MIME 一致）→ 移动到沙盒 `Application Support/Downloads/` → 写索引；中途退出不产生半截可播文件。
- 下载失败文案映射：`412/429` 限流、`403/401` 链接失效需重新解析、网络中断、磁盘满、无写权限。
- **验收**：飞行模式下已下载曲目可播；删除下载项同步清除文件与索引；磁盘满时任务失败而非崩溃。

### FR-07 设置与隐私（P0）
- 音质选择来自 `dash.audio` / `dash.flac.audio` / `dash.dolby.audio`；桌面端规则「标准=最低码率，高品质=普通流最高码率，无损=优先 30251/FLAC，缺失则回退普通流并标注『音源未提供无损』」——**待验证**实际码率标签与 `bandwidth/1000` 的展示口径（桌面端存在 64kbps MP3 却标注数值不一致的风险）。
- 所有凭据只存在 Keychain（`kSecAttrAccessibleAfterFirstUnlock`）；日志不得打印 Cookie、令牌、完整 URL 查询串。
- 设置仅本地；不接第三方统计 SDK；不请求通知/位置/通讯录权限。**不使用** `NSAllowsArbitraryLoads`；若确有明文 HTTP 图床/CDN 需要，只对具体域名开 ATS 例外并在 README 写明理由与验证时间。
- **验收**：隐私清单（PrivacyInfo.xcprivacy）存在且仅声明实际使用的 API 类型。

### FR-08 系统集成（P0）
- 音频中断处理、耳机拔出、来电后恢复；`MPNowPlayingInfoCenter` 更新（标题/歌手/专辑/封面/时长/进度）；`MPRemoteCommandCenter` 播放/暂停/上一首/下一首/拖拽 seek。
- 不常驻后台刷新；下载在后台完成依赖 `URLSession` 后台会话（`URLSessionConfiguration.background`），不依赖 `beginBackgroundTask` 无限续命。
- **验收**：锁屏与控制中心操作与 App 状态一致，操作后 ≤0.5s 反馈。

### FR-09 工程与交付（P0）
- 技术栈：Swift 6 / SwiftUI（iOS 17.0+）/ Observation（`@Observable`）；AVFoundation；无第三方依赖起步（QR 码用 CoreImage `CIQRCodeGenerator` 如需）。
- 工程：`ios/project.yml`（XcodeGen）+ `ios/Config/App.xcconfig` + scheme `BiliMusic`（含 `BiliMusicTests`、`BiliMusicUITests`）。
- Bundle ID `com.example.bilimusic`（未注册占位）；Version `1.0.0` Build `1`；iPhone 竖屏。
- CI：`.github/workflows/ios-ci.yml`（push / pull_request / workflow_dispatch；Xcode 版本与 Runner 标签由变量控制、不可用即失败；模拟器单元/UI 测试 + 真机 Release 无签名编译 + IPA 打包 + 校验 + artifact 附带 SHA256 与 BUILD_INFO）。
- **验收**：一条 PR 检查链完整跑绿并产出 `BiliMusic-unsigned.ipa`（之后由用户在 Windows 用爱思个人签名安装）。

### FR-10 登录（P1，需先确认可行性）
- 桌面端通过 `passport.bilibili.com/x/passport-login/web/qrcode/*` 获取二维码并轮询；确认成功后用响应 Set-Cookie 持久化凭证（`SESSDATA/bili_jct/DedeUserID/DedeUserID__ckMd5/sid`）。
- iOS 实现需自带 cookie 存储（`HTTPCookieStorage` 或自管 cookie 仓库进 Keychain）与请求头注入（`User-Agent/Referer/Origin`），并处理账号切换与登出清空。
- **风险**：该二维码登录接口面向 web 端，请求头缺失或来自移动端 UA 可能被风控（-352 / -412）；确认键单次有效与「确认后保存失败可重试而无需再扫码」的状态机必须照搬桌面端的幂等语义。
- **验收**：扫码成功后 `/x/web-interface/nav` 返回 `isLogin=true`；登出后 `isLogin=false` 且本地凭证清空。

## 4.1 接口契约（来自桌面端源码，iOS 实现须逐条对齐）

所有接口均走 `https://api.bilibili.com`（登录走 `passport.bilibili.com`），公共请求头 `Referer: https://www.bilibili.com`、`Origin: https://www.bilibili.com`；JSON 外层 `code == 0` 才取 `data`（`-101` 未登录，`-352` 风控，`-404` 稿件不存在）。桌面端 IPC 只放行下列路径白名单（`electron/biliApi.ts` `API_PATHS`）。

| 用途 | 方法与路径 | 关键参数 | iOS 备注 |
| --- | --- | --- | --- |
| 登录态/密钥 | GET `/x/web-interface/nav` | — | 未登录也返回 `wbi_img`；桌面端只透传 `isLogin,mid,uname,face,wbi_img` |
| 视频搜索 | GET `/wbi/search/type` | `search_type=video&keyword&page&page_size`（音乐筛选时附 `tids=3&order=totalrank&duration=1`）+ WBI | `result[].pic` 需 `//`→`https:`、`http:`→`https:`；`title` 去标签；签名 query 原样发送 |
| UP 主搜索 | 同上 | `search_type=bili_user` | 字段 `mid,uname,upic,usign,fans,videos,level` |
| UP 主投稿 | GET `/x/space/wbi/arc/search` | `mid,pn,ps` + WBI | 仅 P1 |
| 视频详情 | GET `/x/web-interface/view` | `bvid` | 取 `cid,aid,title,pic,duration,owner.name,stat`；`pages[].cid` 可用于多 P |
| 取流 | GET `/x/player/playurl` | `bvid&cid&qn=0&fnver=0&fnval=16&fourk=1`；回退 `avid&cid&…` | 响应 `dash.audio[] / dash.flac.audio / dash.dolby.audio`，每项 `id,bandwidth,mimeType,codecs,baseUrl,backupUrl` |
| 评论 | GET `/x/v2/reply` | `type=1&oid=aid&sort=2&ps&pn` | 非目标，不实现 |
| 热门/推荐 feed | `/x/web-interface/popular`、`/x/web-interface/index/top/rcmd`、`/x/web-interface/archive/related` | `ps,pn / ps,fresh_type,fresh_idx,fresh_idx_1h,feed_version=V8 / bvid` | 非目标（泛视频，需音乐过滤） |
| 分区榜/新歌 | `/x/web-interface/ranking/region?rid=3|28&day=3&original=…`、`/x/web-interface/newlist?rid=3&pn&ps` | — | 由 `getMusicRanking({source})` 封装 |
| 音乐中心综合榜 | GET `/x/centralization/interface/music/comprehensive/web/rank` | `ps` | 行字段 `bvid,aid,cid,music_title,author,cover,album,publish_time,duration,related_archive{bvid,duration}` |
| 新歌速递 | GET `/x/centralization/interface/new/music` | — | `data.list[]` |
| 收藏夹 | GET `/x/v3/fav/folder/created/list-all` | `up_mid` | P1 |
| 二维码生成 | GET `https://passport.bilibili.com/x/passport-login/web/qrcode/generate` | — | 返回 `url` 与 `qrcode_key` |
| 二维码轮询 | GET `…/qrcode/poll?qrcode_key=` | — | 内层 `data.code`：`86100` 未扫、`86090` 已扫未确认、`0` 成功（此时响应头 `Set-Cookie` 与 `data.url` 携带字段） |

WBI 算法（`src/services/bilibiliApi.ts` 第 63–171 行）：取 `img_key/sub_key`（URL 最后一段去扩展名）→ 拼接后按 64 项置换表 `MIXIN_KEY_ENC_TAB` 取前 32 位 → 加 `wts = round(now/1000)` → 按 key 字典序排列 → 每项 `encodeURIComponent`，值再移除 `[!'()*]` → 拼接后 `w_rid = md5(query + mixinKey)` → **发送与签名完全一致的原始 query 串**（不可二次 URL 编码）。密钥缓存 6 小时。

CRC/ASCII 注意：`encodeURIComponent` 与 RFC 3986 不完全等价，多字节字符按 UTF-8 逐字节百分号编码；在 Swift 里不要直接调 `addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)`（它不会转义 `&`/`=`），须自定义允许字符集合。

另有辅助音乐源：QQ 歌词 `https://www.oiapi.net/api/QQMusicLyric`、LRCLIB `https://lrclib.net/api`；榜单 `music.163.com/api/v6/playlist/detail`、`c.y.qq.com/...fcg_v8_toplist_cp.fcg`（仅 P1 推荐/导入用）。

若 iOS 端实现受限的协议/请求头注入，必须把这些差异写进 README 的风险节，而不是静默换接口。

## 4.2 存储键与兼容（桌面端 localStorage 键名，iOS 端不直接复用浏览器存储但沿用语义）

`bilimusic_recent`(≤50)、`bilimusic_favorites`（含 `likedAt`）、`bilimusic_playlists`、`bilimusic_playlists_deleted`/`bilimusic_favorites_deleted`（墓碑）、`bilimusic_settings`、`bilimusic_player_state`、`bilimusic_downloaded_tracks`、`bilimusic_download_jobs`、`bilimusic_audio_bookmarks`（>15min 长音频断点，≤200 条）、`bilimusic_chart_matches_v1`（命中 24h / 未命中 20min 缓存）、`bilimusic_lyric_offsets`（±30s，0.5s 步进）。同步文件 `sync.json` 形态为 `{app:"biliMusic",type:"sync",version:1,…}`，iOS 与桌面端互通时不能改这个外壳。

## 5. 非功能需求

| 维度 | 要求 |
| --- | --- |
| 性能 | 冷启动 ≤1.5s 到可交互；列表 60fps；榜单并发 ≤4、搜索节流 150ms；滚动加载不重复请求 |
| 可靠性 | 所有 IO 磁盘写用原子替换；解析损坏缓存时回退默认值不崩溃；网络失败有可读文案与重试 |
| 可访问性 | 支持 Dynamic Type 到 XXXL；VoiceOver 标签；对比度满足 WCAG AA；≥44pt 点击区 |
| 隐私 | 凭据仅 Keychain；本地数据默认不上传；上传音频为 P1+ 且需用户主动开启 |
| 可测试 | 纯逻辑（WBI、LRC 解析、匹配打分、队列动作、时长解析）用 XCTest 覆盖且无网络 |
| 可观测 | 统一 Logger（OSLog）分类：net / player / lyrics / download；生产不落盘敏感信息 |

## 6. 数据模型（iPhone 版建议）

```swift
struct Track: Codable, Identifiable, Hashable {
  let id: String            // bvid 或 local-<sha256> 或 cloud-...
  var title: String
  var artist: String
  var album: String?
  var coverURL: String?
  var duration: Double
  var bvid: String?
  var aid: String?
  var cid: String?
  var isLocal: Bool = false
  var localFilename: String?   // 相对 Application Support/Downloads
  var audioFormat: String?
  var audioQualityLabel: String?
  var likedAt: Date?
  var localSource: LocalSource? // folder / download / both
}
struct Playlist: Codable, Identifiable { let id: UUID; var name: String; var detail: String?; var coverURL: String?; var tracks: [Track]; var createdAt: Date; var updatedAt: Date }
struct Tombstone: Codable { let id: String; let deletedAt: Date }
```

- 存储：`Application Support/BiliMusic/library.v1.json`（歌单/喜欢/最近/墓碑）+ `player-state.v1.json`（队列/曲目/进度/模式/音量）。**必须**用 version 字段与迁移函数；写入采用「写临时文件 → fsync → rename」。
- 歌曲身份：`id = bvid`；音乐中心回退 `aid+cid`；本地文件 `local-<sha256(规范路径)>`。同一首歌的下载版本与在线版本通过 `bvid` 关联（离线播放优先本地）。

## 7. 架构方案

```
BiliMusic/
  App/                  入口、AppDelegate/ScenePhase、依赖装配
  DesignSystem/         色彩 token、字体、玻璃质感组件、大尺寸封面
  Features/
    Discover/ Search/ Library/ Playlists/ NowPlaying/ Lyrics/ Downloads/ Settings/ Import(P1)
  Core/
    Models/   Services/(BiliClient, WBI, Auth, LyricsService, MatchService, DownloadService, LibraryStore, PlayerStateStore)
    Player/   PlaybackEngine(AVPlayer + 资源解析)、QueueController、RemoteCommandBridge
  Resources/ Assets.xcassets, PrivacyInfo.xcprivacy
BiliMusicTests/          WBI 向量、LRC 解析、匹配打分、队列、时长解析、存储迁移
BiliMusicUITests/        启动、发现→播放、搜索、歌词、下载（模拟网络可用性）
Config/App.xcconfig      Bundle ID、版本、最低系统、Team 占位
```

分层：Feature View（纯渲染）→ `@MainActor @Observable` ViewModel → Service 协议（可注入 mock）→ 实现。播放器与下载是全局单例服务，通过 Environment 注入。

## 8. 风险与待确认问题

| # | 问题 | 影响 | 建议 | 需谁决定 |
| --- | --- | --- | --- | --- |
| 1 | iOS 能否在 AVPlayer/AVAudioEngine 注入 `Referer` 与自定义 UA 以播放 B 站 CDN？ | 播放链路可行性 | 先用 `AVURLAsset` 的 `AVURLAssetHTTPHeaderFieldsKey`（私有键，不稳定）或本地代理（`NWListener` + `URLProtocol` 不适用于 AVPlayer）验证；必要时引入本地回环代理，并确认审核面 | 技术验证 spike |
| 2 | 音频流为 `audio/mp4`（AAC）时 AVPlayer 可直接播；FLAC 流在 iOS 17 可用 `AVPlayer`? 需实测 | 无损播放 | 用 `AVAudioEngine`/AudioConverter 或第三方解码；MVP 可先把「无损」作为偏好并向用户回退提示 | spike 结论 |
| 3 | WBI 签名在 iOS 上用 `CryptoKit.Insecure.MD5` 实现（MD5 仅用于签名非安全用途），需在纯逻辑 XCTest 中用固定 `img_key/sub_key/wts` 验证向量与桌面端一致 | 搜索可用性 | 复制 `MIXIN_KEY_ENC_TAB` 与排序编码规则，写向量测试 | 已定 |
| 4 | B 站对非浏览器请求的风控（-352/-412）可能按 UA/频率拦截 | 搜索/榜单失败率 | 合理节流、失败退避、可配置 UA 与 Cookie；错误码映射为可读文案 | 待真机验证 |
| 5 | 登录（P1）的 cookie 域名与路径、`Set-Cookie` 多条合并解析 | 账号能力 | 用 `URLSession` 自定义 `HTTPCookieStorage` 或手动解析 `Set-Cookie`；桌面端 `splitSetCookieHeaders` 的逗号处理规则复用 | P1 实现前 spike |
| 6 | 第三方歌词源（oiapi、lrclib）稳定性与速率限制 | 歌词成功率 | 双源回退 + 本地缓存 + 手动搜索 | 已定 |
| 7 | ATS：B 站 CDN 是否全为 HTTPS？`bilivideo.com` 等子域证书 | 播放失败 | 只放行必要域名并写明理由；不用 `NSAllowsArbitraryLoads` | 待验证 |
| 8 | Xcode/Runner 版本：规范中 Dreamy 的 `macos-26 + Xcode 26.6` 是参考项目配置，不是 BiliMusic 现状 | CI 失败 | 首次运行以实际 runner 为准，把版本做成变量；不可用即失败并输出环境 | CI 首跑时定 |
| 9 | 个人 Bundle ID `com.example.bilimusic` 未注册 | 签名 | 文档明示；个人签名时由爱思按用户账号调整 | 用户签收 |
| 10 | 歌词自动匹配的时长依赖视频时长（可能包含片头片尾），与歌曲时长偏差大时误判 | 匹配质量 | 保留桌面端 `quoted title` 权重与伴奏/翻唱惩罚；允许手动切换 | 已定 |

## 9. 里程碑（每个里程碑结束都有可运行产物）

| 里程碑 | 内容 | 出口条件 |
| --- | --- | --- |
| M0 骨架 | XcodeGen 工程、目录、设计 token、空状态页面、NavigationStack Tab | 模拟器编译通过；CI 跑通单元测试（无网络） |
| M1 网络与发现 | BiliClient + WBI + 音乐中心榜单/新歌 + 列表页 | 单测覆盖 WBI 向量与错误映射；模拟器 UI 测试加载 mock |
| M2 播放核心 | AVPlayer 播放、队列、模式、系统媒体控制 | 真机可听一首歌；锁屏可控 |
| M3 资料库与歌词 | 喜欢/最近/歌单/存储迁移；LRC 解析与同步 | 单测覆盖存储迁移、LRC 解析、匹配打分 |
| M4 下载与离线 | 后台 URLSession 下载、原子落盘、本地音乐页 | 飞行模式可播已下载曲目 |
| M5 发布链路 | 普通 CI、真机 Release 无签名 IPA、校验脚本 | 对应提交 CI 绿 + artifact 通过校验 |
| M6（P1） | 歌单导入/榜单推荐/本地文件导入/WebDAV/登录 | 逐项验收 |

## 10. 验收矩阵（真机必测，来自 `AGENTS.md` 第 5/9 节）

启动与首屏 · 播放/暂停/切歌/拖动 · 断网与恢复 · 后台音频与锁屏控制 · 来电/耳机中断 · 歌词同步与偏移 · 下载完成与失败重试 · 杀进程恢复 · 系统深色/浅色 · Dynamic Type XXXL · VoiceOver 主要路径 · 覆盖安装升级后本地数据保留。

## 11. 桌面端 → iOS 的功能映射（实现时逐条对照）

| 桌面端模块（文件） | iOS 对应 | 移植方式 | 阶段 |
| --- | --- | --- | --- |
| `src/services/bilibiliApi.ts`（WBI、搜索、详情、playurl、二维码） | `Core/Services/BiliClient` + `Core/Crypto/WBISigner` | 算法逐行复刻，接口路径与参数保持一致 | M1 |
| `src/services/api.ts`（归一化、音乐过滤、榜单清洗） | `Core/Services/CatalogMapper` | 只移植音乐相关分支；`musicScore/cleanMusicVideos` 的过滤规则保留 | M1 |
| `electron/biliApi.ts`（会话/Cookie/防盗链） | `Core/Services/Session` | 换成 URLSession + 自定义 Authorization/Cookie 注入；不搬 IPC | M1 |
| `src/utils/audioQuality.ts` | `Core/Player/AudioStreamSelector` | 直接翻译（含 30251/FLAC 判定与标签文案） | M2 |
| `src/utils/playQueue.ts` + `PlayerContext` | `QueueController` + `PlaybackService` | 模式四态、随机稳定性、`trackEndAction` 规则照搬 | M2 |
| `src/services/playback.ts`（断点、淡变、超时） | `PlaybackBookmarks` + 播放超时 | 断点规则（>15min、≥3s、≤200 条）照搬；淡变可延后 | M2 |
| `src/utils/storage.ts` | `LibraryStore` | localStorage → JSON 文件 + 版本迁移 | M3 |
| `src/services/lyrics.ts` | `LyricsService` | 清洗/候选/打分/解析全量移植 | M3 |
| `src/hooks/useLyrics.ts`、`LyricsView`、`desktopLyrics.ts` | `LyricsView` + `activeLyricIndex` | 只保留屏幕内歌词；桌面浮窗不做 | M3 |
| `src/services/downloadManager.ts` + `electron/downloads.ts` | `DownloadService` | 状态机、并发 2、原子落盘、错误文案映射照搬；FFmpeg 转码不做 | M4 |
| `src/services/playlistImport.ts` + `playlistMatch.ts` | `ImportService`（P1） | 解析 + 打分置信度照搬 | M6 |
| `src/services/chartRecommendations.ts` + `musicIdentity.ts` | `RecommendService`（P1） | 缓存时效（24h/20min）与节流照搬 | M6 |
| `electron/musicCatalog.ts`、`artwork.ts` | `CatalogService`/`ArtworkService`（P1） | 榜单接口 + 只上传曲目信息的封面查询 | M6 |
| `src/utils/sync.ts` + `electron/cloudSync.ts`（WebDAV） | `SyncService`（P1） | `sync.json` v1 + 墓碑合并 + 条件写 | M6 |
| `electron/transcode.ts`（FFmpeg/ID3） | 不做 | iOS 侧保存原始流，不做转码 | — |
| `electron/lyricWindowHtml.ts`、`main.ts` 托盘/多窗口/OTA | 不做 | 桌面专属能力 | — |

## 12. 未决问题的处理约定

1. 任何一个 SPIKE（风险表中标「待验证」）在实现前先产出 `docs/spikes/<主题>.md`：假设 → 验证方法 → 实测数据 → 结论 → 影响的需求条目。
2. Spike 未通过时，需求降级而非静默降级：例如「无损」在 iOS 不可播 → 设置项保留但显式标注「当前设备/音源不支持，已回退 AAC」，并写入 README 已知限制。
3. 所有「未验证」结论保留在 README 的验证状态表里，直到有对应 CI run 或真机证据。

> 本文档不代表任何代码已实现或测试已通过；实现进展与验证证据见后续 README 的「验证状态」。
