// 柴柴TV phone console. Preact + htm (bundled, Apache-2.0), no build step, no CDN.
import { html, render, useState, useEffect, useCallback, useRef } from '/vendor/preact-htm.mjs';

const SESSION_KEY = 'chaichai-tv-session';
let memorySession = null;
const session = {
  get() { try { return sessionStorage.getItem(SESSION_KEY) || memorySession; } catch { return memorySession; } },
  set(v) { memorySession = v; try { sessionStorage.setItem(SESSION_KEY, v); } catch {} },
  clear() { memorySession = null; try { sessionStorage.removeItem(SESSION_KEY); } catch {} },
};

class ApiError extends Error { constructor(status, message) { super(message); this.status = status; } }

let lastInteraction = 0;
for (const ev of ['pointerdown', 'keydown', 'input']) {
  window.addEventListener(ev, e => { if (e.isTrusted) lastInteraction = Date.now(); }, { passive: true });
}

async function api(path, { method = 'GET', body, raw } = {}) {
  const headers = { authorization: 'Bearer ' + (session.get() || '') };
  if (Date.now() - lastInteraction < 8000) headers['x-interaction'] = '1';
  let payload;
  if (raw !== undefined) { payload = raw; headers['content-type'] = 'application/octet-stream'; }
  else if (body !== undefined) { payload = JSON.stringify(body); headers['content-type'] = 'application/json'; }
  let res;
  try { res = await fetch(path, { method, headers, body: payload, cache: 'no-store' }); }
  catch { throw new ApiError(0, '连接电视失败，请确认手机和电视在同一局域网'); }
  if (res.status === 204) return null;
  const text = await res.text();
  let data = {};
  try { data = text ? JSON.parse(text) : {}; } catch { data = { error: text }; }
  if (res.status === 401) { session.clear(); throw new ApiError(401, data.error || '会话已失效'); }
  if (!res.ok) throw new ApiError(res.status, data.error || ('请求失败 ' + res.status));
  return data;
}

async function pair(code) {
  let res;
  try { res = await fetch('/pair', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ code }), cache: 'no-store' }); }
  catch { throw new ApiError(0, '连接电视失败'); }
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new ApiError(res.status, data.error ?? '配对失败');
  if (typeof data.session !== 'string' || !data.session) throw new ApiError(502, '电视未返回有效会话');
  session.set(data.session);
}

function hashParams() {
  return Object.fromEntries(new URLSearchParams(location.hash.slice(1)));
}

// ------------------------------------------------------------------ toast --
let pushToast = () => {};
function Toasts() {
  const [t, setT] = useState(null);
  useEffect(() => {
    pushToast = (msg, kind = 'ok') => { setT({ msg, kind, at: Date.now() }); };
  }, []);
  useEffect(() => { if (!t) return; const id = setTimeout(() => setT(null), 3500); return () => clearTimeout(id); }, [t]);
  return t ? html`<div class="toast ${t.kind}" role="status">${t.msg}</div>` : null;
}

function useAction() {
  const [busy, setBusy] = useState(null);
  const active = useRef(false);
  const run = useCallback(async (key, fn, ok) => {
    if (active.current) return;
    active.current = true; setBusy(key);
    try { const r = await fn(); if (ok) pushToast(ok); return r; }
    catch (e) { pushToast(e.message, 'bad'); return undefined; }
    finally { active.current = false; setBusy(null); }
  }, []);
  return [busy, run];
}

// ------------------------------------------------------------------ settings --
function SettingField({ d, value, onChange }) {
  const id = 's-' + d.key;
  const help = d.help ? html`<div class="help">${d.help}</div>` : null;
  if (d.kind === 'toggle') {
    return html`<div class="setting"><label class="switch" for=${id}><span>${d.label}${d.help ? html`<br/><small class="muted">${d.help}</small>` : ''}</span>
      <input id=${id} type="checkbox" role="switch" checked=${!!value} onChange=${e => onChange(e.target.checked)} /></label></div>`;
  }
  if (d.kind === 'choice') {
    return html`<div class="setting"><label for=${id}>${d.label}</label>${help}
      <select id=${id} value=${String(value)} onChange=${e => { const o = d.options.find(o => String(o.value) === e.target.value); onChange(o ? o.value : e.target.value); }}>
        ${d.options.map(o => html`<option value=${String(o.value)}>${o.label}</option>`)}
      </select></div>`;
  }
  if (d.key === 'proxy.port') {
    return html`<div class="setting"><label for=${id}>${d.label}</label>${help}
      <input id=${id} type="number" inputmode="numeric" min=${d.min} max=${d.max} step="1" value=${value} onInput=${e => onChange(e.target.value)} /></div>`;
  }
  if (d.kind === 'number') {
    return html`<div class="setting"><label for=${id}>${d.label} <span class="muted">${value}${d.unit ? ' ' + d.unit : ''}</span></label>${help}
      <input id=${id} type="range" min=${d.min} max=${d.max} step=${d.step || 1} value=${value} onInput=${e => onChange(Number(e.target.value))} /></div>`;
  }
  if (d.kind === 'secret') {
    return html`<div class="setting"><label for=${id}>${d.label} ${d.isSet ? html`<span class="chip">已设置</span>` : ''}</label>${help}
      <input id=${id} type="password" autocomplete="off" placeholder=${d.isSet ? '保持不变' : '未设置'} value=${value ?? ''} onInput=${e => onChange(e.target.value)} /></div>`;
  }
  return html`<div class="setting"><label for=${id}>${d.label}</label>${help}
    ${d.multiline
      ? html`<textarea id=${id} rows="4" value=${value ?? ''} onInput=${e => onChange(e.target.value)}></textarea>`
      : html`<input id=${id} value=${value ?? ''} onInput=${e => onChange(e.target.value)} />`}</div>`;
}

