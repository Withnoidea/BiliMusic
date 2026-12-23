/* Standalone interaction prototype. Demo data only; no network or audio requests. */
'use strict'
const paths = {
  discover:'M12 3l2.6 5.4L20 11l-5.4 2.6L12 19l-2.6-5.4L4 11l5.4-2.6L12 3z M20 3v4 M18 5h4',
  search:'M21 21l-5-5 M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0',
  library:'M4 4v16 M8 4v16 M13 5l5-1 3 15-5 1-3-15z',
  settings:'M9 3h6l1 3 3 1 2 5-2 5-3 1-1 3H9l-1-3-3-1-2-5 2-5 3-1 1-3z M15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0',
  player:'M5 7v10 M9 3v18 M13 6v12 M17 9v6 M21 5v14',
  play:'M8 4l12 8-12 8V4z',pause:'M8 5v14 M16 5v14',
  next:'M5 5l11 7-11 7V5z M19 5v14',prev:'M19 5L8 12l11 7V5z M5 5v14',
  heart:'M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1.1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21l8.8-8.6a5.5 5.5 0 0 0 0-7.8z',
  more:'M5 12h.01 M12 12h.01 M19 12h.01',
  down:'M5 9l7 7 7-7',back:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',
  download:'M12 3v12 M7 10l5 5 5-5 M4 16v5h16v-5',
  import:'M14 3h6v18H4V3h5 M3 10h11 M10 6l4 4-4 4',
  queue:'M4 6h16 M4 12h10 M4 18h10 M18 12l4 3-4 3v-6',
  refresh:'M20 7a8 8 0 1 0 .5 9 M20 3v5h-5',
  plus:'M12 5v14 M5 12h14',check:'M5 12l4 4L19 6',close:'M6 6l12 12 M6 18L18 6',
  arrow:'M3 12h18 M16 7l5 5-5 5',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M12 7v5l3 2',
  wifi:'M2 8a17 17 0 0 1 20 0 M5 12a12 12 0 0 1 14 0 M8 16a6 6 0 0 1 8 0 M12 20h.01',
  offline:'M2 8a17 17 0 0 1 20 0 M6 12a11 11 0 0 1 7-2 M12 20h.01 M3 3l18 18',
  battery:'M2 7h17v10H2V7z M22 10v4 M5 10h11v4H5v-4',
  signal:'M3 18v-3 M8 18v-7 M13 18V8 M18 18V4',
  user:'M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M4 21v-3a8 8 0 0 1 16 0v3',
  source:'M7 3l3 4 M17 3l-3 4 M3 8h18v13H3V8z M8 12v4 M16 12v4 M8 19h8',
  lyrics:'M4 4h16v14H9l-5 3V4z M8 8h8 M8 12h5',
  route:'M3 15V4h18v11 M12 14l7 7H5l7-7z',
  repeat:'M4 8h14l-4-4 M20 16H6l4 4 M20 8v4 M4 16v-4',
  shuffle:'M3 5h3l12 14h3 M17 15l4 4-4 3 M3 19h3l4-5 M14 10l4-5h3 M17 1l4 4-4 4',
  info:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M12 11v6 M12 7h.01',
  cloud:'M7 18a5 5 0 0 1-1-10 7 7 0 0 1 13 1 4.5 4.5 0 0 1 0 9H7z',
  folder:'M3 5h7l2 3h9v12H3V5z',
  quality:'M4 4h16v16H4V4z M8 8v8 M12 8v8 M8 12h4 M16 8v8',
  moon:'M20 14A9 9 0 0 1 10 3a9 9 0 1 0 10 11z',
  shield:'M12 2l8 4v6c0 5-8 10-8 10S4 17 4 12V6l8-4z M8 12l3 3 5-6',
  edit:'M15 4l5 5 M4 20l5-1L21 7l-5-5L4 14v6z',
  trash:'M3 6h18 M9 6V3h6v3 M6 6l1 15h10l1-15 M10 10v7 M14 10v7',
  sort:'M8 3v17 M4 16l4 4 4-4 M16 21V4 M12 8l4-4 4 4',
  link:'M10 14l4-4 M8 15l-1 1a4 4 0 0 1-6-6l5-5a4 4 0 0 1 6 0 M16 9l1-1a4 4 0 0 1 6 6l-5 5a4 4 0 0 1-6 0',
  external:'M14 3h7v7 M21 3L10 14 M10 3H3v18h18v-7'
}
const icon = name => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${paths[name] || paths.info}"/></svg>`
const esc = value => String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))
const tracks = [
  {title:'夜航信号',artist:'岛屿电台',type:'原创',duration:'04:12',art:'night',source:'B 站音乐中心',video:'夜航信号｜原创器乐现场',downloaded:true},
  {title:'海风来信',artist:'晚风放映室',type:'翻唱',duration:'03:46',art:'sea',source:'B 站原生推荐',video:'把海风唱给你听 · 海风来信',downloaded:true},
  {title:'留住这一刻',artist:'周末合奏',type:'现场',duration:'04:08',art:'bloom',source:'B 站音乐区排行',video:'留住这一刻｜冬日小场现场',downloaded:false},
  {title:'雨落之前',artist:'慢速频道',type:'纯音乐',duration:'03:58',art:'rain',source:'B 站原生推荐',video:'雨落之前 · 钢琴原创',downloaded:true},
  {title:'走向有光的地方',artist:'银河漫游',type:'原创',duration:'05:10',art:'sun',source:'B 站音乐中心',video:'走向有光的地方｜完整版',downloaded:false},
  {title:'星期天的蓝',artist:'蓝色房间',type:'器乐',duration:'03:32',art:'blue',source:'B 站音乐区排行',video:'星期天的蓝 · 吉他与海',downloaded:true}
]
const screens = {
  discover:{title:'发现',en:'DISCOVERY',icon:'discover',note:'<b>内容先行。</b>保留 B 站原生推荐，清楚区分音乐中心、音乐区榜单与外部榜单。'},
  search:{title:'搜索',en:'SEARCH',icon:'search',note:'<b>版本看得见。</b>搜索结果保留 UP 主与版本标记，更多菜单可查看原始标题和音源。'},
  library:{title:'资料库',en:'YOUR LIBRARY',icon:'library',note:'<b>常用入口直接到达。</b>最近、喜欢、离线音乐与歌单并列；导入任务不再藏在分段里。'},
  playlist:{title:'歌单详情',en:'PLAYLIST',icon:'folder',note:'<b>管理更直接。</b>多选下载、加入歌单、显示已离线；继续核对未确认音源。'},
  player:{title:'正在播放',en:'NOW PLAYING',icon:'player',note:'<b>把空间留给音乐。</b>封面与歌词分开，当前音质、离线状态与音源均可查看。'},
  lyrics:{title:'沉浸歌词',en:'LYRICS',icon:'lyrics',note:'<b>完整歌词阅读。</b>点行跳转，提供当前行定位、偏移调整及手动匹配入口。'},
  import:{title:'歌单导入',en:'IMPORT & REVIEW',icon:'import',note:'<b>匹配完成后再确认。</b>不确定版本单独核对，确认前不写入正式歌单。'},
  downloads:{title:'离线与下载',en:'OFFLINE MUSIC',icon:'download',note:'<b>下载任务和已保存分开。</b>展示进度、失败原因、逐首重试，以及可离线的歌曲。'},
  settings:{title:'设置',en:'PREFERENCES',icon:'settings',note:'<b>按用户目标分组。</b>账号、播放、资料库和诊断；云同步明确标为后续规划。'},
  login:{title:'账号登录',en:'ACCOUNT',icon:'user',note:'<b>说明实际扫码条件。</b>展示需要另一台设备，保留跳过登录、过期刷新与风控提示。'}
}
let active = 'discover'
let atlas = false
let dark = false
let playing = true
let current = 0
let mode = 1
let position = 94
let liked = new Set([0,3])
let imported = false
let importedIndices = [0,1,2,3]
let newPlaylist = false
let queue = [0,1,2,3]
let downloadState = 'failed'
let downloadPercent = 0
const states = new Map()
const getState = id => {
  if (!states.has(id)) states.set(id,{view:id.startsWith('main') ? active : id,feed:'为你推荐',offline:false,query:'',searchKind:'歌曲',importStage:'input',reviewed:false,matched:false,selected:new Set([0,1,2,3]),sheet:null,toast:null,selecting:false,chosen:new Set(),lyricLine:2,qr:'waiting'})
  return states.get(id)
}
const btn = (action,name,style='icon-button',data='') => `<button class="${style}" data-action="${action}" ${data} aria-label="${name}" title="${name}">${icon(action === 'library-add' ? 'plus' : action)}</button>`
const cover = (art,cls='',extra='') => `<div class="cover ${cls}" ${extra}><img src="assets/${art}.svg" alt="原创演示封面" draggable="false"></div>`
const pageHead = (title,right='',sub='') => `<div class="page-heading"><h2>${title}${sub ? `<span class="heading-sub">${sub}</span>`:''}</h2>${right}</div>`
const go = (view,text,cls='text-button',glyph='',kind='') => `<button class="${cls}" data-go="${view}" ${kind?`data-list-kind="${kind}"`:''}>${glyph ? icon(glyph):''}${text}</button>`
const back = (to,label,title='') => `<div class="subnav">${go(to,label,'back-button','back')}<strong>${title}</strong>${btn('more','更多操作')}</div>`
function row(i,{rank=false,select=false,chosen=false,caption='',more=true}={}) {
  const t=tracks[i]
  return `<div class="track">${rank?`<span class="rank">${i+1}</span>`:''}${select?`<span class="check-mark ${chosen?'checked':''}">${icon('check')}</span>`:''}<button class="track-main" data-action="${select?'choose-track':'track'}" data-track="${i}">${cover(t.art)}<span class="track-info"><strong>${esc(t.title)}</strong><small>${esc(caption||`UP ${t.artist} · ${t.duration}`)}</small></span></button>${more?`<button class="icon-button" data-action="track-menu" data-track="${i}" aria-label="${t.title}的更多操作">${icon('more')}</button>`:t.downloaded?`<span class="badge green">已离线</span>`:''}</div>`
}
const notice = (text,glyph='info',cls='') => `<div class="notice ${cls}">${icon(glyph)}<span>${text}</span></div>`
const segment = (items,selected,action='segment') => `<div class="segments">${items.map(v=>`<button class="${v===selected?'selected':''}" data-action="${action}" data-value="${v}" aria-pressed="${v===selected}">${v}</button>`).join('')}</div>`
function discovery(s) {
  const ranking=s.feed==='音乐榜单'
  return `${pageHead('发现',`<button class="icon-button" data-go="login" aria-label="登录 B 站账号"><span class="avatar">${icon('user')}</span></button>`)}
  ${segment(['为你推荐','音乐榜单'],s.feed)}
  ${s.offline?notice('当前无网络，展示 14:30 缓存内容。已离线的音乐仍可播放。','offline','warn'):''}
  ${ranking?`<div class="chip-row"><button class="chip active" data-action="chart" data-value="B 站音乐中心">B 站音乐中心</button><button class="chip" data-action="chart" data-value="B 站音乐区">音乐区</button><button class="chip" data-action="external-chart">外部榜单 · 规划</button></div>`:''}
  <button class="hero" data-action="hero-play" aria-label="播放夜航精选"><img src="assets/${s.batch%2?'sea':'night'}.svg" alt="原创山海封面"><div class="hero-content"><span class="hero-label">${ranking?'BILIBILI MUSIC CHART':'TONIGHT’S SELECTION'}</span><h3>${ranking?'音乐正在发生':'让夜色，<br>慢一点。'}</h3><p>${ranking?'B 站音乐中心 · 综合热歌榜':'夜航信号 / 岛屿电台 · 原创器乐'}</p><span class="hero-play">${icon('play')}</span></div></button>
  <div class="source-line">${icon('source')} ${ranking?'B 站音乐中心 · 演示榜单':'选自 B 站音乐内容 · 演示精选'}</div>
  <div class="section-head"><h3>${ranking?'综合热歌':'值得循环'}</h3><button class="text-button" data-action="refresh-feed">${icon('refresh')}换一批</button></div>
  ${ranking?tracks.slice(0,4).map((_,i)=>row(i,{rank:true})).join(''):`<div class="two-covers"><button class="mix-card" data-go="playlist">${cover('sea')}<strong>在海风里散步</strong><small>轻盈旋律 · 12 首</small></button><button class="mix-card" data-go="playlist">${cover('bloom')}<strong>把心情调成粉色</strong><small>原创与现场 · 18 首</small></button></div><div class="section-head"><h3>刚刚发现</h3>${go('search','探索更多','text-button','right')}</div>${row(1)}${row(2)}`}
  <button class="text-button" data-action="toggle-offline">${icon(s.offline?'wifi':'offline')}${s.offline?'恢复网络演示':'体验离线状态'}</button>`
}
function search(s) {
  const q=s.query.toLowerCase().trim()
  const results=tracks.map((t,i)=>({t,i})).filter(({t})=>!q||`${t.title} ${t.artist} ${t.type}`.toLowerCase().includes(q))
  return `${pageHead('搜索') }<label class="search-box">${icon('search')}<input type="search" data-input="query" placeholder="歌曲、视频或 UP 主" aria-label="搜索歌曲、视频或 UP 主" value="${esc(s.query)}"></label>
  ${segment(['歌曲','视频','UP 主'],s.searchKind,'search-kind')}<div id="results-${s.id}">${searchResults(s,results,q)}</div>`
}
function searchResults(s,results,q) {
  if(!q) return `<div class="section-head"><h3>试着搜搜</h3></div><div class="chip-row">${['海风','原创','现场','钢琴'].map(v=>`<button class="chip" data-action="query-chip" data-value="${v}">${v}</button>`).join('')}</div><div class="section-head"><h3>最近在听</h3></div>${[0,1,3].map(i=>row(i)).join('')}<p class="tiny">搜索建议来自本页演示曲库。</p>`
  if(s.searchKind==='UP 主') return results.length?results.map(({t})=>`<button class="user-result" data-action="uploader"><span class="avatar">${icon('user')}</span><span><strong>${esc(t.artist)}</strong><small>演示 UP 主 · ${t.type}</small></span>${icon('right')}</button>`).join(''):empty('没有找到 UP 主','换个名字或关键词再试。','search')
  if(!results.length)return empty('没有找到相关音乐','可以缩短关键词，或切换“视频”查找其他版本。','search')
  return `<p class="search-label">找到 ${results.length} 个演示结果 · 点击更多查看音源</p>${results.map(({t,i})=>row(i,{caption:`UP ${t.artist} · ${t.type} · ${t.duration}`})).join('')}${notice('歌手与 UP 主分开显示；没有可靠歌手信息时保留 UP 主。')}`
}
const empty=(title,text,glyph='library')=>`<div class="empty-state">${icon(glyph)}<h3>${title}</h3><p>${text}</p></div>`
function library() {
  const shortcut=(to,glyph,name,n)=>go(to,`${icon(glyph)}<span><strong>${name}</strong><small>${n}</small></span>`,'shortcut','',glyph==='heart'?'favorites':glyph==='clock'?'recent':'')
  return `${pageHead('资料库',btn('library-add','添加音乐','icon-button soft'))}<p class="search-label">你的收藏、歌单和离线音乐，都在这里。</p>
  <div class="library-shortcuts">${shortcut('playlist','heart','我喜欢',`${liked.size} 首歌曲`)}${shortcut('downloads','download','离线音乐',`${tracks.filter(t=>t.downloaded).length} 首 · 随时可听`)}${shortcut('playlist','clock','最近播放','继续上次的旋律')}${go('downloads',`${icon('queue')}<span><strong>下载管理</strong><small>${downloadState==='completed'?'全部已完成':'1 首等待重试'}</small></span>`,'shortcut')}</div>
  <button class="profile-card" data-go="import"><span class="avatar">${icon('import')}</span><span><strong>把歌单带过来</strong><small>网易云 / QQ 音乐 · 先核对，再导入</small></span>${icon('right')}</button>
  <div class="section-head"><h3>我的歌单</h3><button class="text-button" data-action="create-playlist">${icon('plus')}新建</button></div>
  <div class="playlist-grid"><button class="playlist-tile" data-go="playlist">${cover('night')}<strong>留给夜晚的歌</strong><small>6 首 · 4 首已离线</small></button><button class="playlist-tile" data-go="playlist" data-list-kind="sea">${cover('sea')}<strong>在海风里散步</strong><small>4 首 · 今天更新</small></button>${imported?`<button class="playlist-tile" data-go="playlist" data-list-kind="imported">${cover('bloom')}<strong>通勤路上的旋律</strong><small>刚刚导入 · ${getImportedCount()} 首</small></button>`:''}${newPlaylist?`<button class="playlist-tile" data-go="playlist" data-list-kind="new">${cover('blue')}<strong>新的心情歌单</strong><small>0 首 · 刚刚创建</small></button>`:''}</div>`
}
function playlist(s) {
  const kind=s.listKind||'night'
  const meta={night:['留给夜晚的歌','不赶时间，听完这一首。','night',tracks.map((_,i)=>i)],sea:['在海风里散步','把海风装进口袋。','sea',[1,5,3,0]],favorites:['我喜欢','喜欢的声音，值得反复听。','bloom',[...liked]],recent:['最近播放','继续上次的旋律。','blue',[0,1,3,2]],imported:['通勤路上的旋律','刚刚确认导入的版本。','bloom',importedIndices],new:['新的心情歌单','从第一首喜欢的歌开始。','blue',[]]}[kind]
  const [title,description,art,indices]=meta
  const offline=indices.filter(i=>tracks[i].downloaded).length
  return `${back('library','资料库')}<div class="playlist-hero">${cover(art)}<h2>${title}</h2><p>${description}</p><span class="badge neutral">${indices.length} 首歌曲</span> <span class="badge green">${offline} 首已离线</span></div><div class="button-row"><button class="primary-button" data-action="hero-play" data-track="${indices[0]??0}" ${indices.length?'':'disabled'}>${icon('play')}播放全部</button><button class="secondary-button" data-action="download-all" ${indices.length?'':'disabled'}>${icon('download')}下载全部</button></div><div class="list-label"><span>${s.selecting?`已选择 ${s.chosen.size} 首`:'歌曲列表'}</span><button class="text-button" data-action="multi-select" ${indices.length?'':'disabled'}>${s.selecting?'完成':'多选'}</button></div>${indices.length?indices.map(i=>row(i,{select:s.selecting,chosen:s.chosen.has(i),more:!s.selecting})).join(''):empty('把喜欢的音乐放进来','在搜索或歌曲菜单中选择“加入歌单”，开始整理。','plus')}${s.selecting?`<div class="button-row"><button class="secondary-button" data-action="download-selected" ${!s.chosen.size?'disabled':''}>下载所选 (${s.chosen.size})</button><button class="secondary-button" data-action="add-selected" ${!s.chosen.size?'disabled':''}>加入歌单</button></div>`:''}`
}
function player(s,lyrics=false) {
  const t=tracks[current]
  const total=t.duration.split(':').reduce((m,v)=>m*60+Number(v),0)
  position=Math.min(position,total)
  return `<div class="player-top"><button class="icon-button" data-go="discover" aria-label="收起播放器">${icon('down')}</button><span>${lyrics?'歌词':'正在播放'}</span><button class="icon-button" data-action="track-menu" data-track="${current}" aria-label="歌曲更多操作">${icon('more')}</button></div>
  ${lyrics?`<div class="lyrics-meta">${cover(t.art,'compact-player-cover')}<span><strong>${t.title}</strong><small>UP ${t.artist}</small></span></div><div class="lyrics-content">${['城市慢慢安静下来','把白天轻轻地收好','这一刻只听见海浪','和心里微小的回响','月光落在你的肩上','像一封没有寄出的信'].map((line,i)=>`<button class="lyric-line ${i===s.lyricLine?'current':''}" data-action="lyric-line" data-value="${i}">${line}</button>`).join('')}</div><div class="source-line">原创演示歌词 · 不对应真实音源</div>`:`${cover(t.art,'player-cover')}<div class="player-meta"><div><h2>${t.title}</h2><p>UP ${t.artist} · ${t.type}</p></div><button class="icon-button like-button ${liked.has(current)?'liked':''}" data-action="like" aria-label="${liked.has(current)?'取消喜欢':'喜欢这首歌'}">${icon('heart')}</button></div><div class="player-source"><span class="badge green">${icon('check')} ${t.downloaded?'离线播放':'在线播放'}</span><span class="badge neutral">高品质</span><button class="text-button" data-action="source" data-track="${current}">查看音源 ${icon('right')}</button></div>`}
  <input class="progress" type="range" min="0" max="${total}" value="${position}" aria-label="播放进度" data-input="progress"><div class="time-labels"><span class="time-current">${formatTime(position)}</span><span>${t.duration}</span></div>
  <div class="transport"><button class="icon-button small-control" data-action="mode" aria-label="播放模式：${['顺序播放','列表循环','单曲循环','随机播放'][mode]}">${icon(mode===3?'shuffle':mode===0?'arrow':'repeat')}${mode===2?'<sup>1</sup>':''}</button>${btn('prev','上一首')}<button class="play-large" data-action="toggle-play" aria-label="${playing?'暂停':'播放'}">${icon(playing?'pause':'play')}</button>${btn('next','下一首')}<button class="icon-button small-control" data-action="queue" aria-label="播放队列">${icon('queue')}</button></div>
  <div class="player-tools"><button class="${lyrics?'active':''}" data-go="${lyrics?'player':'lyrics'}">${icon(lyrics?'player':'lyrics')}<span>${lyrics?'封面':'歌词'}</span></button><button data-action="${lyrics?'lyric-settings':'route'}">${icon(lyrics?'edit':'route')}<span>${lyrics?'歌词校准':'音频输出'}</span></button><button data-action="${lyrics?'lyric-match':'download-current'}">${icon(lyrics?'search':'download')}<span>${lyrics?'更换歌词':'离线保存'}</span></button></div>`
}
const formatTime=v=>`${Math.floor(Number(v)/60).toString().padStart(2,'0')}:${(Number(v)%60).toString().padStart(2,'0')}`
function importView(s) {
  if(s.importStage==='done')return `${back('library','资料库','歌单导入')}<div class="success-state"><div class="success-icon">${icon('check')}</div><h3>歌单已经带过来了</h3><p>已将 ${s.selected.size} 首歌曲加入「通勤路上的旋律」。<br>未选择的条目保留在本次核对记录中。</p></div>${go('library','查看资料库','primary-button')}${go('playlist','打开歌单','secondary-button','','imported')}<p class="tiny">演示数据仅在当前页面会话保留；刷新页面将重置。</p>`
  const input=s.importStage==='input'
  return `${back('library','资料库','导入歌单')}<div class="steps"><span class="step active"></span><span class="step ${input?'':'active'}"></span><span class="step"></span></div>${pageHead(input?'把歌单带过来':'先核对，再带走','',input?'粘贴链接，找到 B 站里的对应版本':'通勤路上的旋律 · 6 首歌曲')}
  ${input?`<div class="chip-row"><span class="badge neutral">网易云音乐</span><span class="badge neutral">QQ 音乐</span></div><label class="field-label" for="import-${s.id}">歌单分享链接</label><textarea id="import-${s.id}" class="link-input" data-input="import-link" placeholder="粘贴歌单分享链接，每行一条">${esc(s.importLink||'')}</textarea><button class="text-button" data-action="demo-link">${icon('link')}使用演示歌单</button><button class="primary-button" data-action="parse-import">解析并匹配音源 ${icon('arrow')}</button>${notice('最多 10 条链接、合计 1000 首。低置信度匹配需要手动确认；确认后才加入歌单。')}<div class="section-head"><h3>导入后你可以</h3></div><p class="tiny">保留歌曲顺序与歌单封面<br>逐首对照原曲与 B 站版本<br>跳过未找到的歌曲，稍后继续核对</p>`:
  `<div class="import-cover">${cover('bloom')}<span><strong>通勤路上的旋律</strong><small>网易云音乐 · 演示歌单<br>目标：新建同名歌单</small></span></div><div class="stat-row"><div><b>${4+(s.reviewed?1:0)+(s.matched?1:0)}</b>已确认</div><div class="warn"><b>${s.reviewed?0:1}</b>待核对</div><div><b>${s.matched?0:1}</b>未找到</div></div>${notice('已为你选择可靠匹配。待核对与未找到的歌曲，不会自动导入。','shield')}<div class="review-controls"><span>已选择 ${s.selected.size} 首</span><button class="text-button" data-action="select-matched">选择已确认</button></div>${tracks.map((t,i)=>{const ok=i<4||(i===4?s.reviewed:s.matched);return `<div class="review-row"><button class="icon-button" data-action="review-select" data-track="${i}" ${ok?'':'disabled'} aria-label="${s.selected.has(i)?'取消选择':'选择'}${t.title}"><span class="check-mark ${s.selected.has(i)?'checked':''}">${icon('check')}</span></button><div class="review-info"><strong>${t.title}</strong><small>原曲：演示歌手 · ${t.duration}</small><small>${ok?`→ UP ${t.artist} · ${t.type}`:i===4?'找到现场版，需确认是否接受':'暂无可靠匹配，暂不选中'}</small><span class="badge ${ok?'green':i===4?'amber':'neutral'}">${ok?'版本已确认':i===4?'待核对版本':'未找到'}</span></div><button class="text-button" data-action="match-candidate" data-track="${i}">${ok?'改选':i===4?'核对':'搜索'}</button></div>`}).join('')}`}`
}
function downloads(s) {
  return `${pageHead('离线音乐',btn('folder','导入本地音频'))}${segment(['已保存','下载中'],s.downloadTab||'已保存','download-tab')}
  ${(s.downloadTab||'已保存')==='下载中'?`<p class="search-label">下载通过系统后台任务执行；失败后可在这里重试。</p><div class="download-card">${row(2,{more:false})}${downloadState==='completed'?notice('已保存，可离线播放。','check','success'):downloadState==='downloading'?`<div class="progress-track"><span style="width:${downloadPercent}%"></span></div><div class="progress-copy"><span>正在下载 · 演示进度</span><span>${downloadPercent}%</span></div>`:`<p class="download-fail">网络连接中断，已下载的其他歌曲不受影响。</p><button class="text-button" data-action="retry-download">${icon('refresh')}重试这首歌</button>`}</div>${notice('强制退出、音源失效等情形需要重新获取音源并重试。','info')}`:
  `<div class="notice success">${icon('check')}<span>${tracks.filter(t=>t.downloaded).length} 首已保存 · 无网络时仍可播放</span></div><label class="search-box">${icon('search')}<input type="search" data-input="offline-search" aria-label="搜索离线音乐" placeholder="搜索已保存的歌曲" value="${esc(s.offlineQuery||'')}"></label><div id="offline-results-${s.id}">${offlineRows(s)}</div><button class="text-button" data-action="folder">${icon('plus')}从“文件”导入音频 · 规划演示</button><p class="tiny">仅管理导入与下载的本机副本。<br>本原型不会读取设备文件或开始真实下载。</p>`}`
}
function offlineRows(s) {
  const found=tracks.map((t,i)=>({t,i})).filter(({t})=>t.downloaded&&(!s.offlineQuery||t.title.includes(s.offlineQuery)))
  return found.length?found.map(({i})=>row(i,{more:false})).join(''):empty('没有匹配的离线歌曲','换个关键词，或到发现页保存更多音乐。','search')
}
function settings() {
  const item=(action,glyph,title,right='',extra='')=>`<button class="setting-row" data-action="${action}" ${extra}>${icon(glyph)}<span>${title}</span><small>${right}</small>${icon('right')}</button>`
  return `${pageHead('设置')}<button class="profile-card" data-go="login"><span class="avatar">${icon('user')}</span><span><strong>连接你的 B 站账号</strong><small>查看账号与登录状态</small></span>${icon('right')}</button><div class="settings-label">播放与声音</div><div class="group-list"><label class="setting-row">${icon('quality')}播放音质<select data-change="quality" aria-label="播放音质"><option>高品质</option><option>标准</option><option>无损（如提供）</option></select></label>${item('lyric-settings','lyrics','歌词与校准','跟随歌曲')}${item('timer','clock','睡眠定时','规划中')}</div><div class="settings-label">资料库与存储</div><div class="group-list">${item('open-downloads','download','下载与离线音乐',`${tracks.filter(t=>t.downloaded).length} 首`)}${item('cloud-plan','cloud','跨端曲库同步','规划中')}${item('backup','folder','导出资料库备份','规划中')}</div><div class="settings-label">外观与支持</div><div class="group-list">${item('theme','moon','外观',dark?'深色':'浅色')}${item('diagnostics','info','诊断与问题反馈')}${item('privacy','shield','隐私与数据')}</div><p class="tiny" style="text-align:center">BiliMusic · iOS 体验提案<br>演示版界面，不代表当前 App 已提供全部功能</p>`
}
function login(s) {
  return `${back('settings','设置','B 站账号')}<div class="login-center"><div class="avatar" style="margin:20px auto 0;width:60px;height:60px">${icon('source')}</div><h3>连接 B 站，继续听</h3><p>登录是可选的。你也可以先搜索、<br>播放公开音乐，整理自己的歌单。</p><div class="qr-demo" aria-label="不可扫码的原型占位图"></div><span class="badge ${s.qr==='expired'?'amber':'neutral'}">${s.qr==='expired'?'二维码已过期':s.qr==='risk'?'暂时无法获取二维码':'等待另一台设备扫码 · 演示'}</span><div class="login-instructions">1. 使用另一台设备打开哔哩哔哩 App<br>2. 扫描此处二维码并确认登录<br>3. 返回 BiliMusic 查看账号状态</div><button class="primary-button" data-action="refresh-qr">刷新二维码</button>${go('discover','暂不登录，先去听歌','text-button')}<p class="tiny">仅有这一台手机？当前尚未提供同机授权入口。<br>本页不会生成真实二维码，也不会收集账号。</p><button class="text-button" data-action="expire-qr">演示过期</button> · <button class="text-button" data-action="risk-qr">演示风控</button></div>`
}
function dock(s) {
  const t=tracks[current]
  const nav=['discover','search','library','settings']
  const tab=['playlist','import','downloads'].includes(s.view)?'library':s.view==='login'?'settings':s.view
  return `<div class="bottom-dock"><div class="mini-player"><button class="mini-main" data-go="player" aria-label="打开正在播放">${cover(t.art)}<span><strong>${t.title}</strong><small>UP ${t.artist}${s.offline?' · 离线':''}</small></span></button><button class="icon-button" data-action="toggle-play" aria-label="${playing?'暂停':'播放'}">${icon(playing?'pause':'play')}</button>${btn('next','下一首')}<div class="mini-progress"><span></span></div></div><nav class="tabs" aria-label="底部导航">${nav.map(v=>`<button class="tab ${tab===v?'active':''}" data-go="${v}" ${tab===v?'aria-current="page"':''}>${icon(v)}<span>${screens[v].title}</span></button>`).join('')}</nav></div>`
}
function sheetContent(s) {
  const sh=s.sheet
  if(!sh)return ''
  const i=Number(sh.track??current),t=tracks[i]
  let title='',body=''
  const action=(a,g,text,data='')=>`<button class="setting-row" data-action="${a}" ${data}>${icon(g)}<span>${text}</span>${icon('right')}</button>`
  switch(sh.type) {
    case 'track-menu': title=t.title;body=`<p class="tiny">UP ${t.artist} · ${t.type} · ${t.duration}</p>${action('like-track','heart',liked.has(i)?'取消喜欢':'加入我喜欢',`data-track="${i}"`)}${action('play-next','queue','下一首播放',`data-track="${i}"`)}${action('add-playlist','plus','加入歌单')}${action('download-track','download',t.downloaded?'已经离线保存':'保存到离线音乐',`data-track="${i}"`)}${action('source','source','查看音源与原视频',`data-track="${i}"`)}`;break
    case 'source': title='歌曲与音源';body=`${row(i,{more:false})}<dl class="detail-table"><dt>内容来源</dt><dd>${t.source}（演示）</dd><dt>原视频标题</dt><dd>${t.video}</dd><dt>上传者</dt><dd>UP ${t.artist}</dd><dt>歌手 / 创作者</dt><dd>暂无已核实信息，保留 UP 主署名</dd><dt>音源标识</dt><dd>演示曲目未关联真实 BV 号</dd><dt>当前播放</dt><dd>高品质 · ${t.downloaded?'本机离线副本':'在线音源'}</dd></dl>${notice('正式界面应保留完整 BV 号与“打开原视频”操作；本演示不跳转虚构链接。')}`;break
    case 'queue': title='接下来播放';body=`<div class="list-label"><span>列表循环 · ${queue.length} 首</span><button class="text-button" data-action="clear-queue">清空待播</button></div>${queue.length?queue.map((j,k)=>`<div class="track"><button class="track-main" data-action="track" data-track="${j}">${cover(tracks[j].art)}<span class="track-info"><strong>${tracks[j].title}</strong><small>${j===current?'正在播放':`UP ${tracks[j].artist}`}</small></span></button><button class="icon-button" data-action="queue-up" data-value="${k}" aria-label="上移${tracks[j].title}" ${k===0?'disabled':''}>${icon('sort')}</button><button class="icon-button" data-action="queue-remove" data-value="${k}" aria-label="移除${tracks[j].title}">${icon('close')}</button></div>`).join(''):empty('待播队列为空','在歌曲菜单中加入下一首。','queue')}`;break
    case 'match-candidate': title='核对 B 站版本';body=`<div class="notice"><span>原曲：${t.title}<br>原曲时长：${t.duration}<br>请选择可接受的演唱与版本。</span></div><label class="search-box">${icon('search')}<input data-input="candidate-query" aria-label="搜索候选音源" value="${esc(t.title)}" placeholder="输入曲名或 UP 主"></label><button class="secondary-button" data-action="candidate-search">搜索演示候选</button><div class="section-head"><h3>${sh.searched?'搜索结果':'候选音源'}</h3></div>${[0,1].map((j)=>`<button class="profile-card" data-action="confirm-candidate" data-track="${i}" style="margin-bottom:10px">${cover(t.art,'compact-player-cover')}<span><strong>${t.title} · ${j?'现场版':'原创完整版'}</strong><small>UP ${t.artist} · ${j?'05:38':t.duration}</small><small>${j?'与原曲时长不同，请留意版本':'标题与时长接近，请核对上传者'}</small></span>${icon('right')}</button>`).join('')}<p class="tiny">候选、时长和匹配说明均为演示，不表示真实搜索结果。</p>`;break
    case 'lyric-settings': title='歌词与校准';body=`<p class="tiny">歌词比声音快时向后调整；歌词慢时向前调整。</p><div class="stat-row"><div><b id="offset-${s.id}">${s.offset||'0.0'} s</b>当前歌曲偏移</div></div><div class="button-row"><button class="secondary-button" data-action="offset-back">提前 0.5 秒</button><button class="secondary-button" data-action="offset-next">延后 0.5 秒</button></div>${action('reset-offset','refresh','恢复 0 秒')}${action('lyric-match','search','手动查找歌词')}<p class="tiny">本原型仅演示校准数值，不保存到 App。</p>`;break
    case 'cloud-plan': title='跨端曲库同步';body=`${notice('后续规划 · 当前 iOS 尚未实现','cloud')}<h3>先同步歌单，再接入云端音频</h3><p class="tiny">第一步：兼容桌面歌单、收藏和删除记录。<br>第二步：接入 WebDAV，读取曲库和音频关联。<br>第三步：增加云端播放、离线保存与失败恢复。</p>${notice('云同步与 B 站登录是两套独立能力；登录 B 站不会自动同步桌面资料库。','info')}`;break
    case 'diagnostics': title='诊断与问题反馈';body=`<span class="badge neutral">演示日志 · 不对应真实运行</span><dl class="detail-table"><dt>当前状态</dt><dd>音源：离线副本 / 高品质</dd><dt>最近事件</dt><dd>14:31 已选择歌曲<br>14:31 已找到本机文件<br>14:31 开始播放</dd><dt>隐私</dt><dd>导出前应移除 Cookie、签名参数与个人路径。</dd></dl>${action('copy-demo','info','复制演示诊断摘要')}`;break
    case 'library-add': title='添加到资料库';body=`${action('open-import','import','从网易云 / QQ 音乐导入歌单')}${action('create-playlist','plus','新建空白歌单')}${action('folder','folder','从“文件”导入音频 · 规划')}`;break
    default:title=sh.title||'提示';body=`<p class="tiny">${sh.text||''}</p>`
  }
  return `<div class="sheet-backdrop" data-dismiss="true"><section class="sheet" role="dialog" aria-modal="true" aria-label="${title}" tabindex="-1"><div class="sheet-title"><h3>${title}</h3><button class="icon-button" data-action="close-sheet" aria-label="关闭弹层">${icon('close')}</button></div>${body}</section></div>`
}
function renderPhone(id) {
  const s=getState(id);s.id=id
  const isPlayer=s.view==='player'||s.view==='lyrics'
  let content=''
  switch(s.view) {
    case 'discover':content=discovery(s);break;case 'search':content=search(s);break;case 'library':content=library();break;case 'playlist':content=playlist(s);break;case 'player':case 'lyrics':content=player(s,s.view==='lyrics');break;case 'import':content=importView(s);break;case 'downloads':content=downloads(s);break;case 'settings':content=settings();break;case 'login':content=login(s);break
  }
  const importAction=s.view==='import'&&s.importStage==='review'?`<div class="sticky-action"><button class="primary-button" data-action="commit-import" ${s.selected.size?'':'disabled'}>确认导入 ${s.selected.size} 首 ${icon('arrow')}</button></div>`:''
  return `<div class="screen-caption"><strong>${screens[s.view].title}</strong><small>${screens[s.view].en}</small></div><div class="phone ${dark?'dark':''}" data-phone="${id}" aria-label="${screens[s.view].title}原型"><div class="statusbar"><span>9:41</span><span class="island"></span><span class="status-icons">${icon('signal')}${icon('wifi')}${icon('battery')}</span></div><div class="phone-body ${isPlayer?'player-body':''}">${content}</div>${importAction}${isPlayer?'':dock(s)}<div class="home-indicator"></div>${sheetContent(s)}${s.toast?`<div class="toast" role="status">${esc(s.toast)}</div>`:''}</div><p class="screen-note">${screens[s.view].note}</p>`
}
function renderAll() {
  document.body.classList.toggle('atlas',atlas)
  document.querySelector('#overview-toggle').textContent=atlas?'返回交互预览':'页面总览'
  document.querySelector('#theme-toggle').textContent=dark?'浅色预览':'深色预览'
  for (const selector of ['#screen-nav','#mobile-nav']) document.querySelector(selector).innerHTML=Object.entries(screens).map(([key,v])=>`<button class="${selector==='#screen-nav'?'nav-item ':''}${active===key?'active':''}" data-screen="${key}" aria-pressed="${active===key}">${selector==='#screen-nav'?icon(v.icon):''}${v.title}${active===key&&selector==='#screen-nav'?'<span class="nav-dot">●</span>':''}</button>`).join('')
  const peers=active==='player'||active==='lyrics'?['discover','library']:active==='library'||active==='playlist'?['player','import']:active==='import'?['playlist','downloads']:active==='settings'||active==='login'?['downloads','player']:['player','library']
  const views=atlas?Object.keys(screens):[active,...peers]
  document.querySelector('#stage').classList.toggle('all',atlas)
  document.querySelector('#stage').innerHTML=views.map((view,i)=>{const id=atlas?`atlas-${view}`:i===0?'main':`peer-${i}`;const s=getState(id);s.view=view;return `<article class="screen-spec" data-spec="${id}">${renderPhone(id)}</article>`}).join('')
}
function refresh(id,{keepScroll=true}={}) {
  const el=document.querySelector(`[data-spec="${id}"]`);if(!el)return
  const top=el.querySelector('.phone-body')?.scrollTop||0
  const oldFocus=document.activeElement
  const focusKey=oldFocus?.closest(`[data-spec="${id}"]`)?{action:oldFocus.dataset.action,track:oldFocus.dataset.track,go:oldFocus.dataset.go}:null
  el.innerHTML=renderPhone(id)
  if(keepScroll)el.querySelector('.phone-body').scrollTop=top
  if(getState(id).sheet)el.querySelector('.sheet').focus({preventScroll:true})
  else if(focusKey){const selector=focusKey.action?`[data-action="${focusKey.action}"]${focusKey.track!==undefined?`[data-track="${focusKey.track}"]`:''}`:focusKey.go?`[data-go="${focusKey.go}"]`:'';if(selector)el.querySelector(selector)?.focus({preventScroll:true})}
}
function refreshVisible(){document.querySelectorAll('[data-spec]').forEach(el=>refresh(el.dataset.spec))}
function navigate(id,view) {const s=getState(id);s.view=view;s.sheet=null;s.toast=null;refresh(id,{keepScroll:false})}
let toastTimers=new Map()
function toast(id,text) {const s=getState(id);s.toast=text;refresh(id);clearTimeout(toastTimers.get(id));toastTimers.set(id,setTimeout(()=>{s.toast=null;refresh(id)},3000))}
function showSheet(id,type,extra={}) {getState(id).sheet={type,...extra};refresh(id)}
function explain(id,title,text) {showSheet(id,'info',{title,text})}
const getImportedCount=()=>importedIndices.length
function selectScreen(view) {active=view;getState('main').view=view;renderAll();if(atlas){document.querySelector(`[data-spec="atlas-${view}"]`)?.scrollIntoView({behavior:'smooth',block:'center'})}}
document.querySelector('#overview-toggle').addEventListener('click',()=>{atlas=!atlas;renderAll()})
document.querySelector('#theme-toggle').addEventListener('click',()=>{dark=!dark;renderAll()})
document.addEventListener('click',event=>{
  const screen=event.target.closest('[data-screen]');if(screen){selectScreen(screen.dataset.screen);return}
  const phone=event.target.closest('[data-phone]');if(!phone)return
  const id=phone.dataset.phone,s=getState(id)
  if(event.target.classList.contains('sheet-backdrop')){s.sheet=null;refresh(id);return}
  const control=event.target.closest('button');if(!control||control.disabled)return
  if(control.dataset.go){if(control.dataset.go==='playlist')s.listKind=control.dataset.listKind||'night';navigate(id,control.dataset.go);return}
  const a=control.dataset.action,i=Number(control.dataset.track??s.sheet?.track??current),value=control.dataset.value
  switch(a) {
    case 'segment':s.feed=value;refresh(id,{keepScroll:false});break
    case 'chart':phone.querySelectorAll('[data-action="chart"]').forEach(el=>el.classList.toggle('active',el===control));toast(id,`已切换到${value}演示`);break
    case 'external-chart':explain(id,'外部榜单 · 后续规划','桌面端已提供网易云 / QQ 音乐榜单匹配。iOS 拟新增独立来源入口，保留 B 站原生推荐。');break
    case 'toggle-offline':s.offline=!s.offline;refresh(id);break
    case 'refresh-feed':s.batch=(s.batch||0)+1;toast(id,`已换到第 ${s.batch+1} 批演示推荐`);{const hero=phone.querySelector('.hero img');if(hero)hero.src=`assets/${s.batch%2?'sea':'night'}.svg`};break
    case 'track':current=i;playing=true;position=0;s.sheet=null;refreshVisible();toast(id,`正在播放：${tracks[i].title}（无音频演示）`);break
    case 'hero-play':current=Number(control.dataset.track||0);playing=true;position=0;navigate(id,'player');refreshVisible();break
    case 'toggle-play':playing=!playing;refreshVisible();break
    case 'prev':case 'next':current=(current+(a==='next'?1:-1)+tracks.length)%tracks.length;position=0;refreshVisible();break
    case 'like':case 'like-track':{const key=a==='like'?current:i;liked.has(key)?liked.delete(key):liked.add(key);s.sheet=null;refreshVisible();toast(id,liked.has(key)?'已加入我喜欢':'已取消喜欢');break}
    case 'mode':mode=(mode+1)%4;refreshVisible();toast(id,['顺序播放','列表循环','单曲循环','随机播放'][mode]);break
    case 'track-menu':showSheet(id,'track-menu',{track:i});break
    case 'more':showSheet(id,'library-add');break
    case 'source':showSheet(id,'source',{track:i});break
    case 'queue':showSheet(id,'queue');break
    case 'close-sheet':s.sheet=null;refresh(id);break
    case 'queue-remove':queue.splice(Number(value),1);refresh(id);break
    case 'queue-up':{const k=Number(value);if(k>0)[queue[k-1],queue[k]]=[queue[k],queue[k-1]];refresh(id);break}
    case 'clear-queue':queue=queue.filter(j=>j===current);refresh(id);toast(id,'已清空待播，保留当前歌曲');break
    case 'play-next':queue=queue.filter(j=>j!==i);queue.splice(Math.max(0,queue.indexOf(current)+1),0,i);s.sheet=null;refreshVisible();toast(id,'已加入下一首播放');break
    case 'add-playlist':s.sheet=null;toast(id,'已加入「留给夜晚的歌」（演示）');break
    case 'download-track':case 'download-current':toast(id,tracks[i].downloaded?'这首歌已离线保存':'已加入下载队列（演示）');break
    case 'route':explain(id,'音频输出','此 iPhone · 原型演示。正式实现使用系统音频输出选择器显示可用设备。');break
    case 'lyric-line':s.lyricLine=Number(value);position=46+Number(value)*24;refresh(id);break
    case 'lyric-settings':showSheet(id,'lyric-settings');break
    case 'offset-back':case 'offset-next':s.offset=Math.max(-30,Math.min(30,Number(s.offset||0)+(a==='offset-next'?.5:-.5))).toFixed(1);refresh(id);break
    case 'reset-offset':s.offset='0.0';refresh(id);break
    case 'lyric-match':explain(id,'查找歌词','正式功能保留已有的手动歌词搜索与匹配。当前歌词为演示文本，不连接歌词服务。');break
    case 'search-kind':s.searchKind=value;refresh(id);break
    case 'query-chip':s.query=value;refresh(id);break
    case 'uploader':explain(id,'UP 主空间','正式界面可打开对应的 B 站空间；演示账号没有关联真实 UID。');break
    case 'library-add':showSheet(id,'library-add');break
    case 'create-playlist':newPlaylist=true;s.sheet=null;navigate(id,'library');toast(id,'已创建「新的心情歌单」（演示）');break
    case 'open-import':navigate(id,'import');break
    case 'folder':explain(id,'从“文件”导入 · 后续规划','选取音频文件后，检查格式并复制到本机资料库。可播放格式以原生解码验证为准。本原型不会读取设备文件。');break
    case 'multi-select':s.selecting=!s.selecting;s.chosen.clear();refresh(id);break
    case 'choose-track':s.chosen.has(i)?s.chosen.delete(i):s.chosen.add(i);refresh(id);break
    case 'download-selected':toast(id,`已将 ${s.chosen.size} 首所选歌曲加入下载队列（演示）`);break
    case 'add-selected':toast(id,`已将 ${s.chosen.size} 首所选歌曲加入歌单（演示）`);break
    case 'download-all':toast(id,'已保存的歌曲会跳过，其余加入队列（演示）');break
    case 'demo-link':s.importLink='https://music.163.com/playlist?id=123456';refresh(id);break
    case 'parse-import':{const input=phone.querySelector('[data-input="import-link"]')?.value.trim();if(!input){toast(id,'请粘贴链接，或使用演示歌单');break}if(!/music\.163\.com|y\.qq\.com|^[0-9]+$/.test(input)){toast(id,'无法识别，请使用网易云 / QQ 音乐歌单链接');break}s.importStage='review';refresh(id,{keepScroll:false});break}
    case 'review-select':s.selected.has(i)?s.selected.delete(i):s.selected.add(i);refresh(id);break
    case 'select-matched':s.selected=new Set([0,1,2,3,...(s.reviewed?[4]:[]),...(s.matched?[5]:[])]);refresh(id);break
    case 'match-candidate':showSheet(id,'match-candidate',{track:i});break
    case 'candidate-search':s.sheet.searched=true;refresh(id);break
    case 'confirm-candidate':if(i===4)s.reviewed=true;if(i===5)s.matched=true;s.selected.add(i);s.sheet=null;refresh(id);toast(id,'已确认版本并选中');break
    case 'commit-import':s.importStage='done';imported=true;importedIndices=[...s.selected].sort((a,b)=>a-b);refreshVisible();refresh(id,{keepScroll:false});break
    case 'download-tab':s.downloadTab=value;refresh(id,{keepScroll:false});break
    case 'retry-download':downloadState='downloading';downloadPercent=0;refreshVisible();{const interval=setInterval(()=>{downloadPercent+=20;if(downloadPercent>=100){downloadPercent=100;downloadState='completed';tracks[2].downloaded=true;clearInterval(interval)}refreshVisible()},350)};break
    case 'open-downloads':navigate(id,'downloads');break
    case 'cloud-plan':showSheet(id,'cloud-plan');break
    case 'timer':explain(id,'睡眠定时 · 后续规划','可选 15、30、60 分钟或播完当前歌曲后停止。计时应以截止时间计算，前后台切换后重新核对。');break
    case 'backup':explain(id,'资料库备份 · 后续规划','先提供收藏、歌单与歌词偏好的版本化 JSON 备份；导入前展示条目数量和合并预览。账号凭据不进入备份。');break
    case 'theme':dark=!dark;renderAll();break
    case 'diagnostics':showSheet(id,'diagnostics');break
    case 'copy-demo':{const copy='BiliMusic iOS 设计原型：演示日志，无真实播放与账号数据。';if(navigator.clipboard?.writeText)navigator.clipboard.writeText(copy).then(()=>toast(id,'已复制演示诊断摘要')).catch(()=>toast(id,'浏览器未允许复制'));else toast(id,'当前环境不支持剪贴板');break}
    case 'privacy':explain(id,'隐私与数据','原型不发起音乐、账号或统计请求；所有演示状态仅保留在当前页面内存。实际 App 的隐私说明应以实现与申报为准。');break
    case 'refresh-qr':s.qr='waiting';refresh(id);toast(id,'已刷新二维码示意（不可扫码）');break
    case 'expire-qr':s.qr='expired';refresh(id);break
    case 'risk-qr':s.qr='risk';refresh(id);explain(id,'暂时无法获取二维码','B 站暂时限制了登录请求。请稍后重试，或暂不登录继续使用。');break
  }
})
document.addEventListener('input',event=>{
  const input=event.target,key=input.dataset.input,id=input.closest('[data-phone]')?.dataset.phone;if(!id||!key)return
  const s=getState(id)
  if(key==='query'){s.query=input.value;const q=s.query.toLowerCase().trim();const found=tracks.map((t,i)=>({t,i})).filter(({t})=>`${t.title} ${t.artist} ${t.type}`.toLowerCase().includes(q));document.getElementById(`results-${id}`).innerHTML=searchResults(s,found,q)}
  if(key==='import-link')s.importLink=input.value
  if(key==='progress'){position=Number(input.value);input.closest('.phone').querySelector('.time-current').textContent=formatTime(position)}
  if(key==='offline-search'){s.offlineQuery=input.value;document.getElementById(`offline-results-${id}`).innerHTML=offlineRows(s)}
})
document.addEventListener('change',event=>{if(event.target.dataset.change==='quality'){const id=event.target.closest('[data-phone]').dataset.phone;toast(id,`播放音质已设为${event.target.value}（演示）`)}})
document.addEventListener('keydown',event=>{
  if(event.key==='Escape'){for(const [id,s]of states)if(s.sheet){s.sheet=null;refresh(id)}}
  if(event.key==='Tab'){const sheet=event.target.closest('.sheet');if(!sheet)return;const nodes=[...sheet.querySelectorAll('button:not([disabled]),input,select,textarea,a[href]')];const first=nodes[0],last=nodes[nodes.length-1];if(event.shiftKey&&(document.activeElement===first||document.activeElement===sheet)){last?.focus();event.preventDefault()}else if(!event.shiftKey&&document.activeElement===last){first?.focus();event.preventDefault()}}
})
renderAll()
