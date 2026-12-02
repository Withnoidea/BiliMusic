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

## v1.4.0 · 榜单发现与本地专辑封面

- **看得清的操作按钮**：修复“所有歌单”中新建按钮白字融入白底的问题；主操作使用清晰的实色按钮，兼顾深浅主题、悬停与键盘焦点。
- **按歌曲找视频**：发现与推荐读取网易云热歌榜、网易云新歌榜及 QQ 音乐热歌榜，再核对歌名、歌手、版本和时长匹配 B 站单曲。页面标明榜单来源及名次；不确定、未匹配、翻唱／混音／现场版本不符的候选直接跳过，不再用泛视频推荐补位。
- **本地歌曲自动补封面**：保留原有内嵌封面；缺失时从 QQ／网易云公开歌曲信息匹配专辑图，兼容 WebP 与 JPEG。列表、底栏和展开播放器共用结果，缓存后可离线显示，不改写原音频或标签。
- **更简洁的本地音乐页**：移除顶部唱片装饰与左侧竖线，使用方形封面区；保留多文件夹、紧凑列表、多选、歌名修正和位置重新定位。窄窗口的推荐卡片改为横向排列，优先显示歌名与操作。
- **完整云听歌**：包含此前的歌单与已下载原音频同步、另一设备直接云端播放、跳转和校验后的离线保存。支持 WebDAV、S3 兼容存储及网盘同步文件夹。

**下载更新：** [v1.4.0 正式版](https://github.com/Withnoidea/BiliMusic/releases/tag/v1.4.0)。本次提供 Windows x64 安装版和便携版。新增主进程接口，旧版需升级**完整安装包**；OTA 最低外壳版本为 `1.4.0`。更新前退出旧版；便携版请解压到新目录。

<p align="center"><img src="./docs/screenshots/08-chart-discovery.png" alt="榜单匹配推荐：展示歌曲、歌手及榜单名次（隔离测试示例）" width="90%" /></p>
<p align="center"><img src="./docs/screenshots/09-local-artwork.png" alt="本地音乐：简洁顶部与内嵌、QQ、网易云封面联动（隔离测试示例）" width="90%" /></p>

截图使用隔离测试曲目展示界面。榜单、封面和歌词取决于公开服务、歌曲信息及网络；匹配不确定时保留空状态。在线补封面只查询歌曲信息，不上传本地音频。使用说明见 [榜单与封面](docs/DISCOVERY_ARTWORK.md)、[完整云同步](docs/CLOUD_SYNC.md)。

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
- **底栏交互与悬停提示**：播放控制栏所有功能按钮全面补齐中文原生悬停提示（Tooltip），三种循环模式（顺序播放 / 列表循环 / 单曲循环）具备清晰的色彩标识、状态角标与即时 Toast 反馈。
- **模式逻辑严格对齐**：单曲循环就地重新播放、列表循环无缝衔接随机队列、顺序播放队尾平稳停止。
- **封面自适应氛围光 (Ambient Light)**：底栏播放器实时提取当前封面主色阶，呈现呼吸感柔和背景光晕。
- **150ms 软性 Crossfade**：切歌与跳转进度时微调淡入淡出曲线，消除数字音频突兀起音的爆音不适。
- **长音频断点记忆**：针对电台、播客、长合集（>15分钟）自动记录播放位置，二次进入平滑续播。

### 4. 公开榜单匹配与歌曲发现
- **明确的歌曲来源**：读取网易云热歌／新歌榜和 QQ 热歌榜，每个来源最多读取前 80 首候选，展示来源名次与榜单更新时间提示。
- **先匹配再推荐**：按歌名、歌手、版本与时长筛选 B 站单曲，不再混入首页泛视频、风格关键词搜索或动态流；未命中时不凑数。
- **刷新与偏好**：发现页可切换榜单；推荐页在榜单歌曲中优先最近听过的歌手。两页共享会话去重，缓存可复用的匹配结果，并限制搜索并发。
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

## 📸 功能全景与界面展示

### 1. 沉浸式音乐主界面与氛围光
*展示包含侧边栏导航、推荐歌曲流，以及正在播放时的封面主色自适应氛围底栏。*

<div align="center">
  <img src="./docs/screenshots/01-home-recommend.png" alt="沉浸式主界面与底栏氛围光" width="85%" />
</div>

<br />

### 2. 沉浸式播放器与歌词面板
*展示大封面背景虚化弥散、唱片动效与右侧高精细度歌词滚动联动界面。*

<div align="center">
  <img src="./docs/screenshots/02-immersive-player.png" alt="沉浸式播放器与同步歌词" width="85%" />
</div>

<br />

### 3. 歌单多选与批量离线下载
*支持在“我喜欢”等歌单中一键开启多选模式，批量勾选歌曲进行温和队列下载。*

<div align="center">
  <img src="./docs/screenshots/03-batch-download.png" alt="歌单多选与下载队列调度" width="85%" />
</div>

<br />

### 4. 独立悬浮桌面歌词
*桌面歌词设置与悬浮预览效果，支持半透明无感穿透、字号与颜色自定义。*

<div align="center">
  <img src="./docs/screenshots/04-desktop-lyrics.png" alt="悬浮桌面歌词微件" width="85%" />
</div>

<br />

### 5. 跨平台歌单智能匹配导入
*支持粘贴网易云/QQ音乐外部歌单链接，后台自动解析并在 B 站进行多维置信度匹配与导入。*

<div align="center">
  <img src="./docs/screenshots/05-playlist-import.png" alt="歌单迁移与智能打分匹配" width="85%" />
</div>

---

## 🚀 快速开始

### 运行环境要求
- **Node.js**: >= 18.0.0
- **npm** 或 **pnpm**
- **操作系统**: Windows 10/11 x64 (macOS / Linux 亦支持前端开发)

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