function visible(d, values) {
  if (!d.visibleIf) return true;
  const [k, v] = d.visibleIf.split('=');
  return String(values[k]) === v;
}

function SettingsTab({ state, reload, section }) {
  const items = state.settings.items;
  const sections = state.settings.sections;
  const [sec, setSec] = useState(section || sections[0].id);
  const [draft, setDraft] = useState({});
  const [busy, run] = useAction();
  const values = Object.fromEntries(items.map(i => [i.key, i.key in draft ? draft[i.key] : i.value]));
  const dirty = Object.keys(draft).length;
  const save = () => run('save', async () => {
    const vals = Object.fromEntries(Object.entries(draft).filter(([k, v]) => !(items.find(i => i.key === k)?.kind === 'secret' && v === '')));
    await api('/api/settings', { method: 'PUT', body: { values: vals } });
    setDraft({}); await reload();
  }, '已保存到电视');
  return html`
    <div class="section-picker row">
      <select value=${sec} onChange=${e => setSec(e.target.value)} class="grow" aria-label="设置分组">
        ${sections.map(s => html`<option value=${s.id}>${s.title}</option>`)}
      </select>
    </div>
    <article>
      ${items.filter(i => i.section === sec && visible(i, values)).map(d => html`<${SettingField} key=${d.key} d=${d} value=${values[d.key]} onChange=${v => setDraft({ ...draft, [d.key]: v })} />`)}
      ${sec === 'danmaku' ? html`<p class="muted">弹幕 API 列表在「弹幕源」页管理。</p>` : null}
      ${sec === 'network' ? html`<p class="muted">mihomo 订阅、节点选择在「节点」页。</p>` : null}
      ${sec === 'subtitle' ? html`<p class="muted">字幕字体在「字体」页上传。</p>` : null}
    </article>
    <div class="row"><button disabled=${!dirty} aria-busy=${busy === 'save'} onClick=${save}>保存 ${dirty ? dirty + ' 项' : ''}</button>
      ${dirty ? html`<button class="secondary outline" onClick=${() => setDraft({})}>放弃修改</button>` : null}</div>`;
}

// ------------------------------------------------------------------ servers --
const emptyServer = { alias: '', protocol: 'http', host: '', port: 8096, path: '', username: '', password: '', note: '', iconUrl: '', trustAllCerts: false, directOnly: false, enableStrmDirectPlay: false, backupRoutes: [] };

function IconPicker({ value, onPick }) {
  const [open, setOpen] = useState(false);
  const [libs, setLibs] = useState(null);
  const [sel, setSel] = useState(null);
  const [lib, setLib] = useState(null);
  const [q, setQ] = useState('');
  const [err, setErr] = useState(null);
  const [limit, setLimit] = useState(120);
  useEffect(() => { if (open && !libs) api('/api/icons/libraries').then(r => { setLibs(r.libraries); setSel(r.libraries[0]?.url); }).catch(e => setErr(e.message)); }, [open]);
  useEffect(() => { if (!sel) return; setLib(null); setErr(null); setLimit(120);
    api('/api/icons/library?url=' + encodeURIComponent(sel)).then(setLib).catch(e => setErr(e.message)); }, [sel]);
  if (!open) return html`<button type="button" class="small secondary outline" onClick=${() => setOpen(true)}>从图标库选择</button>`;
  const t = q.trim().toLowerCase();
  const icons = lib ? lib.icons.filter(i => !t || i.name.toLowerCase().includes(t)) : [];
  return html`<details open class="icon-picker"><summary onClick=${e => { e.preventDefault(); setOpen(false); }}>图标库（点此收起）</summary>
    ${libs ? html`<select value=${sel} onChange=${e => setSel(e.target.value)} aria-label="图标库">${libs.map(l => html`<option value=${l.url}>${l.title}${l.note ? ' · ' + l.note : ''}</option>`)}</select>` : html`<p aria-busy="true">读取图标库列表</p>`}
    <input type="search" placeholder="按名称过滤" value=${q} onInput=${e => { setQ(e.target.value); setLimit(120); }} />
    ${err ? html`<p class="warn">${err}</p>` : !lib ? html`<p aria-busy="true">正在加载</p>` : html`<p class="muted">${lib.name} · ${icons.length} 个</p>
      <div class="icon-grid">${icons.slice(0, limit).map(i => html`<button type="button" class=${'icon-cell' + (i.url === value ? ' on' : '')} title=${i.name} onClick=${() => onPick(i.url)}>
        <img src=${i.url} alt="" loading="lazy" referrerpolicy="no-referrer" /><span>${i.name}</span></button>`)}</div>
      ${icons.length > limit ? html`<button type="button" class="small secondary" onClick=${() => setLimit(limit + 240)}>显示更多（还有 ${icons.length - limit} 个）</button>` : ''}`}
  </details>`;
}

