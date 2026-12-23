<div align="center">
  <img src="./src/assets/icon.png" width="112" height="112" alt="BiliMusic Logo" />
  <h1>BiliMusic · Enhanced Edition</h1>
  <p>
    <strong>把 Bilibili 变成一座精致、灵动、支持离线秒播的 Apple Music 风格桌面音乐资料库。</strong>
  </p>
  <p>
    <em>本项目基于原作者 <a href="https://github.com/HanversionOvO/BiliMusic">@HanversionOvO/BiliMusic</a> 进行深度二次开发与体验重构</em>
  </p>
  <p>
    <a href="#-二创增强特性亮点">二创增强亮点</a>
    ·
    <a href="#-功能全景与界面">功能展示</a>
    ·
    <a href="#-快速开始">快速开始</a>
    ·
    <a href="#-构建与打包">构建与打包</a>
    ·
    <a href="https://github.com/Withnoidea/BiliMusic">GitHub</a>
  </p>
  <p>
    <img alt="React" src="https://img.shields.io/badge/React-19-61DAFB?style=for-the-badge&logo=react&logoColor=111" />
    <img alt="Electron" src="https://img.shields.io/badge/Electron-36-47848F?style=for-the-badge&logo=electron&logoColor=fff" />
    <img alt="Vite" src="https://img.shields.io/badge/Vite-6-646CFF?style=for-the-badge&logo=vite&logoColor=fff" />
    <img alt="TypeScript" src="https://img.shields.io/badge/TypeScript-5-3178C6?style=for-the-badge&logo=typescript&logoColor=fff" />
    <img alt="License" src="https://img.shields.io/badge/License-MIT-green?style=for-the-badge" />
  </p>
</div>

## v1.4.2 · 侧边栏折叠、统一下拉与搜索体验

- **左上角折叠侧边栏**：标题栏左上角新增折叠／展开按钮，收起后悬停搜索、新建歌单、用户入口和各导航项会显示中文提示气泡，展开时自动隐藏；设置页不再重复放置侧边栏开关。
- **更快的榜单搜索**：发现与推荐在匹配歌曲时显示进度条、转圈与骨架屏，刷新按钮显示“搜索中”；匹配并发由 2 提升至 4、请求间隔由 350ms 缩短至 150ms，榜单刷新明显加快。
- **统一的软风格下拉框**：发现页榜单选择、设置页各选项、云同步上传来源、本地音乐排序和批量加入歌单目标全部替换为自定义下拉，支持 Esc 与点击外部关闭。
- **悬停才出现的歌曲操作**：发现、推荐与搜索结果每行只保留 下载音轨、加入歌单、在原视频中查看 三个图标，鼠标悬停或键盘聚焦行时才显示；“我喜欢”页也补上了“在原视频中查看”入口。
- **播放兼容性修复**：放行 B 站 CDN 的 `8082` / `4483` 端口，修复 playurl 返回带端口域名时歌曲无法播放的问题。

