// Switch Booster 控制页面。所有 API 都带本次启动的 token（来自 URL 的 #k=）。
const TOKEN = (location.hash.match(/k=([0-9a-f]+)/) || [])[1] || '';
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
let S = null;          // 最近一次状态
let panelOpen = false; // 节点面板
let guideExpanded = true, guideAutoCollapsed = false;

async function api(path, body) {
  const r = await fetch(path, {
    method: body ? 'POST' : 'GET',
    headers: { 'X-Token': TOKEN, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!r.ok) throw new Error(r.status);
  return r.status === 204 ? null : r.json();
}

function toast(t) {
  const el = $('toast'); el.textContent = t; el.classList.remove('hidden');
  clearTimeout(toast._t); toast._t = setTimeout(() => el.classList.add('hidden'), 2200);
}

// 与 Clash Verge 一致：<250 绿、<400 蓝、≥400 橙、超时灰
function delayCls(d) { return d ? (d.timeout ? 't' : d.ms < 250 ? 'g' : d.ms < 400 ? 'b' : 'o') : 't'; }
function delayText(d) { return d ? (d.timeout ? '超时' : d.ms + ' ms') : '未测'; }
function fmt(n, w) { return Number(n || 0).toFixed(w); }

function renderPill() {
  const on = S.phase === 'running';
  const busy = S.phase === 'starting' || S.phase === 'stopping';
  $('pill').className = 'pill' + (on ? ' on' : busy ? ' busy' : '');
  $('pillText').textContent = on ? '加速中' : S.phase === 'starting' ? '启动中' : S.phase === 'stopping' ? '恢复中' : '未开启';
}

function render() {
  renderPill();
  const c = $('content');
  if (!TOKEN) { c.innerHTML = '<div class="card"><div class="h2">请从 Switch Booster 打开这个页面</div><div class="notice">这个页面只能通过托盘图标的「打开面板」进入（地址里带本次启动的密钥）。</div></div>'; return; }
  c.innerHTML = S.phase === 'needsSubscription' ? setupCard() : mainContent();
  bind();
  renderPanel();
}

function setupCard() {
  const has = S.hasSubscription;
  let imports = '';
  if (S.clashVergeProfiles && S.clashVergeProfiles.length) {
    imports = '<div class="sep"></div><div class="small">或者从 Clash Verge 里导入 <span style="opacity:.7">（只读取已保存的订阅链接，不做别的）</span></div>' +
      S.clashVergeProfiles.map((p) => `<div class="importrow" data-act="import" data-url="${esc(p.url)}">🔗 <span>${esc(p.name)}</span></div>`).join('');
  }
  return `<div class="card">
    <div class="h2">${has ? '修改订阅' : '第一次使用，需要一个机场订阅'}</div>
    <div class="p">加速靠的是你购买的 VPN 套餐里的节点。把订阅链接贴到下面即可——它和你在 Clash Verge 里用的是同一个链接，两边各用各的，互不影响。</div>
    <input class="field" id="subInput" placeholder="https://…  机场提供的订阅链接" value="">
    <button class="btn" data-act="save">保存</button>
    <div style="margin-top:8px"><button class="link" data-act="paste">📎 粘贴剪贴板里的链接</button></div>
    ${imports}
    <p class="small" style="margin:10px 0 0">订阅链接只保存在本机 %LOCALAPPDATA%\\SwitchBooster（权限仅本人可读），不会上传到任何地方。</p>
    ${has ? '<button class="btn secondary" style="margin-top:10px;width:100%" data-act="cancel">返回，不修改</button>' : ''}
    ${S.errorText ? `<div class="small" style="color:var(--failure);margin-top:8px">${esc(S.errorText)}</div>` : ''}
  </div>
  <div class="footer"><span class="sp"></span><button class="lnk" data-act="quit">退出</button></div>`;
}

function mainContent() {
  const running = S.phase === 'running';
  const busy = S.phase === 'starting' || S.phase === 'stopping';
  let badges = `<span class="badge ${running ? 'ok' : ''}">内核 ${running ? '运行中' : '未运行'}</span>`;
  if (running) {
    badges += `<span class="badge ok">0.0.0.0:${S.port}</span>`;
    badges += `<span class="badge ${S.switchIP !== '未检测到' ? 'ok' : ''}">${S.switchIP !== '未检测到' ? 'Switch 已连接' : 'Switch 未连接'}</span>`;
    if (S.nintendoTraffic) badges += '<span class="badge ok">任天堂 CDN</span>';
  }
  let h = `<div class="badges">${badges}</div>`;
  h += `<button class="btn ${running ? 'stop' : ''} ${busy ? 'disabled' : ''}" data-act="${running ? 'stop' : 'start'}" ${busy ? 'disabled' : ''}>${running ? '■ 关闭并恢复' : busy ? (S.phase === 'starting' ? '正在开启…' : '正在恢复…') : '⚡ 一键开启加速'}</button>`;
  h += `<div class="msg">${esc(S.message)}</div>`;
  if (S.errorText) h += `<div class="errcard"><div class="h">⚠ ${esc(S.errorText)}</div><div class="p">可以点上方按钮重试；如果反复失败，请检查订阅链接是否正确、机场服务器是否可访问。</div><button class="btn secondary" data-act="edit">修改订阅</button></div>`;
  if (running) {
    h += guideExpanded ? guideCard() : guideCollapsed();
    if (S.showTroubleshoot) h += troubleshootCard();
    h += speedCard();
    h += detailsCard();
  }
  if (S.restoreLines && S.restoreLines.length) h += restoreCard();
  if (S.subscriptionUpdated) h += `<div class="small" style="display:flex;justify-content:center;gap:8px;align-items:center;margin:-4px 0 2px"><span>订阅更新于 ${esc(S.subscriptionUpdated)} 前</span><button class="lnk" data-act="update" ${busy || S.updatingSubscription ? 'disabled' : ''}>${S.updatingSubscription ? '更新中…' : '更新'}</button></div>`;
  h += '<div class="footer">';
  if (!running && !busy) h += '<button class="lnk" data-act="edit">修改订阅</button>';
  h += '<span class="sp"></span>';
  h += `<button class="lnk ${running || busy ? 'dim' : ''}" data-act="clear" ${running || busy ? 'disabled' : ''}>清除数据</button>`;
  h += '<button class="lnk" data-act="quit">退出</button></div>';
  return h;
}

function guideCard() {
  const same = S.addressUnchanged;
  return `<div class="card">
    <div class="h2">🎮 在 Switch 上设置代理 <span class="small" style="font-weight:400">只需做一次</span></div>
    <div class="small" style="color:${same ? 'var(--success)' : 'var(--orange)'};margin:-4px 0 8px">${same ? '✓ 代理地址和上次一样，Switch 上不用改' : '⚠ 首次使用或地址变了：请按下面的地址在 Switch 上填一次'}</div>
    <div class="steps">1. 设置 → 互联网 → 互联网设置 → 选择当前 Wi-Fi → 更改设置<br>2. 「代理服务器设置」改为开启<br>3. 填入下面的地址和端口<br>4. 保存 → 连接测试</div>
    <div class="ipbox"><div><label>服务器地址（这台电脑）</label><b>${esc(S.macIP || '-')}</b></div><div><label>端口</label><b>${S.port}</b></div></div>
    <p class="small" style="margin:10px 0 0">Switch 必须和这台电脑在同一个 Wi-Fi 下。关闭加速后 Switch 的连接测试会失败，属正常现象；下次开启后无需重新填写。</p>
    <p class="small" style="margin:6px 0 0">电脑的 IP 变了就要在 Switch 上重新填。想一劳永逸：在路由器里给这台电脑绑定固定 IP（DHCP 静态分配）。</p>
  </div>`;
}

function guideCollapsed() {
  return `<div class="card flat collapsed" data-act="expand"><span class="ok">✓ Switch 已连接</span><span>${esc(S.switchIP)}</span><span class="sp"></span><span class="small">代理地址 ${esc(S.macIP)}:${S.port}</span><span class="chev">›</span></div>`;
}

function troubleshootCard() {
  return `<div class="card trouble"><div class="h2" style="color:var(--orange)">? Switch 还没连上？按顺序检查</div>
  <div class="steps" style="margin:0">1. Switch 和这台电脑连的是同一个 Wi-Fi，而且不是访客网络<br>2. Switch 代理设置里的地址 = ${esc(S.macIP)}，端口 = ${S.port}<br>3. 路由器没开「AP 隔离 / 客户端隔离」（访客网络通常默认开着）<br>4. Windows 防火墙弹出的「允许访问」要点「允许」，并勾选「专用网络」</div></div>`;
}

function speedCard() {
  const pct = Math.min(1, Math.max(0, S.rateMBs / Math.max(12, S.peakRate)));
  return `<div class="card speed"><div class="top"><span>↓ Switch 实时下载</span><span>${S.connections} 条连接</span></div>
  <div><span class="num">${fmt(S.rateMBs, 2)}</span><span class="unit">MB/s</span><span class="mbps">${fmt(S.rateMbps, 1)} Mbps</span></div>
  <div style="clear:both"></div><div class="bar"><i style="width:${pct * 100}%"></i></div>
  <div class="small">${S.peakRate > 12 ? `峰值 ${fmt(S.peakRate, 1)} MB/s · ` : ''}本次累计下载 ${fmt(S.totalMB, 0)} MB</div></div>`;
}

function detailsCard() {
  const isAuto = S.currentNode === 'Auto';
  const eff = isAuto ? S.autoNode : S.currentNode;
  const d = S.delays[eff];
  const info = (S.subscriptionInfo || []).length ? `<div class="small" style="margin-top:4px;word-break:break-all">${S.subscriptionInfo.map(esc).join('  ·  ')}</div>` : '';
  return `<div class="card flat">
    <div class="row"><span class="k">节点</span><div class="picker" data-act="picker"><span class="chip">${isAuto ? 'Auto' : '手动'}</span><span class="nm" style="flex:1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(eff || '自动选择中…')}</span>${d ? `<span class="dl ${delayCls(d)}">${delayText(d)}</span>` : ''}<span class="chev" style="color:#8E8E93;font-size:11px">▾</span></div>
      <button class="iconbtn" data-act="test" title="测试所有节点的延迟">${S.testing ? '<span class="spin"></span>' : '↻'}</button></div>
    <div class="row"><span class="k">Switch IP</span><span class="v ${S.switchIP === '未检测到' ? 'dim' : ''}">${esc(S.switchIP)}</span></div>
    <div class="row"><span class="k">出口 IP</span><span class="v ${S.exitIP === '-' ? 'dim' : ''}">${esc(S.exitIP)}</span></div>
    ${info}
  </div>`;
}

function restoreCard() {
  return `<div class="card flat check"><div class="h ${S.restorePassed ? '' : 'bad'}">${S.restorePassed ? '🛡' : '⚠'} ${S.restorePassed ? '已恢复：电脑回到开启前的状态' : '自检发现未清理的项目'}</div>
  ${S.restoreLines.map((l) => `<div class="line"><b class="${l.ok ? '' : 'bad'}">${l.ok ? '✓' : '✗'}</b> ${esc(l.label)}</div>`).join('')}
  <div class="foot">本 App 不修改系统代理、DNS、路由、防火墙，也不碰 Clash Verge。</div></div>`;
}

function sortedNodes() {
  const rank = (n) => { const d = S.delays[n === 'Auto' ? S.autoNode : n]; return !d ? 2e6 : d.timeout ? 1e6 : d.ms; };
  return (S.nodeNames || []).slice().sort((a, b) => {
    if (a === 'Auto') return -1; if (b === 'Auto') return 1;
    const r = rank(a) - rank(b); return r !== 0 ? r : a.localeCompare(b);
  });
}

function renderPanel() {
  const p = $('nodePanel');
  if (!panelOpen || S.phase !== 'running') { p.classList.add('hidden'); return; }
  p.innerHTML = `<div class="ph">选择节点<span class="sp"></span><button class="btn secondary" data-act="test" style="height:24px">${S.testing ? '<span class="spin"></span>' : '⚡ 测速'}</button></div><ul>` +
    sortedNodes().map((n) => {
      const d = S.delays[n === 'Auto' ? S.autoNode : n];
      return `<li data-act="select" data-name="${esc(n)}"><span class="ck">${n === S.currentNode ? '✓' : ''}</span><span class="nm">${esc(n)}${n === 'Auto' && S.autoNode ? ` <span class="small">→ ${esc(S.autoNode)}</span>` : ''}</span><span class="dl ${delayCls(d)}">${delayText(d)}</span></li>`;
    }).join('') + '</ul>';
  p.classList.remove('hidden');
  const pk = document.querySelector('[data-act="picker"]');
  if (pk) { const r = pk.getBoundingClientRect(); p.style.left = Math.max(8, r.left) + 'px'; p.style.top = (r.bottom + 4) + 'px'; }
}

function bind() {
  $('content').querySelectorAll('[data-act]').forEach((el) => {
    el.onclick = async (e) => {
      const act = el.dataset.act;
      try {
        if (act === 'save') { const v = $('subInput').value; await api('/api/subscription', { url: v }); }
        else if (act === 'paste') {
          try { const t = await navigator.clipboard.readText(); $('subInput').value = (t || '').trim(); toast('已粘贴'); }
          catch { toast('浏览器不允许读取剪贴板，请手动 Ctrl+V 粘贴到输入框'); $('subInput').focus(); }
        }
        else if (act === 'import') { $('subInput').value = el.dataset.url; toast('已填入，点「保存」'); return; }
        else if (act === 'cancel') { await api('/api/cancel', {}); }
        else if (act === 'start') await api('/api/start', {});
        else if (act === 'stop') await api('/api/stop', {});
        else if (act === 'edit') { await api('/api/edit', {}); }
        else if (act === 'test') { await api('/api/test', {}); return; }
        else if (act === 'update') { await api('/api/update', {}); return; }
        else if (act === 'clear') { if (confirm('确认清除本 App 的全部数据？会删除保存在本机的订阅链接、节点偏好和缓存。不影响系统设置，也不影响 Clash Verge。')) await api('/api/clear', {}); else return; }
        else if (act === 'quit') { await api('/api/quit', {}); document.body.innerHTML = '<div class="card" style="margin-top:40px">已退出，可以关闭此页面。</div>'; return; }
        else if (act === 'picker') { panelOpen = !panelOpen; renderPanel(); return; }
        else if (act === 'select') { panelOpen = false; await api('/api/select', { name: el.dataset.name }); }
        else if (act === 'expand') { guideExpanded = true; render(); return; }
      } catch (err) { toast('操作失败：' + err.message); }
      S = await api('/api/state'); render();
    };
  });
  $('subInput')?.addEventListener('keydown', (e) => { if (e.key === 'Enter') document.querySelector('[data-act="save"]')?.click(); });
}

// 切到 Switch 已连接时，指引自动折叠一次
function autoCollapse() {
  if (S && S.switchIP !== '未检测到' && !guideAutoCollapsed) { guideAutoCollapsed = true; guideExpanded = false; }
  if (S && S.phase !== 'running') { guideAutoCollapsed = false; guideExpanded = true; }
}

async function tick() {
  try { S = await api('/api/state'); autoCollapse(); render(); } catch {}
  setTimeout(tick, 2000);
}
document.addEventListener('click', (e) => { if (panelOpen && !e.target.closest('.panel') && !e.target.closest('[data-act="picker"]')) { panelOpen = false; renderPanel(); } });
tick();