function ServerForm({ initial, onDone }) {
  const [s, setS] = useState({ ...emptyServer, ...initial, password: '' });
  const [busy, run] = useAction();
  const set = (k, v) => setS({ ...s, [k]: v });
  const setRoute = (i, k, v) => set('backupRoutes', s.backupRoutes.map((r, j) => j === i ? { ...r, [k]: v } : r));
  const submit = login => run('save', async () => {
    const body = { ...s, login };
    const r = await api(initial?.id ? '/api/servers/' + encodeURIComponent(initial.id) : '/api/servers',
      { method: initial?.id ? 'PUT' : 'POST', body });
    pushToast(r.warning || (login ? '已保存并登录' : '已保存'), r.warning ? 'bad' : 'ok');
    onDone();
  });
  return html`<article>
    <header><h3>${initial?.id ? '编辑服务器' : '添加服务器'}</h3></header>
    <div class="row"><select class="grow" value=${s.protocol} onChange=${e => set('protocol', e.target.value)} aria-label="协议"><option value="http">HTTP</option><option value="https">HTTPS</option></select>
      <input class="grow" placeholder="端口" inputmode="numeric" value=${s.port} onInput=${e => set('port', e.target.value)} aria-label="端口" /></div>
    <label>服务器地址<input placeholder="192.168.1.10 或 https://emby.example.com" value=${s.host} onInput=${e => set('host', e.target.value)} autocapitalize="off" /></label>
    <label>路径（可选）<input placeholder="常用于反向代理，如 /emby" value=${s.path} onInput=${e => set('path', e.target.value)} autocapitalize="off" /></label>
    <div class="two"><label>用户名<input value=${s.username} onInput=${e => set('username', e.target.value)} autocapitalize="off" autocomplete="off" /></label>
      <label>密码 ${initial?.passwordSet ? html`<span class="chip">已设置</span>` : ''}<input type="password" placeholder=${initial?.passwordSet ? '保持不变' : ''} value=${s.password} onInput=${e => set('password', e.target.value)} autocomplete="off" /></label></div>
    <div class="two"><label>名称（可选）<input placeholder="例如：家里主服、走专线、朋友共享" value=${s.alias} onInput=${e => set('alias', e.target.value)} /></label>
      <label>图标地址（可选）<span class="row"><input class="grow" value=${s.iconUrl || ''} onInput=${e => set('iconUrl', e.target.value)} autocapitalize="off" />
        ${s.iconUrl ? html`<img class="icon-preview" src=${s.iconUrl} alt="" width="40" height="40" />` : ''}</span></label></div>
    <${IconPicker} value=${s.iconUrl} onPick=${u => set('iconUrl', u)} />
    <label>备注（可选）<input value=${s.note || ''} onInput=${e => set('note', e.target.value)} /></label>
    <label class="switch"><span>信任所有 SSL 证书（不安全）<br/><small class="muted">仅用于自签名证书</small></span><input type="checkbox" role="switch" checked=${s.trustAllCerts} onChange=${e => set('trustAllCerts', e.target.checked)} /></label>
    <label class="switch"><span>仅直连（不使用代理）</span><input type="checkbox" role="switch" checked=${s.directOnly} onChange=${e => set('directOnly', e.target.checked)} /></label>
    <label class="switch"><span>STRM 直链播放<br/><small class="muted">不清楚请不要开启</small></span><input type="checkbox" role="switch" checked=${s.enableStrmDirectPlay} onChange=${e => set('enableStrmDirectPlay', e.target.checked)} /></label>
    <details><summary>备用线路（${s.backupRoutes.length}）</summary>
      ${s.backupRoutes.map((r, i) => html`<div class="route">
        <div class="row"><input class="grow" placeholder="线路名称" value=${r.alias} onInput=${e => setRoute(i, 'alias', e.target.value)} />
          <button class="small secondary outline" onClick=${() => set('backupRoutes', s.backupRoutes.filter((_, j) => j !== i))}>删除</button></div>
        <div class="gap-top row"><select value=${r.protocol} onChange=${e => setRoute(i, 'protocol', e.target.value)}><option value="http">HTTP</option><option value="https">HTTPS</option></select>
          <input class="grow" placeholder="地址" value=${r.host} onInput=${e => setRoute(i, 'host', e.target.value)} autocapitalize="off" />
          <input class="port-field" placeholder="端口" value=${r.port} onInput=${e => setRoute(i, 'port', Number(e.target.value) || 0)} /></div>
        <div class="gap-top row"><input class="grow" placeholder="路径" value=${r.path || ''} onInput=${e => setRoute(i, 'path', e.target.value)} />
          <label class="flush switch"><span class="muted">仅直连</span><input type="checkbox" role="switch" checked=${!!r.directOnly} onChange=${e => setRoute(i, 'directOnly', e.target.checked)} /></label></div>
      </div>`)}
      <button class="small secondary" onClick=${() => set('backupRoutes', [...s.backupRoutes, { alias: '备用线路', protocol: s.protocol, host: '', port: Number(s.port), path: '', directOnly: false }])}>新增线路</button>
    </details>
    <div class="actions row"><button aria-busy=${busy === 'save'} onClick=${() => submit(true)}>保存并登录</button>
      <button class="secondary" onClick=${() => submit(false)}>仅保存</button>
      <button class="secondary outline" onClick=${onDone}>取消</button></div>
  </article>`;
}