**下载更新：** [v1.4.2 正式版](https://github.com/Withnoidea/BiliMusic/releases/tag/v1.4.2)。本次提供 Windows、macOS 与 Linux 正式包及 OTA 界面补丁；请先退出旧版。便携版请解压到新目录。

v1.4.0 引入的榜单发现、本地专辑封面补全与完整云听歌能力保持不变。榜单、封面和歌词取决于公开服务、歌曲信息及网络；匹配不确定时保留空状态。在线补封面只查询歌曲信息，不上传本地音频。使用说明见 [榜单与封面](docs/DISCOVERY_ARTWORK.md)、[完整云同步](docs/CLOUD_SYNC.md)。

<br />

<div align="center">
  <table>
    <tr>
      <td align="center" width="25%">
        <h3>🎵 本地离线秒播</h3>
        <p>下载完整性校验，已缓存音频 0 流量 0 延迟秒播，断网无忧。</p>
      </td>
      <td align="center" width="25%">
        <h3>📥 MP3 转码与批量下载</h3>
        <p>默认 320kbps MP3 转码与 ID3 标签写入，多选批量下载、全局 2 并发调度。</p>
      </td>
      <td align="center" width="25%">
        <h3>✨ 沉浸动态光晕</h3>
        <p>智能提取封面主色，自适应底栏流光氛围与细腻淡入淡出。</p>
      </td>
      <td align="center" width="25%">
        <h3>📋 外部歌单智能导入</h3>
        <p>支持外部歌单迁移，基于歌名/歌手/时长的智能模糊候选匹配。</p>
      </td>
    </tr>
  </table>
</div>

<br />

## 🌟 二创增强特性亮点 (What's Enhanced)

在原作者优秀的前端架构与 Apple Music 设计语言之上，针对长期日常听歌的**稳定性、音质播放流、离线能力与交互细节**进行了全方位的深度打磨与工程重构：

### 1. 本地音频离线秒播链路 (Local Priority Playback)
- **0 流量秒开**：点击播放时优先探测本地下载库，通过哈希与文件完整性校验后，以主进程安全流直接驱动播放，彻底摆脱 B 站 CDN 波动与网络依赖。
- **平滑换链兜底**：本地未下载时自动请求 B 站流媒体，若遇到 CDN 鉴权过期或流阻断，后台具备静默刷新与超时重试兜底，切歌不再报错卡死。

### 2. 批量下载管理、MP3 转码与文件防护

- **默认 320kbps MP3 转码**：内置 FFmpeg 转码管道，默认导出高兼容性 320kbps MP3 格式，并写入 ID3v2 标题、歌手、专辑及封面封绘（同时支持在设置中切换回原源 M4A）。
- **多选批量下载**：支持在“我喜欢”及各大歌单中一键开启多选模式，批量提交下载任务。
- **并发与反爬保护**：采用全局 2 并发调度队列，下载与转码状态解耦，防止瞬间并发过高触发 B 站 412/429 访问限制。
- **原子提交写盘**：下载临时文件校验成功后再执行原子替换，杜绝断网或强退导致的半截破损音频。支持自定义下载目录与一键在资源管理器中定位。

### 3. 现代化视听微交互与动效
- **底栏交互与悬停提示**：播放控制栏、折叠侧边栏及歌曲操作按钮全面补齐中文悬停提示，三种循环模式（顺序播放 / 列表循环 / 单曲循环）具备清晰的色彩标识、状态角标与即时 Toast 反馈。
- **模式逻辑严格对齐**：单曲循环就地重新播放、列表循环无缝衔接随机队列、顺序播放队尾平稳停止。
- **封面自适应氛围光 (Ambient Light)**：底栏播放器实时提取当前封面主色阶，呈现呼吸感柔和背景光晕。
- **150ms 软性 Crossfade**：切歌与跳转进度时微调淡入淡出曲线，消除数字音频突兀起音的爆音不适。
- **长音频断点记忆**：针对电台、播客、长合集（>15分钟）自动记录播放位置，二次进入平滑续播。

### 4. 公开榜单匹配与歌曲发现
- **明确的歌曲来源**：读取网易云热歌／新歌榜和 QQ 热歌榜，每个来源最多读取前 80 首候选，展示来源名次与榜单更新时间提示。
- **先匹配再推荐**：按歌名、歌手、版本与时长筛选 B 站单曲，不再混入首页泛视频、风格关键词搜索或动态流；未命中时不凑数。
- **刷新与偏好**：发现页可切换榜单；推荐页在榜单歌曲中优先最近听过的歌手。两页共享会话去重，缓存可复用的匹配结果，并以 4 并发、150ms 间隔限制搜索频率，搜索过程显示进度反馈。
- **可恢复的失败状态**：新榜单一小时内复用，服务暂时不可用时可使用近期缓存并标明“缓存”；没有可靠结果时提示重试。

### 5. 独立置顶桌面歌词 (Desktop Lyrics)
- 独立置顶透明歌词窗口，支持流光字色与阴影渲染。
- 支持锁定穿透、无干扰拖拽停靠与双行歌词预读，全屏游戏或码字时听歌更沉浸。

### 6. 跨平台歌单迁移助手 (Smart Playlist Import)
- 支持外部平台歌单 JSON / 文本导入。
- 内置多维模糊匹配算法（歌名 + 歌手 + 时长置信度打分），并提供清晰的手动修正候选浮窗。

### 7. 系统级防御与进程健壮性
- **防多开守护**：单实例互斥锁（Single Instance Lock），重复双击自动唤醒已有主窗口，彻底解决后台多开堆叠。
- **生产级凭据与特权隔离**：生产包彻底禁用 `17689` 调试端口；B站登录凭据（SESSDATA / bili_jct）严格收敛于主进程安全会话；全窗口开启 `contextIsolation` 与原生路径白名单校验。

---

## 📸 当前客户端界面

以下截图来自当前运行的 BiliMusic 客户端；账号区域以占位框替代，云同步截图中的本地路径已作替换。

<p align="center"><img src="./docs/screenshots/01-discovery.png" alt="发现页：公开榜单匹配结果与歌曲封面" width="95%" /></p>
<p align="center"><img src="./docs/screenshots/02-recommendations.png" alt="推荐页：为你精选与猜你喜欢歌曲卡片" width="95%" /></p>
<p align="center"><img src="./docs/screenshots/03-local-music.png" alt="本地音乐库：搜索、格式筛选、时长和封面" width="95%" /></p>
<p align="center"><img src="./docs/screenshots/04-favorites.png" alt="我喜欢页：悬停歌曲显示下载、加入歌单与在原视频中查看" width="95%" /></p>

### 搜索与资料库

<table>
  <tr>
    <td width="50%" align="center"><img src="./docs/screenshots/05-search.png" alt="搜索页：按歌曲、视频或 UP 主搜索 B 站内容" width="100%" /><br /><sub>搜索：歌曲、视频与 UP 主</sub></td>
    <td width="50%" align="center"><img src="./docs/screenshots/06-recent.png" alt="最近播放：自动记录播放历史" width="100%" /><br /><sub>最近播放：自动记录播放历史</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="./docs/screenshots/07-playlist-detail.png" alt="歌单详情：播放全部、下载全部与批量操作" width="100%" /><br /><sub>歌单详情：批量播放、下载与多选管理</sub></td>
    <td width="50%" align="center"><img src="./docs/screenshots/08-import.png" alt="外部歌单导入：粘贴网易云或 QQ 音乐歌单链接自动匹配" width="100%" /><br /><sub>歌单导入：网易云 / QQ 音乐链接智能匹配</sub></td>
  </tr>
</table>

### 设置、歌词与云同步

<table>
  <tr>
    <td width="50%" align="center"><img src="./docs/screenshots/09-settings.png" alt="设置：外观与播放偏好" width="100%" /><br /><sub>设置：主题、音质与播放偏好</sub></td>
    <td width="50%" align="center"><img src="./docs/screenshots/10-settings-dropdown.png" alt="设置：软风格自定义下拉菜单" width="100%" /><br /><sub>统一样式的自定义下拉菜单</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="./docs/screenshots/11-settings-lyrics.png" alt="歌词设置：桌面歌词样式、字号与校准预览" width="100%" /><br /><sub>歌词设置：桌面歌词与校准预览</sub></td>
    <td width="50%" align="center"><img src="./docs/screenshots/12-settings-cloud.png" alt="云同步设置：WebDAV、S3 兼容存储与网盘同步文件夹" width="100%" /><br /><sub>云同步：WebDAV / S3 / 网盘同步文件夹</sub></td>
  </tr>
</table>

### 交互细节与主题

<table>
  <tr>
    <td width="50%" align="center"><img src="./docs/screenshots/13-sidebar-collapsed.png" alt="折叠侧边栏：悬停图标显示中文名称提示" width="100%" /><br /><sub>折叠侧边栏：悬停图标显示名称提示</sub></td>
    <td width="50%" align="center"><img src="./docs/screenshots/14-dark-favorites.png" alt="深色主题：我喜欢页悬停操作与在原视频中查看" width="100%" /><br /><sub>深色主题与悬停操作图标</sub></td>
  </tr>
</table>

<p align="center"><img src="./docs/screenshots/15-now-playing.png" alt="展开播放器：沉浸歌词、校准与逐行同步" width="95%" /></p>

桌面版面向 Windows、macOS 和 Linux。仓库现包含原生 SwiftUI iPhone 客户端，开发与未签名 IPA 交付说明见 [iOS README](ios/README.md)；移动版验证状态以对应 CI 与真机记录为准。

---

## 🚀 快速开始

### 运行环境要求
- **Node.js**: 20
- **npm** 或 **pnpm**
- **操作系统**: Windows、macOS 或 Linux 桌面端

### 本地启动与调试

```bash
# 1. 克隆本项目
git clone https://github.com/Withnoidea/BiliMusic.git
cd BiliMusic

# 2. 使用 Node.js 20 安装锁定依赖
npm ci

# 3. 启动本地开发服务（同时启动 Vite + Electron 窗口）
npm run electron:dev
```

---

## 📦 构建与打包

生产构建会自动进行 TypeScript 类型核验、Vite 前端压缩、preload 脚本同步与 Electron 打包：

```bash
# 执行前端与主进程编译检查
npm run build

# 执行自动化回归测试
npm test

# 打包产出当前平台的安装包与程序目录
npm run electron:build
```

Windows 完整打包使用 `npx electron-builder --win nsis --x64 --publish never`，会同时生成更新配置、安装包、`latest.yml` 和 blockmap。便携 ZIP 和 OTA 文件另行生成：

```powershell
$version = node -p "require('./package.json').version"
Compress-Archive -Path .\release\win-unpacked\* -DestinationPath ".\release\BiliMusic-$version-win-x64-portable.zip" -CompressionLevel Optimal
node scripts/build-ota.mjs
```

**构建产物位于 `release/` 目录**：
- **免安装绿色便携版**：`release/BiliMusic-<version>-win-x64-portable.zip`
- **免安装解压目录**：`release/win-unpacked/BiliMusic.exe`
- **NSIS 独立安装包**：`release/BiliMusic-Setup-<version>-x64.exe`

---

## 🛠️ 项目技术栈

- **Core**: Electron 36 (全沙箱架构 + IPC 严格授权)
- **Frontend**: React 19 + TypeScript + Vite 6
- **UI & Motion**: Tailwind CSS + Framer Motion (弹性动效)
- **Iconography**: Lucide React
- **Audio & Media**: HTML5 Web Audio API + FFmpeg (ID3 标签注入与 320kbps MP3 转码) + 自研流式网关
- **Test**: Node.js Test Runner + 包内 Electron 冒烟测试套件

---

## 🙏 致谢与开源协议

- **原始项目**：特别感谢原作者 [@HanversionOvO](https://github.com/HanversionOvO) 开源的原版 [BiliMusic](https://github.com/HanversionOvO/BiliMusic)，提供了优异的视觉设计与跨平台基础架构。
- **社区友链**：[LINUX DO](https://linux.do/) —— 新一代极客与开源探索技术社区，真诚、友善、团结、专业。
- **开源协议**：本项目沿用 [MIT License](./LICENSE) 开源协议。本软件仅供学习交流使用，音频版权归原视频创作者及哔哩哔哩平台所有。

## 本 fork 的检查更新与发布

- 当前维护仓库：[Withnoidea/BiliMusic](https://github.com/Withnoidea/BiliMusic)。
- 安装包与版本说明：[Releases](https://github.com/Withnoidea/BiliMusic/releases)；问题反馈：[Issues](https://github.com/Withnoidea/BiliMusic/issues)。
- 客户端仅从本 fork 检查与下载更新，不回退到原作者的更新源。尚未发布正式 Release 时显示“暂无可用的正式发布版本”，不误报“已是最新版本”。
- 未提供 `ota.json` 时检查本 fork 的最新正式 Release，有新版本则引导手动下载；完整自动更新需要一并发布安装包、`latest*.yml` 和 OTA 清单等资产。
- 保留原应用 ID、已有歌单与登录存储；旧上游 OTA 缓存不再覆盖本 fork 内置界面。原作者署名与致谢保留。
- 发布步骤、版本规则和各平台更新限制见 [发布说明](docs/RELEASING.md)。
