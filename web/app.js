/* Wall Dashboard page logic (kept out of index.html so the page can forbid inline scripts). */
{
const $ = id => document.getElementById(id);
const stage = $('stage');
const NATIVE = location.protocol === 'wall:';       // inside the Wall Dashboard Mac app: data is pushed in by the app
const LIVE = NATIVE || location.protocol === 'file:'; // running from the Mac: real data; anywhere else: sample data
if (LIVE || /[?&]tv\b/.test(location.search)) document.body.classList.add(/[?&]tv\b/.test(location.search) ? 'tv' : 'live');
if (LIVE) $('note').hidden = true;
const post = msg => { try { webkit.messageHandlers.wall.postMessage(msg); } catch (e) { /* not in the app */ } };

const DAYS = ['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
const MONTHS = ['January','February','March','April','May','June','July','August','September','October','November','December'];
const startOfDay = d => new Date(d.getFullYear(), d.getMonth(), d.getDate());
const addDays = (d, n) => new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);
const H24 = () => !!(window.WALL_SETTINGS || {}).h24;
const fmt = d => H24() ? {t: `${String(d.getHours()).padStart(2,'0')}:${String(d.getMinutes()).padStart(2,'0')}`, ap: ''}
  : {t: `${d.getHours()%12||12}:${String(d.getMinutes()).padStart(2,'0')}`, ap: d.getHours()<12?'AM':'PM'};
const fmtT = d => { const {t, ap} = fmt(d); return ap ? `${t} ${ap}` : t; };
const rel = ms => { const m = Math.round(ms/60000); if (m < 60) return `in ${m} min`; const h = Math.floor(m/60), r = m%60; return r ? `in ${h}h ${r}m` : `in ${h}h`; };
const esc = s => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

/* ---------- weather glyphs ---------- */
const CLOUD = '<path d="M28 78h46a16 16 0 0 0 0-32 22 22 0 0 0-42-6 18 18 0 0 0-4 38z" fill="var(--soft)"/>';
const SUN = '<g stroke="var(--sun)" stroke-width="5" stroke-linecap="round">' +
  [0,45,90,135,180,225,270,315].map(a => `<line x1="50" y1="9" x2="50" y2="17" transform="rotate(${a} 50 50)"/>`).join('') +
  '</g><circle cx="50" cy="50" r="19" fill="var(--sun)"/>';
const MOON = '<path d="M60 20a30 30 0 1 0 22 46A24 24 0 0 1 60 20z" fill="var(--soft)"/>';
const UPCLOUD = `<g transform="translate(0 -12)">${CLOUD}</g>`;
const glyph = c => {
  const body = {
    sun: SUN, moon: MOON, cloud: CLOUD,
    partly: `<g transform="translate(-6 -10) scale(.78)">${SUN}</g><g transform="translate(6 6)">${CLOUD}</g>`,
    moonpartly: `<g transform="translate(-4 -10) scale(.78)">${MOON}</g><g transform="translate(6 6)">${CLOUD}</g>`,
    rain: UPCLOUD + '<g stroke="var(--rain)" stroke-width="5" stroke-linecap="round">' +
          [36,52,68].map(x => `<line x1="${x}" y1="76" x2="${x-5}" y2="92"/>`).join('') + '</g>',
    snow: UPCLOUD + '<g fill="var(--ink)">' +
          [[36,80],[52,88],[68,80],[44,96],[60,96]].map(([x,y]) => `<circle cx="${x}" cy="${y}" r="4"/>`).join('') + '</g>',
    storm: UPCLOUD + '<path d="M54 70 40 90h11l-5 14 18-22H53l6-12z" fill="var(--sun)"/>'
  }[c] || CLOUD;
  return `<svg viewBox="0 0 100 100" aria-hidden="true">${body}</svg>`;
};
// WMO weather codes (Open-Meteo) -> glyph and words
const wmo = (c, day = true) => {
  const [g, t] = c === 0 ? ['sun','Clear'] : c === 1 ? ['partly','Mostly clear'] : c === 2 ? ['partly','Partly cloudy']
    : c === 3 ? ['cloud','Cloudy'] : c <= 48 ? ['cloud','Fog'] : c <= 57 ? ['rain','Drizzle'] : c <= 67 ? ['rain','Rain']
    : c <= 77 ? ['snow','Snow'] : c <= 82 ? ['rain','Showers'] : c <= 86 ? ['snow','Snow showers'] : ['storm','Thunderstorms'];
  return [day ? g : ({sun:'moon', partly:'moonpartly'}[g] || g), t];
};

/* ---------- sample data, used only in the online preview ---------- */
const SAMPLE_EVENTS = [
  [0,'10:00','Brunch with the neighbors'],[0,'14:00','Grocery pickup'],[0,'16:30','Piano lesson'],[0,'18:30','Family movie night'],
  [1,'07:15','School drop-off'],[1,'17:30','Soccer practice'],[1,'19:00','Trash and recycling out'],
  [3,'12:00','Half day'],[4,'15:00','Thanksgiving dinner'],[8,'09:00','Dentist'],[11,'18:00','Date night'],[15,'10:00','Car service']
].map(([d, hm, n], i) => { const [h, m] = hm.split(':').map(Number); const s = addDays(startOfDay(new Date()), d); s.setHours(h, m); return {n, start: s, end: new Date(+s + 36e5), allDay: false, c: ['#7cc4f5','#f691b2','#ffb347','#8fd694'][i % 4]}; });
const SAMPLE_WX = { now: {c:'partly', t:41, txt:'Partly cloudy'}, h:47, l:33,
  days: [{c:'sun',h:49,l:31},{c:'cloud',h:45,l:36},{c:'rain',h:43,l:38},{c:'partly',h:51,l:34},{c:'snow',h:36,l:27}] };

const sampleSpark = (n, drift) => Array.from({length: 78}, (_, i) => n * (1 + drift * i / 78 + Math.sin(i / 5 + n) * 0.002));
if (!LIVE) window.STOCKS = {at: Date.now() / 1000, pct: true, quotes: [
  {s: '^GSPC', name: 'S&P 500', price: 6912.4, prev: 6880.1, open: true, spark: sampleSpark(6880, 0.0047)},
  {s: '^DJI', name: 'Dow Jones Industrial Average', price: 48120.5, prev: 48310.2, open: true, spark: sampleSpark(48310, -0.004)},
  {s: 'AAPL', name: 'Apple Inc.', price: 254.31, prev: 251.2, open: true, spark: sampleSpark(251.2, 0.012)},
  {s: 'MSFT', name: 'Microsoft Corporation', price: 512.77, prev: 515.9, open: true, spark: sampleSpark(515.9, -0.006)}]};

if (!LIVE) window.CARS = {at: Date.now() / 1000, cars: [
  {name: 'Model Y', level: 78, range: 241, unit: 'mi', charging: 'Charging', mins: 95, limit: 90, at: Date.now() / 1000 - 120},
  {name: 'Model 3', level: 42, range: 128, unit: 'mi', charging: 'Disconnected', mins: 0, limit: 80, at: Date.now() / 1000 - 3 * 3600, state: 'asleep'}]};

/* ---------- data state ---------- */
let events = LIVE ? null : SAMPLE_EVENTS;   // null = calendar not loaded yet
let wx = LIVE ? null : SAMPLE_WX;
let wxAt = null, calAt = null, gcalError = null;

function readData(){
  if (window.WEATHER && WEATHER.current && WEATHER.daily){
    const W = WEATHER, d = W.daily, [g, txt] = wmo(W.current.weather_code, W.current.is_day !== 0);
    wx = { now: {c: g, t: Math.round(W.current.temperature_2m), txt}, h: Math.round(d.temperature_2m_max[0]), l: Math.round(d.temperature_2m_min[0]),
      days: d.time.slice(1, 6).map((_, i) => ({c: wmo(d.weather_code[i+1])[0], h: Math.round(d.temperature_2m_max[i+1]), l: Math.round(d.temperature_2m_min[i+1])})) };
    wxAt = window.WEATHER_AT ? new Date(WEATHER_AT * 1000) : null;
  }
  const now = new Date();
  const from = new Date(Math.min(+addDays(startOfDay(now), -1), +new Date(now.getFullYear(), now.getMonth(), 1)));
  const to = new Date(Math.max(+addDays(startOfDay(now), 3), +new Date(now.getFullYear(), now.getMonth()+1, 1)));
  let list = null, stamps = [];
  if (Array.isArray(window.ICS_FEEDS) && window.ICAL && window.WallEvents){
    list = WallEvents.expand(ICS_FEEDS, from, to);
    if (window.CALENDAR_AT) stamps.push(CALENDAR_AT);
  }
  gcalError = null;
  if (window.GCAL && Array.isArray(GCAL.events)){
    const day = s => { const [y, m, d] = s.split('-').map(Number); return new Date(y, m - 1, d); };
    const g = GCAL.events.map(e => ({ n: e.n, allDay: !!e.a, start: e.a ? day(e.s) : new Date(e.s), end: e.a ? day(e.e) : new Date(e.e),
      c: /^#[0-9a-f]{3,8}$/i.test(e.c || '') ? e.c : null }));
    list = (list || []).concat(g);
    if (GCAL.at) stamps.push(GCAL.at);
    gcalError = GCAL.error || null;
  }
  if (list){
    const seen = new Set();
    events = list.filter(e => { const k = e.n + '|' + (+e.start) + '|' + e.allDay; if (seen.has(k)) return false; seen.add(k); return true; })
                 .sort((a, b) => (b.allDay - a.allDay) || (a.start - b.start));
    calAt = stamps.length ? new Date(Math.min(...stamps) * 1000) : null;
  }
}

const onDay = (e, d0) => { const d1 = addDays(d0, 1); return e.start < d1 && (e.end > d0 || (+e.end === +e.start && e.start >= d0)); };

/* ============================================================================
   WIDGETS. Each type: name, blurb, min size and default size (grid units), modes [id, designW, designH],
   the panel class and inner HTML, and render(panel, now, inst). The panel is laid out at its design size
   and zoomed to fit, so default sizes look exactly as designed. To add a widget, add an entry here.
   ============================================================================ */
const q = (el, s) => el.querySelector(s);
const TYPES = {
  clock: {
    name: 'Clock', blurb: 'Time and date', maxK: 3, min: [8, 5], size: [24, 13], modes: [['full', 818, 385]], cls: 'clock',
    html: '<div class="time num"><span class="hh"></span><span class="colon">:</span><span class="mm"></span><span class="ap"></span></div><div class="date"></div>',
    render(el, now){
      const {t, ap} = fmt(now), [h, mm] = t.split(':');
      q(el, '.hh').textContent = h; q(el, '.mm').textContent = mm; q(el, '.ap').textContent = ap;
      q(el, '.date').textContent = `${DAYS[now.getDay()]}, ${MONTHS[now.getMonth()]} ${now.getDate()}`;
    }
  },

  weather: {
    name: 'Weather', blurb: 'Now and the next 5 days', maxK: 1.6, min: [10, 5], size: [24, 13], modes: [['full', 818, 385], ['wide', 1400, 215], ['tall', 460, 560], ['compact', 818, 215]], cls: 'wx',
    // keep the forecast unless it would get too small to read from across the room
    pref: 0.72, minK: {full: 0.8, wide: 0.8, tall: 0.8},
    html: '<div class="now"><div class="g0"></div><div class="temp num"></div><div><div class="cond"></div><div class="hl"></div></div></div><div class="days"></div>',
    render(el, now){
      if (!wx){ q(el, '.temp').textContent = '–'; q(el, '.cond').textContent = 'Waiting for weather'; q(el, '.hl').textContent = ''; q(el, '.days').innerHTML = ''; q(el, '.g0').innerHTML = ''; return; }
      q(el, '.g0').innerHTML = glyph(wx.now.c);
      q(el, '.temp').textContent = wx.now.t + '°';
      q(el, '.cond').textContent = wx.now.txt;
      const stale = wxAt && now - wxAt > 3 * 36e5;
      q(el, '.hl').innerHTML = stale ? `<span class="stale">Not updated since ${fmtT(wxAt)}</span>` : `High ${wx.h}° · Low ${wx.l}°`;
      const today = now.getDay();
      q(el, '.days').innerHTML = wx.days.map((f, i) => `
        <div class="day"><div class="dn">${DAYS[(today+i+1)%7].slice(0,3)}</div>
        <div class="dg">${glyph(f.c)}</div>
        <div class="dt num">${f.h}°<i>${f.l}°</i></div></div>`).join('');
    }
  },

  events: {
    name: 'Today and tomorrow', blurb: 'Your calendar events', maxK: 1.15, min: [10, 7], size: [34, 15],
    modes: [['two', 1177, 451], ['stacked', 560, 820], ['today', 560, 451]], cls: 'agenda',
    html: '<div><div class="label todayl">Today</div><div class="today"></div></div><div class="tomcol"><div class="label toml">Tomorrow</div><div class="tom"></div></div>',
    render(el, now, inst){
      const d0 = startOfDay(now), d1 = addDays(d0, 1);
      q(el, '.toml').textContent = DAYS[d1.getDay()];
      if (!events){
        q(el, '.today').innerHTML = `<div class="empty">${window.NO_CALENDAR ? 'No calendar connected (menu bar > Settings)' : 'Waiting for calendar'}</div>`;
        q(el, '.tom').innerHTML = ''; return;
      }
      // how many rows fit: panel padding 96, label 48, a row ~96
      const innerH = inst.h_px / inst.k - 96;
      const perDay = inst.mode === 'stacked' ? Math.floor((innerH - 2 * 48 - 26) / 2 / 96) : Math.floor((innerH - 48) / 96);
      const max = clamp(perDay, 1, 10);
      const nextEv = events.find(e => !e.allDay && e.start > now);
      const t = dayList(d0, now, nextEv, true, max), m = dayList(d1, now, nextEv, false, max);
      q(el, '.today').innerHTML = t.any ? t.rows.map(e => evRow(e, now, d0, nextEv)).join('') : '<div class="empty">Nothing else today</div>';
      q(el, '.tom').innerHTML = m.any ? m.rows.map(e => evRow(e, now, d1, nextEv)).join('') : '<div class="empty">Nothing planned</div>';
      const stale = calAt && now - calAt > 3 * 36e5;
      q(el, '.todayl').innerHTML = gcalError === 'signin' ? 'Today <span class="stale">· Google Calendar needs you to sign in again</span>'
        : stale ? `Today <span class="stale">· calendar not updated since ${fmtT(calAt)}</span>` : 'Today';
    }
  },

  month: {
    name: 'Month', blurb: 'This month, with event dots', maxK: 1.6, min: [8, 8], size: [14, 15], modes: [['full', 459, 451]], cls: 'month',
    html: '<div class="mh"><b class="mname"></b><span class="myear"></span></div><div class="grid"></div>',
    render(el, now){
      const y = now.getFullYear(), m = now.getMonth();
      const first = new Date(y, m, 1).getDay(), len = new Date(y, m+1, 0).getDate();
      const marked = new Set();
      if (events) for (let d = 1; d <= len; d++) if (events.some(e => onDay(e, new Date(y, m, d)))) marked.add(d);
      q(el, '.mname').textContent = MONTHS[m];
      q(el, '.myear').textContent = y;
      let html = ['S','M','T','W','T','F','S'].map(d => `<div class="wd">${d}</div>`).join('');
      for (let i = 0; i < first; i++) html += '<div></div>';
      for (let d = 1; d <= len; d++){
        const dow = (first + d - 1) % 7;
        const cls = [d === now.getDate() ? 'today' : '', d < now.getDate() ? 'gone' : '', marked.has(d) ? 'has' : '', dow === 0 || dow === 6 ? 'we' : ''].join(' ');
        html += `<div class="c num ${cls}">${d}</div>`;
      }
      q(el, '.grid').innerHTML = html;
    }
  },

  stocks: {
    name: 'Stocks', blurb: 'Prices from Yahoo Finance', maxK: 1.3, min: [9, 7], size: [14, 15],
    modes: [['full', 560, 451], ['narrow', 380, 451]], cls: 'stocks',
    html: '<div class="sh"><div class="label">Stocks</div><div class="mk"></div></div><div class="rows"></div>',
    render(el, now, inst){
      const S = window.STOCKS || {quotes: []}, list = S.quotes || [];
      if (!list.length){ q(el, '.rows').innerHTML = '<div class="empty">Add symbols in Settings</div>'; q(el, '.mk').textContent = ''; return; }
      const fit = clamp(Math.floor((inst.h_px / inst.k - 96 - 48) / 84), 1, 12);
      const at = S.at ? new Date(S.at * 1000) : null;
      const anyOpen = list.some(x => x.open);
      q(el, '.mk').innerHTML = at && anyOpen && now - at > 2 * 36e5 ? `<span class="stale">Not updated since ${fmtT(at)}</span>`
        : list.some(x => !x.missing) && !anyOpen ? 'Market closed' : '';
      q(el, '.rows').innerHTML = list.slice(0, fit).map(x => stockRow(x, S.pct !== false)).join('');
    }
  },

  cars: {
    name: 'Tesla', blurb: 'Battery and charging, from Tessie', maxK: 1.5, min: [9, 6], size: [24, 13],
    modes: [['side', 818, 385], ['rows', 459, 451], ['mini', 460, 230]], cls: 'cars',
    html: '<div class="cl"></div>',
    render(el, now, inst){
      const C = window.CARS || {}, list = C.cars || [];
      const empty = t => { q(el, '.cl').innerHTML = `<div class="empty">${t}</div>`; };
      if (C.noToken) return empty('Connect Tessie in Settings (menu bar > Settings > Tesla)');
      if (!list.length) return empty(C.error ? esc(C.error) : 'Waiting for Tessie');
      const fit = inst.mode === 'mini' ? clamp(Math.floor((inst.h_px / inst.k - 44 + 12) / 98), 1, 6) : inst.mode === 'rows' ? clamp(Math.floor((inst.h_px / inst.k - 96 + 34) / 150), 1, 6) : 3;
      el.style.setProperty('--n', Math.min(list.length, fit));
      q(el, '.cl').innerHTML = list.slice(0, fit).map(c => carCard(c, now)).join('');
    }
  },
};

const BOLT = '<svg viewBox="0 0 20 24" aria-hidden="true"><path d="M12 0 1 14h7l-2 10 11-14h-7z" fill="var(--up)"/></svg>';
function carCard(c, now){
  const lvl = clamp(Math.round(c.level), 0, 100);
  const charging = c.charging === 'Charging' || c.charging === 'Starting';
  const parts = c.range != null ? [`${Math.round(c.range).toLocaleString()} ${c.unit || 'mi'}`] : [];
  let st = '';   // charge status, shown in green while charging
  if (charging) st = c.mins > 0 ? `Full by ${fmtT(new Date(+now + c.mins * 6e4))}` : 'Charging';
  else if (c.charging === 'Complete') parts.push('Done charging');
  else if (c.charging && c.charging !== 'Disconnected') parts.push('Plugged in');
  const asleep = /^asleep$/i.test(c.state || '');
  if (asleep && !charging) parts.push('Asleep');
  const age = c.at && !asleep && !charging ? (now - c.at * 1000) / 6e4 : 0;
  const ago = age > 30 ? `<span class="ago">${parts.length ? '· ' : ''}${age < 90 ? Math.round(age) + ' min' : age < 36 * 60 ? Math.round(age / 60) + ' h' : Math.round(age / 1440) + ' days'} ago</span>` : '';
  const text = st ? `<span><b class="on">${esc(st)}</b>${parts.length ? ' · ' + esc(parts.join(' · ')) : ''}</span>`
    : parts.length ? `<span>${esc(parts.join(' · '))}</span>` : '';
  const cls = (lvl < 20 ? 'crit' : lvl < 40 ? 'low' : '') + (charging ? ' charging' : '');
  return `<div class="car${charging ? ' is-charging' : ''}"><div class="cn">${esc(c.name)}</div><div class="cp num">${charging ? `<span class="bolt">${BOLT}</span>` : ''}${lvl}<small>%</small></div>
    <div class="bar"><i class="${cls}" style="width:${lvl}%"></i>${c.limit > 0 && c.limit < 100 ? `<b style="left:${c.limit}%" title="Charge limit"></b>` : ''}</div>
    <div class="cs">${text}${ago}</div></div>`;
}

const money = v => v.toLocaleString('en-US', {minimumFractionDigits: 2, maximumFractionDigits: 2});
function sparkSvg(pts, prev, up){
  if (!pts || pts.length < 2) return '<svg class="spark"></svg>';
  const lo = Math.min(prev, ...pts), hi = Math.max(prev, ...pts), span = hi - lo || 1;
  const X = i => (i / (pts.length - 1) * 100).toFixed(2), Y = v => (46 - (v - lo) / span * 44).toFixed(2);
  return `<svg class="spark" viewBox="0 0 100 48" preserveAspectRatio="none" aria-hidden="true">
    <line x1="0" x2="100" y1="${Y(prev)}" y2="${Y(prev)}" stroke="var(--mute)" stroke-width="1.5" stroke-dasharray="2 4" vector-effect="non-scaling-stroke"/>
    <polyline points="${pts.map((v, i) => X(i) + ',' + Y(v)).join(' ')}" fill="none" stroke="var(${up ? '--up' : '--down'})" stroke-width="3" stroke-linejoin="round" stroke-linecap="round" vector-effect="non-scaling-stroke"/></svg>`;
}
const INDEX_NAMES = {'^GSPC': 'S&P 500', '^DJI': 'Dow', '^IXIC': 'Nasdaq', '^RUT': 'Russell 2000', '^VIX': 'VIX', '^NDX': 'Nasdaq 100', '^FTSE': 'FTSE 100', '^N225': 'Nikkei 225'};
function stockRow(x, pct){
  const idx = x.s.startsWith('^');
  if (idx && INDEX_NAMES[x.s]) x = {...x, name: INDEX_NAMES[x.s]};
  if (x.missing) return `<div class="sr gone"><div class="sn"><b>${esc(x.s)}</b><span>${x.unknown ? 'Unknown symbol' : 'Waiting for prices'}</span></div><div></div><div class="sp"><div class="pr num">–</div></div></div>`;
  const d = x.price - x.prev, p = x.prev ? d / x.prev * 100 : 0, up = d >= 0;
  const sign = d > 0 ? '+' : d < 0 ? '−' : '';
  const chg = pct ? `${sign}${Math.abs(p).toFixed(2)}%` : `${sign}${money(Math.abs(d))}`;
  return `<div class="sr"><div class="sn"><b>${esc(idx ? x.name : x.s)}</b><span>${esc(idx ? x.s.slice(1) : x.name)}</span></div>
    ${sparkSvg(x.spark, x.prev, up)}
    <div class="sp"><div class="pr num">${money(x.price)}</div><div class="chg num ${d > 0 ? 'up' : d < 0 ? 'down' : 'flat'}" title="Click to switch between percent and points">${chg}</div></div></div>`;
}

function evRow(e, now, d0, nextEv){
  let label, chip = '', cls = '';
  if (e.allDay) label = 'All day';
  else if (e.start < d0) label = `Until ${fmtT(e.end)}`;
  else label = fmtT(e.start);
  if (!e.allDay){
    if (e.end <= now && e.end > e.start || (+e.end === +e.start && e.start < now)) cls = 'past';
    else if (e.start <= now && now < e.end){ cls = 'next'; chip = '<span class="in now">Now</span>'; }
    else if (e === nextEv){ cls = 'next'; chip = `<span class="in">${rel(e.start - now)}</span>`; }
  }
  const dot = e.c ? `<span class="dot" style="background:${e.c}"></span>` : '';
  return `<div class="ev ${cls}"><div class="et">${dot}${label}${chip}</div><div class="en">${esc(e.n)}</div></div>`;
}

function dayList(d0, now, nextEv, isToday, max){
  const all = events.filter(e => onDay(e, d0));
  const allDay = all.filter(e => e.allDay), timed = all.filter(e => !e.allDay).sort((a, b) => a.start - b.start);
  let pick = timed;
  if (isToday){
    const done = timed.filter(e => e.end <= now && e.end > e.start || (+e.end === +e.start && e.start < now));
    const rest = timed.filter(e => !done.includes(e));
    pick = !rest.length ? [] : allDay.length + rest.length < max ? [...done.slice(-1), ...rest] : rest;
  }
  return { rows: [...allDay, ...pick].slice(0, max), any: allDay.length + pick.length > 0 };
}

/* ============================================================================
   LAYOUT: 48 x 28 grid inside the stage margins (120px sides, 100px top/bottom), 44px gaps.
   ============================================================================ */
const G = {cols: 48, rows: 28, x0: 120, y0: 100, W: 1680, H: 880, gap: 44};
const UW = (G.W + G.gap) / G.cols, UH = (G.H + G.gap) / G.rows;
$('dots').style.backgroundSize = `${UW}px ${UH}px`;
const box = l => ({left: G.x0 + l.x * UW, top: G.y0 + l.y * UH, width: l.w * UW - G.gap, height: l.h * UH - G.gap});
const PRESETS = window.WALL_PRESETS || {};
const DEFAULT_LAYOUT = (PRESETS.current || {widgets: []}).widgets;
const overlaps = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

let layout = [];         // widget instances: {id, type, x, y, w, h, el, mode, k, h_px}
let appliedKey = null;   // JSON of the layout last applied from settings

const serial = () => layout.map(({id, type, x, y, w, h}) => ({id, type, x, y, w, h}));
const fits = (c, skip) => c.x >= 0 && c.y >= 0 && c.x + c.w <= G.cols && c.y + c.h <= G.rows
  && !layout.some(o => o !== skip && overlaps(c, o));

function buildLayout(list){
  for (const inst of layout) inst.el.remove();
  layout = [];
  for (const l of list || []){
    if (!TYPES[l.type]) continue;
    const inst = {id: l.id || l.type + '-' + Math.random().toString(36).slice(2, 7), type: l.type,
      x: l.x | 0, y: l.y | 0, w: Math.max(l.w | 0, TYPES[l.type].min[0]), h: Math.max(l.h | 0, TYPES[l.type].min[1])};
    if (!fits(inst)) continue;   // skip anything that overlaps or is off the grid
    mount(inst);
  }
  renderAll();
}

function mount(inst){
  const T = TYPES[inst.type];
  const slot = document.createElement('div');
  slot.className = 'slot';
  slot.innerHTML = `<section class="p ${T.cls}">${T.html}</section><button type="button" class="x" title="Remove ${esc(T.name)}" aria-label="Remove ${esc(T.name)}">×</button><div class="rz" title="Drag to resize"></div><div class="sz"></div>`;
  inst.el = slot;
  layout.push(inst);
  stage.insertBefore(slot, $('ghost'));
  place(inst);
  wireEdit(inst);
}

/* Position a widget and choose the mode/zoom that best fits its size. */
function place(inst){
  const T = TYPES[inst.type], r = box(inst);
  Object.assign(inst.el.style, {left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'});
  // text never grows past maxK: extra room goes to more content (e.g. more event rows) instead
  const ks = T.modes.map(([id, w, h]) => [id, Math.min(r.width / w, r.height / h, T.maxK || 3)]);
  const best = Math.max(...ks.map(k => k[1]));
  // first (richest) mode that's nearly as big as the biggest and, if the type says so, still readable
  const minK = T.minK || {};
  const [mode, k0] = ks.find(([id, k]) => k >= best * (T.pref || 0.8) && k >= (minK[id] || 0)) || ks.find(k => k[1] === best);
  const k = clamp(k0, 0.4, 3);
  Object.assign(inst, {mode, k, h_px: r.height});
  const p = inst.el.firstElementChild;
  p.className = `p ${T.cls} m-${mode}` + (r.width / r.height > 2.8 ? ' wide' : '');
  p.style.zoom = k;
  p.style.width = r.width / k + 'px';
  p.style.height = r.height / k + 'px';
  q(inst.el, '.sz').textContent = `${inst.w} × ${inst.h}`;
}

function renderInst(inst, now = new Date()){
  try { TYPES[inst.type].render(inst.el.firstElementChild, now, inst); } catch (e) { console.warn(inst.type, e); }
}
function renderAll(now = new Date()){ for (const inst of layout) renderInst(inst, now); }

function applySettingsLayout(){
  const l = (window.WALL_SETTINGS || {}).layout;
  const list = Array.isArray(l) && l.length ? l : DEFAULT_LAYOUT;
  const key = JSON.stringify(list);
  if (key === appliedKey || editing) return;
  appliedKey = key;
  buildLayout(list);
}

/* ---------- edit mode ---------- */
let editing = false, before = null;
const ghost = $('ghost');
const showGhost = (c, ok) => { const r = box(c); Object.assign(ghost.style, {display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'}); ghost.classList.toggle('bad', !ok); };
const hideGhost = () => { ghost.style.display = 'none'; };
let msgTimer;
const say = t => { $('msg').textContent = t; clearTimeout(msgTimer); msgTimer = setTimeout(() => $('msg').textContent = '', 4000); };

function startEdit(){
  if (editing) return;
  editing = true;
  before = JSON.stringify(serial());
  document.body.classList.add('editing');
  markPreset();
}
function endEdit(save){
  if (!editing) return;
  editing = false;
  document.body.classList.remove('editing');
  $('gallery').classList.remove('open');
  hideGhost();
  if (save){
    const l = serial();
    appliedKey = JSON.stringify(l.map(({type, x, y, w, h}) => ({type, x, y, w, h})));
    if (NATIVE) post({type: 'saveLayout', layout: l});
    else try { localStorage.setItem('wallLayout', JSON.stringify(l)); } catch (e) {}
  } else {
    buildLayout(JSON.parse(before));
    if (NATIVE) post({type: 'cancelEdit'});
  }
}
window.wallStartEdit = startEdit;

function markPreset(){
  const cur = JSON.stringify(serial().map(({type, x, y, w, h}) => ({type, x, y, w, h})));
  for (const b of $('presets').children) b.classList.toggle('on', JSON.stringify(PRESETS[b.dataset.k].widgets) === cur);
}
for (const [k, p] of Object.entries(PRESETS)){
  const b = document.createElement('button');
  b.type = 'button'; b.className = 'pill'; b.dataset.k = k; b.textContent = p.name;
  b.addEventListener('click', () => { buildLayout(p.widgets); markPreset(); });
  $('presets').appendChild(b);
}

// Gallery of widgets to add
for (const [type, T] of Object.entries(TYPES)){
  const b = document.createElement('button');
  b.type = 'button';
  b.innerHTML = `${esc(T.name)}<small>${esc(T.blurb)}</small>`;
  b.addEventListener('click', () => { $('gallery').classList.remove('open'); addWidget(type); });
  $('gallery').appendChild(b);
}
$('add').addEventListener('click', e => { e.stopPropagation(); $('gallery').classList.toggle('open'); });
document.addEventListener('pointerdown', e => { if (!e.target.closest('#gallery,#add')) $('gallery').classList.remove('open'); });

function addWidget(type){
  const T = TYPES[type];
  // try the default size first, then smaller ones down to the minimum
  const sizes = [];
  for (let s = 1; s >= 0; s -= 0.125) sizes.push([Math.round(T.min[0] + (T.size[0] - T.min[0]) * s), Math.round(T.min[1] + (T.size[1] - T.min[1]) * s)]);
  for (const [w, h] of sizes)
    for (let y = 0; y + h <= G.rows; y++)
      for (let x = 0; x + w <= G.cols; x++){
        const c = {type, x, y, w, h};
        if (fits(c)){
          const inst = {...c, id: type + '-' + Math.random().toString(36).slice(2, 7)};
          mount(inst); renderInst(inst); markPreset();
          return;
        }
      }
  say(`No room for ${T.name}. Make something smaller or remove a widget first.`);
}

function wireEdit(inst){
  const slot = inst.el, T = TYPES[inst.type];
  q(slot, '.x').addEventListener('click', e => {
    e.stopPropagation();
    layout = layout.filter(o => o !== inst); slot.remove(); markPreset();
  });
  slot.addEventListener('pointerdown', e => {
    if (!editing || e.button !== 0 || e.target.closest('.x')) return;
    if (e.target.closest('.chg')){   // switch the change pill between percent and points
      e.preventDefault();
      window.STOCKS = {...(window.STOCKS || {}), pct: !((window.STOCKS || {}).pct !== false)};
      if (NATIVE) post({type: 'stocksPercent', value: STOCKS.pct});
      for (const o of layout) if (o.type === 'stocks') renderInst(o);
      return;
    }
    e.preventDefault();
    slot.setPointerCapture(e.pointerId);
    const resize = !!e.target.closest('.rz');
    const s = scale, sx0 = e.clientX, sy0 = e.clientY;
    const orig = {x: inst.x, y: inst.y, w: inst.w, h: inst.h}, r0 = box(orig);
    let cand = orig;
    slot.classList.add('drag');
    if (resize) slot.classList.add('resizing');
    const move = ev => {
      const dx = (ev.clientX - sx0) / s, dy = (ev.clientY - sy0) / s;
      if (resize){
        const w = clamp(Math.round((r0.width + dx + G.gap) / UW), T.min[0], G.cols - orig.x);
        const h = clamp(Math.round((r0.height + dy + G.gap) / UH), T.min[1], G.rows - orig.y);
        if (w === inst.w && h === inst.h) return;
        // grow as far as possible without overlapping; try each direction on its own if both don't fit
        const tries = [{w, h}, {w, h: inst.h}, {w: inst.w, h}];
        const ok = tries.find(t => fits({x: orig.x, y: orig.y, ...t}, inst));
        if (ok && (ok.w !== inst.w || ok.h !== inst.h)){ Object.assign(inst, ok); place(inst); renderInst(inst); }
      } else {
        slot.style.left = r0.left + dx + 'px'; slot.style.top = r0.top + dy + 'px';
        const x = clamp(Math.round((r0.left + dx - G.x0) / UW), 0, G.cols - orig.w);
        const y = clamp(Math.round((r0.top + dy - G.y0) / UH), 0, G.rows - orig.h);
        cand = {...orig, x, y};
        showGhost(cand, fits(cand, inst));
      }
    };
    const up = () => {
      slot.removeEventListener('pointermove', move);
      slot.removeEventListener('pointerup', up);
      slot.removeEventListener('pointercancel', up);
      slot.classList.remove('drag', 'resizing');
      if (!resize && fits(cand, inst)){ inst.x = cand.x; inst.y = cand.y; }
      else if (!resize && (cand.x !== orig.x || cand.y !== orig.y)) say('That spot is taken.');
      place(inst); hideGhost(); markPreset();
    };
    slot.addEventListener('pointermove', move);
    slot.addEventListener('pointerup', up);
    slot.addEventListener('pointercancel', up);
  });
}

$('save').addEventListener('click', () => endEdit(true));
$('cancel').addEventListener('click', () => endEdit(false));
$('editbtn').addEventListener('click', e => { e.stopPropagation(); startEdit(); });
document.addEventListener('keydown', e => {
  if (!editing) return;
  if (e.key === 'Escape') endEdit(false);
  else if (e.key === 'Enter' || (e.key === 's' && (e.metaKey || e.ctrlKey))){ e.preventDefault(); endEdit(true); }
});

/* ---------- live data from files (old bash version): data/*.js reloaded every few minutes ---------- */
function loadData(){
  let pending = 4;
  for (const name of ['settings', 'weather', 'calendar', 'gcal']){
    const old = document.getElementById('data-' + name);
    const s = document.createElement('script');
    s.id = 'data-' + name;
    s.src = `data/${name}.js?t=${Date.now()}`;
    s.onload = s.onerror = () => { if (old) old.remove(); if (--pending === 0){ try { readData(); } catch (e) { console.warn(e); } setWall((window.WALL_SETTINGS || {}).wallpaper || null); applySettingsLayout(); renderAll(); } };
    document.head.appendChild(s);
  }
}

/* ---------- native app: the Mac app calls wallSetData() with fresh data and settings ---------- */
const DATA_KEYS = ['WALL_SETTINGS','WEATHER','WEATHER_AT','ICS_FEEDS','CALENDAR_AT','GCAL','NO_CALENDAR','STOCKS','CARS'];
window.wallSetData = d => {
  for (const k of DATA_KEYS) if (k in d) window[k] = d[k];
  if (window.GCAL && d.GCAL_AT) GCAL.at = d.GCAL_AT;
  try { readData(); } catch (e) { console.warn(e); }
  setWall((window.WALL_SETTINGS || {}).wallpaper || null);
  applySettingsLayout();
  lastMin = -1; tick();
};

let lastMin = -1, lastLoad = 0;
function tick(){
  const now = new Date();
  if (now.getMinutes() === lastMin) return;
  lastMin = now.getMinutes();
  const hr = now.getHours();
  const ns = (window.WALL_SETTINGS || {}).nightStart ?? 23, ne = (window.WALL_SETTINGS || {}).nightEnd ?? 6;
  document.body.classList.toggle('night', !editing && (ns === ne ? false : ns < ne ? (hr >= ns && hr < ne) : (hr >= ns || hr < ne)));
  if (LIVE && !editing && hr === 3 && lastMin === 30) { location.reload(); return; }   // a fresh start once a night
  if (LIVE && !NATIVE && Date.now() - lastLoad >= 5 * 6e4) { lastLoad = Date.now(); loadData(); } else renderAll(now);
}

/* ---------- wallpaper ---------- */
const SAMPLE_WALL = 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1920 1080" preserveAspectRatio="xMidYMid slice">
<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1b2a4e"/><stop offset=".5" stop-color="#7b4a78"/><stop offset=".78" stop-color="#e98c6b"/><stop offset="1" stop-color="#f6c48a"/></linearGradient>
<radialGradient id="g" cx=".64" cy=".6" r=".22"><stop offset="0" stop-color="#ffe7b0" stop-opacity=".95"/><stop offset="1" stop-color="#ffe7b0" stop-opacity="0"/></radialGradient></defs>
<rect width="1920" height="1080" fill="url(#s)"/><rect width="1920" height="1080" fill="url(#g)"/>
<path d="M0 690 260 520 430 600 650 430 900 630 1130 500 1390 650 1610 540 1920 680V1080H0Z" fill="#5d3c66"/>
<path d="M0 800 300 650 560 760 830 615 1110 780 1410 655 1700 785 1920 720V1080H0Z" fill="#3b2949"/>
<path d="M0 905 380 785 700 880 1040 795 1360 900 1700 820 1920 880V1080H0Z" fill="#221a2e"/></svg>`);
let wallUrl = null;
function setWall(url){
  if (url === wallUrl) return;
  wallUrl = url;
  $('bg').style.backgroundImage = url ? `url("${url}")` : '';
  document.body.classList.toggle('wall', !!url);
}
if (!LIVE) setWall(SAMPLE_WALL);
$('pick').addEventListener('click', e => { e.stopPropagation(); $('file').click(); });
$('plain').addEventListener('click', e => { e.stopPropagation(); setWall(null); });
$('file').addEventListener('click', e => e.stopPropagation());
$('file').addEventListener('change', e => { const f = e.target.files[0]; if (f) setWall(URL.createObjectURL(f)); });

/* scale the 1920x1080 stage to any screen, nudging a few pixels now and then to spare the TV panel */
let sx = 0, sy = 0, scale = 1;
const fit = () => {
  scale = Math.min(innerWidth/1920, innerHeight/1080);
  stage.style.transform = `translate(-50%,-50%) translate(${sx}px,${sy}px) scale(${scale})`;
  $('bg').style.transform = `translate(${-sx}px,${-sy}px)`;
};
addEventListener('resize', fit);
setInterval(() => { if (editing) return; sx = Math.round(Math.random()*16-8); sy = Math.round(Math.random()*16-8); fit(); }, 180000);

document.addEventListener('click', () => {
  if (LIVE || editing) return;
  const el = document.documentElement;
  if (!document.fullscreenElement && el.requestFullscreen) el.requestFullscreen().catch(() => {});
});
document.addEventListener('fullscreenchange', () => document.body.classList.toggle('tv', !!document.fullscreenElement || /[?&]tv\b/.test(location.search)));

/* start */
let saved = null;
if (!LIVE) try { saved = JSON.parse(localStorage.getItem('wallLayout') || 'null'); } catch (e) {}
// online preview only: ?layout=<preset name or JSON list> (used for the README screenshots)
if (!LIVE) try { const p = new URLSearchParams(location.search).get('layout'); if (p) saved = PRESETS[p] ? PRESETS[p].widgets : JSON.parse(p); } catch (e) {}
if (saved) { window.WALL_SETTINGS = {...(window.WALL_SETTINGS || {}), layout: saved}; }
applySettingsLayout();
fit(); tick(); setInterval(tick, 1000);
if (/[?&]edit\b/.test(location.search) && !NATIVE) startEdit();
if (NATIVE) post('ready');
}