function ServersTab({ state, reload }) {
  const [edit, setEdit] = useState(state.purpose === 'server' && !state.servers.length ? {} : null);
  const [busy, run] = useAction();
  if (edit) return html`<${ServerForm} initial=${edit} onDone=${() => { setEdit(null); reload(); }} />`;
  return html`<article><header class="row"><h3 class="grow">服务器 · ${state.servers.length}</h3><button class="small" onClick=${() => setEdit({})}>添加服务器</button></header>
    <div class="list">${state.servers.map(s => html`<div>
      <div class="meta"><strong>${s.alias || s.host}${s.active ? html`<span class="chip on">当前</span>` : ''}${!s.loggedIn ? html`<span class="chip warn">未登录</span>` : ''}</strong>
        <span class="muted">${s.displayAddress.replace(/^https?:\/\//, '')}${s.loggedIn ? ' · ' + s.username : ''}${s.backupRoutes.length ? ' · 备用 ' + s.backupRoutes.length : ''}</span></div>
      <button class="small secondary outline" aria-busy=${busy === 't' + s.id} onClick=${() => run('t' + s.id, async () => { const r = await api(`/api/servers/${encodeURIComponent(s.id)}/test`, { method: 'POST' }); pushToast(`连接成功 ${r.ms} ms · ${r.name} ${r.version}`); })}>测试</button>
      ${s.loggedIn && !s.active ? html`<button class="small secondary" onClick=${() => run('a', async () => { await api(`/api/servers/${encodeURIComponent(s.id)}/activate`, { method: 'POST' }); await reload(); }, '电视已切换')}>切换</button>` : null}
      ${s.backupRoutes.length ? html`<select class="inline-select small" aria-label="线路" value=${s.activeBackupRouteId || ''} onChange=${e => run('r', async () => { await api(`/api/servers/${encodeURIComponent(s.id)}/route`, { method: 'POST', body: { routeId: e.target.value } }); await reload(); }, '已切换线路')}>
        <option value="">主线路</option>${s.backupRoutes.map(r => html`<option value=${r.id}>${r.alias}</option>`)}</select>` : null}
      <button class="small secondary" onClick=${() => setEdit(s)}>编辑</button>
      <button class="small danger" onClick=${() => confirm(`删除「${s.alias || s.host}」？此操作无法撤销。`) && run('d', async () => { await api('/api/servers/' + encodeURIComponent(s.id), { method: 'DELETE' }); await reload(); }, '已删除')}>删除</button>
    </div>`)}</div>
    ${!state.servers.length ? html`<p class="muted">还没有保存的服务器</p>` : null}
  </article>`;
}

// ------------------------------------------------------------------ danmaku --
function DanmakuTab({ state, reload }) {
  const [list, setList] = useState(state.danmakuSources);
  const [busy, run] = useAction();
  const [q, setQ] = useState('');
  const set = (i, k, v) => setList(list.map((s, j) => j === i ? { ...s, [k]: v } : s));
  const move = (i, d) => { const l = [...list]; const [x] = l.splice(i, 1); l.splice(i + d, 0, x); setList(l); };
  return html`<article><header><h3>弹幕 API（最多 ${state.maxDanmakuSources} 个，按顺序匹配）</h3></header>
    <p class="muted">兼容弹弹play v2 接口，例如自建 danmu_api、misaka_danmu_server。官方 api.dandanplay.net 需在设置里填写 AppId / AppSecret。</p>
    ${list.map((s, i) => html`<div class="route">
      <div class="row"><input class="grow" placeholder="名称" value=${s.name} onInput=${e => set(i, 'name', e.target.value)} />
        <label class="flush switch"><span class="muted">启用</span><input type="checkbox" role="switch" checked=${s.enabled} onChange=${e => set(i, 'enabled', e.target.checked)} /></label></div>
      <input class="gap-top" placeholder="https://api.example.com" value=${s.url} onInput=${e => set(i, 'url', e.target.value)} autocapitalize="off" />
      <div class="row">${i > 0 ? html`<button class="small secondary outline" onClick=${() => move(i, -1)}>上移</button>` : null}
        ${i < list.length - 1 ? html`<button class="small secondary outline" onClick=${() => move(i, 1)}>下移</button>` : null}
        <button class="small secondary" aria-busy=${busy === 't' + i} onClick=${() => run('t' + i, async () => { const r = await api('/api/danmaku-sources/test', { method: 'POST', body: { url: s.url } }); pushToast(`连接成功 ${r.ms} ms，搜索到 ${r.results} 条`); })}>测试连接</button>
        <button class="small secondary outline" onClick=${() => setList(list.filter((_, j) => j !== i))}>删除</button></div>
    </div>`)}
    <div class="row">${list.length < state.maxDanmakuSources ? html`<button class="secondary" onClick=${() => setList([...list, { name: '', url: '', enabled: true }])}>新增弹幕 API</button>` : null}
      <button aria-busy=${busy === 's'} onClick=${() => run('s', async () => { await api('/api/danmaku-sources', { method: 'PUT', body: { sources: list } }); await reload(); }, '已保存')}>保存</button></div>
  </article>
  <article><header><h3>手动搜索弹幕</h3></header>
    <p class="muted">在电视播放器「弹幕 > 扫码搜索」后，在这里输入剧名，电视会弹出结果列表。</p>
    <div class="row"><input class="grow" placeholder="剧名，例如 进击的巨人" value=${q} onInput=${e => setQ(e.target.value)} />
      <button onClick=${() => run('q', () => api('/api/input/danmaku-search', { method: 'POST', body: { q } }), '已发送到电视')}>发送</button></div>
  </article>`;
}

// ------------------------------------------------------------------ search --
function SearchTab() {
  const [q, setQ] = useState('');
  const [url, setUrl] = useState('');
  const [busy, run] = useAction();
  return html`<article><header><h3>搜索输入</h3></header>
    <p class="muted">输入后电视会打开搜索页并直接搜索。</p>
    <form onSubmit=${e => { e.preventDefault(); run('q', () => api('/api/input/search', { method: 'POST', body: { q } }), '已发送到电视'); }}>
      <div class="row"><input class="grow" placeholder="影片名称" value=${q} onInput=${e => setQ(e.target.value)} enterkeyhint="search" /><button type="submit" aria-busy=${busy === 'q'}>搜索</button></div>
    </form></article>
    <article><header><h3>推送播放地址</h3></header>
    <p class="muted">把 http/https 视频地址（如 m3u8、mp4）推到电视直接播放。</p>
    <div class="row"><input class="grow" placeholder="https://..." value=${url} onInput=${e => setUrl(e.target.value)} autocapitalize="off" />
      <button onClick=${() => run('u', () => api('/api/play-url', { method: 'POST', body: { url } }), '电视开始播放')}>播放</button></div></article>`;
}

// ------------------------------------------------------------------ mihomo --
function NodesTab({ state, reload }) {
  const m = state.mihomo;
  const [sub, setSub] = useState('');
  const [yaml, setYaml] = useState('');
  const [groups, setGroups] = useState(null);
  const [delays, setDelays] = useState({});
  const [busy, run] = useAction();
  const [info, setInfo] = useState({ nodes: [], providers: [], hint: null });
  const load = useCallback(async () => {
    if (!m.running) { setGroups(null); return; }
    try { const r = await api('/api/mihomo/proxies'); setGroups(r.groups); setInfo({ nodes: r.nodes || [], providers: r.providers || [], hint: r.hint }); }
    catch (e) { pushToast(e.message, 'bad'); }
  }, [m.running]);
  useEffect(() => { load(); }, [load]);
  // The subscription is fetched in the background after start; poll until nodes appear.
  useEffect(() => { if (!m.running || info.nodes.length) return; const id = setTimeout(load, 3000); return () => clearTimeout(id); }, [m.running, info, load]);
  const main = groups && (groups.find(g => g.selectable && g.all.some(n => info.nodes.some(x => x.name === n.name))) || groups.find(g => g.selectable));
  // Tests every node (subscription nodes included) concurrently on the TV; 0 = timeout.
  const test = g => run('d' + g, async () => { const r = await api('/api/mihomo/delay', { method: 'POST' }); setDelays({ ...delays, ...(r.delays || {}) }); }, '测速完成');
  return html`<article><header class="row"><h3 class="grow">应用内代理</h3>${m.running ? html`<span class="chip ok">运行中</span>` : html`<span class="chip">未运行</span>`}</header>
    <p class="muted">节点只用于本应用自己的请求（媒体服务器、弹幕、字幕、Trakt 等）。不开启 VPN，不修改系统代理，不监听局域网。</p>
    ${m.error ? html`<p class="bad">${m.error}</p>` : null}
    <dl class="kv">
      <dt>核心</dt><dd>mihomo ${m.version}</dd>
      <dt>应用出口</dt><dd>${{ direct: '直连', proxy: '自定义代理', mihomo: 'mihomo 节点' }[m.netMode]}</dd>
      ${m.boundary ? html`<dt>监听</dt><dd class="mono">${m.boundary.listener}</dd>` : null}
      <dt>TUN / 局域网 / 系统代理</dt><dd>关 / 关 / 未修改</dd>
    </dl>
    <div class="row">${m.running
      ? html`<button class="secondary outline" aria-busy=${busy === 'upd'} onClick=${() => run('upd', async () => { await api('/api/mihomo/update', { method: 'POST' }); await load(); }, '订阅已更新')}>更新订阅</button>
             <button class="danger" aria-busy=${busy === 'stop'} onClick=${() => run('stop', async () => { await api('/api/mihomo/stop', { method: 'POST' }); await reload(); })}>停止</button>`
      : html`<button aria-busy=${busy === 'start'} onClick=${() => run('start', async () => { await api('/api/mihomo/start', { method: 'POST' }); await reload(); })}>启动</button>`}</div>
  </article>
  <article><header><h3>订阅</h3></header>
    <p class="muted">当前：${m.subscriptionSet ? (m.subscriptionHost || '已设置') : '未设置'}${m.source === 'yaml' ? '（正在使用自定义配置）' : ''}</p>
    <div class="row"><input class="grow" type="url" placeholder="https://.../clash 订阅地址" value=${sub} onInput=${e => setSub(e.target.value)} autocapitalize="off" />
      <button disabled=${!/^https?:\/\/./.test(sub)} aria-busy=${busy === 'sub'} onClick=${() => run('sub', async () => { await api('/api/mihomo/subscription', { method: 'POST', body: { url: sub } }); setSub(''); await reload(); }, '已保存订阅')}>保存</button></div>
  </article>
  ${groups ? html`<article><header class="row"><h3 class="grow">节点 · ${info.nodes.length}${main ? html`<br/><small class="muted">选择后用于「${main.name}」，当前：${main.now || '无'}</small>` : ''}</h3>
      ${main ? html`<button class="small secondary outline" aria-busy=${busy === 'd' + main.name} onClick=${() => test(main.name)}>测速</button>` : null}</header>
    ${info.providers.length ? html`<p class="muted">${info.providers.map(p => `${p.name}：${p.count} 个节点`).join('　')}</p>` : null}
    ${info.nodes.length === 0
      ? html`<p class="warn" aria-busy="true">${info.hint || '正在加载节点…'}</p>`
      : html`<div class="nodes">${info.nodes.map(n => { const d = delays[n.name] ?? n.delay; return html`<button class="secondary node ${main && main.now === n.name ? 'now' : ''}" type="button" disabled=${!main || !main.all.some(x => x.name === n.name)}
          onClick=${() => main && run('s', async () => { const r = await api(`/api/mihomo/group/${encodeURIComponent(main.name)}`, { method: 'PUT', body: { name: n.name } }); setGroups(r.groups); }, '已切换到 ' + n.name)}>
          ${n.name}${d > 0 ? html` <small class=${d < 300 ? 'ok' : 'warn'}>${d}ms</small>` : d === 0 ? html` <small class="bad">超时</small>` : ''}</button>`; })}</div>`}
  </article>
  <article><header><h3>策略组</h3></header><div class="list">${groups.map(g => html`<div><div class="meta"><strong>${g.name}</strong>
      <span class="muted">${g.selectable ? '手动' : '自动'} · ${g.empty ? '暂无节点' : (g.now || '无')}</span></div>
      ${g.selectable && !g.empty ? html`<select class="inline-select small" aria-label=${g.name} value=${g.now || ''} onChange=${e => run('s', async () => { const r = await api(`/api/mihomo/group/${encodeURIComponent(g.name)}`, { method: 'PUT', body: { name: e.target.value } }); setGroups(r.groups); }, '已切换')}>
        ${g.all.map(n => html`<option value=${n.name}>${n.name}</option>`)}</select>` : null}</div>`)}</div></article>` : null}
  <article><header><h3>自定义配置（高级）</h3></header>
    <p class="muted">粘贴完整 YAML。电视会强制改写入站设置：只保留带密码的本机监听，删除其他端口、监听器、TUN、DNS 监听和局域网访问，并先用 mihomo -t 校验。</p>
    <textarea class="code" placeholder="proxies: ..." value=${yaml} onInput=${e => setYaml(e.target.value)}></textarea>
    <div class="row"><button class="secondary" aria-busy=${busy === 'v'} onClick=${() => run('v', async () => { const r = await api('/api/mihomo/config', { method: 'POST', body: { yaml } }); pushToast(r.ok ? '校验通过' : '校验失败：' + (r.output || ''), r.ok ? 'ok' : 'bad'); })}>校验</button>
      <button aria-busy=${busy === 'a'} onClick=${() => confirm('用这份配置启动 mihomo？') && run('a', async () => { const r = await api('/api/mihomo/config', { method: 'POST', body: { yaml, activate: true } }); if (!r.activated) throw new Error('应用失败：' + (r.error || r.output || '')); await reload(); }, '已应用')}>校验并应用</button></div>
  </article>`;
}

// ------------------------------------------------------------------ fonts --
function FontsTab({ state, reload }) {
  const [busy, run] = useAction();
  const input = useRef();
  const upload = () => run('u', async () => {
    const f = input.current.files[0];
    if (!f) throw new Error('请选择字体文件');
    if (f.size > 40 * 1024 * 1024) throw new Error('字体文件超过 40 MB');
    await api('/api/fonts?name=' + encodeURIComponent(f.name), { method: 'POST', raw: f });
    input.current.value = ''; await reload();
  }, '已导入字体');
  return html`<article><header><h3>字幕字体</h3></header>
    <p class="muted">上传 ttf / otf / ttc 字体，ASS 特效字幕和普通字幕都会使用。上传后在「设置 > 字幕 > 字幕字体」填写文件名，或在电视的字体管理中选择。</p>
    <div class="row"><input class="grow" type="file" accept=".ttf,.otf,.ttc" ref=${input} /><button aria-busy=${busy === 'u'} onClick=${upload}>上传</button></div>
    <div class="list">${state.fonts.map(n => html`<div><div class="meta"><strong>${n}</strong></div>
      <button class="small secondary" onClick=${() => run('s', async () => { await api('/api/settings', { method: 'PUT', body: { values: { 'sub.font': n } } }); await reload(); }, '已设为字幕字体')}>使用</button>
      <button class="small secondary outline" onClick=${() => run('d', async () => { await api('/api/fonts/' + encodeURIComponent(n), { method: 'DELETE' }); await reload(); }, '已删除')}>删除</button></div>`)}</div>
    ${!state.fonts.length ? html`<p class="muted">还没有导入字体</p>` : null}
  </article>`;
}

// ------------------------------------------------------------------ sync --
function SyncTab({ state, reload }) {
  const [busy, run] = useAction();
  const fileRef = useRef();
  const last = state.webdav;
  return html`<article><header><h3>WebDAV 同步</h3></header>
    <p class="muted">地址、账号在「设置 > WebDAV 备份」。${last ? `上次${last.op === 'backup' ? '备份' : '恢复'}：${new Date(last.at).toLocaleString()}` : ''}</p>
    <div class="row"><button class="secondary" aria-busy=${busy === 't'} onClick=${() => run('t', () => api('/api/webdav/test', { method: 'POST' }), '连接成功')}>测试连接</button>
      <button aria-busy=${busy === 'b'} onClick=${() => run('b', async () => { await api('/api/webdav/backup', { method: 'POST' }); await reload(); }, '已备份')}>立即备份</button>
      <button class="secondary outline" aria-busy=${busy === 'r'} onClick=${() => run('r', async () => {
        const p = await api('/api/webdav/peek', { method: 'POST' });
        if (!confirm(`恢复 ${p.exportedAt} 的备份？包含 ${p.servers} 个服务器、${p.settings} 项设置，会覆盖电视上的同名项。`)) return;
        await api('/api/webdav/restore', { method: 'POST' }); await reload(); pushToast('已恢复');
      })}>从备份恢复</button></div>
  </article>
  <article><header><h3>本地备份文件</h3></header>
    <div class="row"><a role="button" class="secondary" href="#" onClick=${e => { e.preventDefault(); run('dl', async () => {
      const res = await fetch('/api/backup', { headers: { authorization: 'Bearer ' + session.get() } }); if (!res.ok) throw new Error('下载备份失败，请重新连接电视'); const blob = await res.blob();
      const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = 'chaichai-tv-backup.json'; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000); });
    }}>下载备份（不含密码）</a>
      <input type="file" accept=".json,application/json" ref=${fileRef} class="grow" />
      <button class="secondary outline" onClick=${() => run('up', async () => { const f = fileRef.current.files[0]; if (!f) throw new Error('请选择备份文件'); await api('/api/backup', { method: 'POST', body: JSON.parse(await f.text()) }); await reload(); }, '已导入')}>导入</button></div>
  </article>
  <article><header><h3>Trakt</h3></header>
    <p>${state.trakt.authorized ? html`已授权 ${state.trakt.username || ''}` : html`<span class="muted">未授权。先在「设置 > Trakt 同步」填写 Client ID / Secret，再在电视「设置 > Trakt 同步」页扫码授权。</span>`}</p>
    ${state.trakt.authorized ? html`<button class="secondary outline" onClick=${() => run('tl', async () => { await api('/api/trakt/logout', { method: 'POST' }); await reload(); }, '已退出授权')}>退出授权</button>` : null}
  </article>
  <article><header><h3>其他</h3></header>
    <div class="row"><button class="secondary" aria-busy=${busy === 'u'} onClick=${() => run('u', async () => { const r = await api('/api/update/check', { method: 'POST' }); if (!r.version) { pushToast(`已是最新版本 ${r.current}`); return; } if (confirm(`发现新版本 ${r.version}\n${r.notes || ''}\n\n让电视立即下载并安装？`)) { const x = await api('/api/update/install', { method: 'POST' }); pushToast(x.message); } })}>检查更新</button>
      <button class="secondary outline" onClick=${() => confirm('清除所有音轨、字幕、版本、弹幕和片头片尾记忆？') && run('m', async () => { const r = await api('/api/memory/clear', { method: 'POST' }); pushToast(`已清除 ${r.cleared} 条记忆`); })}>清除播放记忆</button></div>
  </article>`;
}

// ------------------------------------------------------------------ shell --
const TABS = [
  ['servers', '服务器'], ['settings', '设置'], ['danmaku', '弹幕'], ['search', '搜索'],
  ['nodes', '节点'], ['fonts', '字体'], ['sync', '同步'],
];
const PURPOSE_TAB = { settings: 'settings', server: 'servers', search: 'search', danmaku: 'danmaku', mihomo: 'nodes', fonts: 'fonts', webdav: 'sync', trakt: 'settings', icons: 'settings' };

function Console() {
  const [state, setState] = useState(null);
  const [error, setError] = useState(null);
  const initialTab = hashParams().tab;
  const [tab, setTab] = useState(PURPOSE_TAB[initialTab] || 'servers');
  const reload = useCallback(async () => {
    try { const s = await api('/api/state'); setState(s); setError(null); }
    catch (e) { setError(e); }
  }, []);
  useEffect(() => { reload(); }, [reload]);
  useEffect(() => { if (state && !initialTab && state.purpose && PURPOSE_TAB[state.purpose]) setTab(PURPOSE_TAB[state.purpose]); }, [state?.purpose]);
  useEffect(() => { const f = () => { if (document.visibilityState === 'visible') reload(); }; document.addEventListener('visibilitychange', f); return () => document.removeEventListener('visibilitychange', f); }, [reload]);
  if (error?.status === 401) return html`<${Gate} onPaired=${reload} message=${error.message} />`;
  if (!state) return html`<main class="boot"><p aria-busy=${!error}>${error ? error.message : '正在读取电视状态'}</p>${error ? html`<button onClick=${reload}>重试</button>` : ''}</main>`;
  const logout = async () => { try { await api('/api/session', { method: 'DELETE' }); } catch {} session.clear(); location.reload(); };
  const body = {
    servers: html`<${ServersTab} state=${state} reload=${reload} />`,
    settings: html`<${SettingsTab} state=${state} reload=${reload} section=${initialTab === 'trakt' ? 'trakt' : initialTab === 'icons' ? 'home' : undefined} />`,
    danmaku: html`<${DanmakuTab} state=${state} reload=${reload} />`,
    search: html`<${SearchTab} />`,
    nodes: html`<${NodesTab} state=${state} reload=${reload} />`,
    fonts: html`<${FontsTab} state=${state} reload=${reload} />`,
    sync: html`<${SyncTab} state=${state} reload=${reload} />`,
  }[tab];
  return html`<main>
    <header class="top"><img src="/icon.png" alt="" width="36" height="36" /><h1>柴柴TV<small>手机控制</small></h1><button class="small ghost" onClick=${() => confirm('断开这台手机？之后需要重新扫码。') && logout()}>断开</button></header>
    ${error ? html`<p class="bad">状态未更新：${error.message}</p>` : null}
    ${body}
    <nav class="tabs" aria-label="分类">${TABS.map(([id, label]) => html`<button aria-current=${tab === id ? 'page' : undefined} onClick=${() => { setTab(id); window.scrollTo(0, 0); }}>${label}</button>`)}</nav>
  </main>`;
}

function Gate({ onPaired, message }) {
  const [msg, setMsg] = useState(message || null);
  const [busy, setBusy] = useState(false);
  const attempt = useCallback(async () => {
    const code = hashParams().pair;
    if (!code) { setMsg(message || '请用手机扫描电视上的二维码'); return; }
    const tab = hashParams().tab;
    setBusy(true);
    try { await pair(code); history.replaceState(null, '', location.pathname + (tab ? '#tab=' + encodeURIComponent(tab) : '')); await onPaired(); }
    catch (e) { setMsg(e.message); }
    finally { setBusy(false); }
  }, [onPaired, message]);
  useEffect(() => { attempt(); const f = () => attempt(); window.addEventListener('hashchange', f); return () => window.removeEventListener('hashchange', f); }, [attempt]);
  return html`<main class="boot"><article class="pair-card"><img class="brand-mark" src="/icon.png" alt="柴柴TV" width="88" height="88" /><h3>柴柴TV 手机控制</h3><p aria-busy=${busy}>${busy ? '正在配对' : msg}</p>
    <p class="muted">在电视上打开「设置 › 手机控制」，<br/>或点任何「扫码」按钮，再用手机相机扫描。</p></article></main>`;
}

function App() {
  const [ready, setReady] = useState(!!session.get() && !hashParams().pair);
  if (!ready) return html`<${Gate} onPaired=${() => setReady(true)} />`;
  return html`<${Console} />`;
}

render(html`<${App} /><${Toasts} />`, document.getElementById('app'));
