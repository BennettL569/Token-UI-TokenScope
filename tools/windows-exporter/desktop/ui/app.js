'use strict';
const $ = (id) => document.getElementById(id);
const icons = {
  overview: 0xe80f,
  models: 0xeb05,
  records: 0xe8a5,
  sources: 0xe8b7,
  budgets: 0xe9d9,
  settings: 0xe713,
  webdav: 0xe895,
  refresh: 0xe72c,
  total: 0xe950,
  cost: 0xe8c7,
  requests: 0xe9f9,
  cache: 0xe81c,
};
const names = {
  overview: ['用量总览', 'Overview'],
  models: ['模型统计', 'Models'],
  records: ['用量明细', 'Usage records'],
  sources: ['数据源', 'Data sources'],
  budgets: ['预算', 'Budgets'],
  webdav: ['WebDAV 同步', 'WebDAV sync'],
  settings: ['设置与备份', 'Settings & backup'],
};
const ranges = {
  today: ['今天', 'Today'],
  week: ['最近 7 天', 'Last 7 days'],
  month: ['最近 30 天', 'Last 30 days'],
  all: ['全部时间', 'All time'],
};
const periods = { 每日: ['每日', 'Daily'], 每周: ['每周', 'Weekly'], 每月: ['每月', 'Monthly'] };
const colors = {
  CodeX: '#7650e8',
  ClaudeCode: '#1ea9cf',
  OpenCode: '#3765cd',
  Antigravity: '#ab56ce',
  Hermes: '#c15a87',
  OpenClaw: '#c87a48',
  ZCode: '#537eb0',
  Qoder: '#457d89',
  QoderCN: '#875a8e',
  DeepSeekHarness: '#4c53b0',
  KimiCode: '#0f9d8a',
  MiniMaxCode: '#e0455a',
};
let state,
  api,
  view = 'overview',
  scanBusy = false,
  timer,
  ticket = 0,
  page = 0,
  queryTimer,
  chartObserver,
  lastTrendKey = '',
  knownTools = [];
let filter = { Range: 'week', Source: '', Search: '' };
const t = (zh, en) => (state?.Settings?.Language === 'en' ? en : zh);
const loc = () => t('zh-CN', 'en-US');
const fmt = (v) => Number(v).toLocaleString(loc());
const compact = (v) =>
  new Intl.NumberFormat(loc(), { notation: 'compact', maximumFractionDigits: 2 }).format(v);
const money = (v) =>
  new Intl.NumberFormat('en-US', {
    style: 'currency',
    currency: 'USD',
    maximumFractionDigits: v > 0 && v < 0.01 ? 6 : 2,
  }).format(v);
const tool = (id) => state.SourceTypes.find((s) => s.Tool === id)?.Name || id;
const color = (v) => colors[v] || '#617b99';
const icon = (k) =>
  el('span', { className: 'ico', 'aria-hidden': 'true' }, String.fromCharCode(icons[k]));
function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, val] of Object.entries(attrs)) {
    if (val === undefined || val === null) continue;
    if (key.startsWith('on')) node.addEventListener(key.slice(2), val);
    else if (key in node && key !== 'style') node[key] = val;
    else node.setAttribute(key, val);
  }
  node.append(...children.flat().filter((x) => x !== undefined && x !== null));
  return node;
}
const box = (cls, ...kids) => el('div', { className: cls }, ...kids);
const btn = (label, fn, cls = '') =>
  el('button', { type: 'button', className: cls, onclick: () => task(fn) }, label);
const note = (msg) => el('p', { className: 'note' }, msg);
const heading = (title, action) => box('panel-head', el('h2', {}, title), action);
const panel = (...children) => box('panel', ...children);
const empty = () => box('empty', t('当前筛选范围没有用量记录。', 'No usage records in this selection.'));
function select(items, selected, change, label) {
  const s = el(
    'select',
    { 'aria-label': label, onchange: (e) => task(() => change(e.target.value)) },
    items.map(([v, name]) => el('option', { value: v }, name)),
  );
  s.value = selected;
  return s;
}
function notice(message, isError = false) {
  $('notice').hidden = !message;
  $('notice').className = isError ? 'error' : '';
  $('notice').textContent = message || '';
}
async function task(fn) {
  try {
    await fn();
  } catch (e) {
    notice(t('操作失败 · ', 'Operation failed · ') + String(e?.message || e), true);
  }
}
function refreshControls() {
  let b = $('refresh-usage');
  const label = t('刷新用量', 'Refresh usage');
  if (!b) {
    b = btn('', () => refresh(false), 'primary');
    b.id = 'refresh-usage';
    b.append(el('span', { className: 'spin' }, icon('refresh')), label);
    $('actions').append(box('refresh-controls', b, el('span', { id: 'refresh-status', role: 'status' })));
  }
  const sync = state.SyncStatus;
  const busy = scanBusy || sync.Running;
  b.disabled = busy;
  b.classList.toggle('busy', busy);
  b.setAttribute('aria-label', busy ? t('正在刷新', 'Refreshing') : label);
  const status = $('refresh-status');
  const message = sync.Running ? t('正在同步', 'Syncing')
    : scanBusy ? t('正在刷新', 'Refreshing')
    : sync.Error ? t('同步失败', 'Sync failed')
    : sync.Result.Completed ? t('已同步', 'Synced') : '';
  if (status.textContent !== message) status.textContent = message;
  status.classList.toggle('err', !busy && !!sync.Error);
  status.title = !busy && message ? describeSync(sync) : message;
}
const usageView = () => ['overview', 'models', 'records'].includes(view);
function usageSearch() {
  return el('input', {
    id: 'usage-search', type: 'search', value: filter.Search,
    placeholder: t('搜索模型或工具', 'Search models or tools'),
    'aria-label': t('搜索', 'Search'),
    oninput: (e) => {
      filter.Search = e.target.value;
      page = 0;
      clearTimeout(queryTimer);
      ++ticket;
      queryTimer = setTimeout(() => task(render), 180);
    },
  });
}
function timeRangePicker() {
  const labels = { today: t('今天', 'Today'), week: t('7 天', '7 days'), month: t('30 天', '30 days'), all: t('全部', 'All') };
  return el('div', { id: 'range-picker', className: 'range-picker', role: 'radiogroup', 'aria-label': t('时间范围', 'Time range') },
    Object.entries(ranges).map(([value, pair]) => {
      const input = el('input', {
        type: 'radio', name: 'usage-range', value, checked: filter.Range === value, 'aria-label': t(...pair),
        onchange: () => task(async () => {
          filter.Range = value;
          page = 0;
          await render();
        }),
      });
      return el('label', { title: t(...pair) }, input, el('span', {}, labels[value]));
    }),
  );
}
function alignNavIndicator() {
  const nav = $('nav');
  const current = nav.querySelector('[aria-current="page"]');
  if (current) nav.style.setProperty('--active-center', (current.offsetLeft + current.offsetWidth / 2) + 'px');
}
function header() {
  document.documentElement.lang = t('zh-CN', 'en');
  $('nav').setAttribute('aria-label', t('主导航', 'Main navigation'));
  const nav = $('nav');
  if (!nav.childElementCount) {
    for (const id of Object.keys(names)) {
      const b = btn('', () => navigate(id));
      b.dataset.view = id;
      b.append(icon(id), el('span', { className: 'nav-label' }));
      nav.append(b);
    }
  }
  for (const b of nav.querySelectorAll('button')) {
    const label = t(...names[b.dataset.view]);
    b.lastElementChild.textContent = label;
    b.setAttribute('aria-label', label);
    b.title = label;
    if (view === b.dataset.view) b.setAttribute('aria-current', 'page');
    else b.removeAttribute('aria-current');
  }
  alignNavIndicator();
  $('title').textContent = t(...names[view]);
  $('subtitle').textContent = {
    overview: state.Scan.Updated
      ? t('上次扫描 · ', 'Last scan · ') + new Date(state.Scan.Updated).toLocaleString(loc())
      : t('本机 AI 工具的用量与费用', 'AI usage and cost on this device'),
    models: t('查看每个模型的用量和各工具占比', 'Usage by model and tool'),
    records: t('按工具、模型和时间查看请求', 'Requests by tool, model and date'),
    budgets: t('按日历周期统计所有工具的用量', 'Usage across all tools by calendar period'),
    sources: t('从本地日志和数据库读取用量', 'Read usage from local logs and databases'),
    webdav: t(
      '通过自己的 WebDAV 服务器合并各台设备的用量',
      'Combine usage across devices through your WebDAV server',
    ),
    settings: t('管理本机偏好和数据备份', 'Device preferences and data backups'),
  }[view];
  $('device').textContent = t('本地工作区', 'Local workspace');
  $('version').textContent = 'Windows · ' + state.Version;
  const actions = $('actions');
  if (actions.lang !== document.documentElement.lang) {
    actions.replaceChildren();
    actions.lang = document.documentElement.lang;
  }
  if (usageView()) {
    const picker = $('range-picker') || timeRangePicker();
    if (!picker.isConnected) actions.prepend(usageSearch(), picker);
    if ($('usage-search').value !== filter.Search) $('usage-search').value = filter.Search;
    picker.style.setProperty('--range-index', Object.keys(ranges).indexOf(filter.Range));
  } else {
    $('range-picker')?.remove();
    $('usage-search')?.remove();
  }
  if (view === 'settings' || view === 'webdav') actions.replaceChildren();
  else refreshControls();
}
function navigate(id) {
  if (view !== id) {
    page = 0;
    lastTrendKey = '';
    window.scrollTo(0, 0);
  }
  view = id;
  notice('');
  return render();
}
async function render() {
  clearTimeout(queryTimer);
  if (chartObserver) {
    chartObserver.disconnect();
    chartObserver = null;
  }
  const current = ++ticket;
  header();
  $('content').setAttribute('aria-busy', 'true');
  try {
    if (view === 'overview') {
      const [o, rows] = await Promise.all([api.Overview(filter), api.Details(filter, 0)]);
      if (current !== ticket) return;
      knownTools = o.Tools;
      showOverview(o, rows.Rows);
    } else if (view === 'models') {
      const o = await api.Overview(filter);
      if (current !== ticket) return;
      knownTools = o.Tools;
      showModels(o.ModelGroups);
    } else if (view === 'records') {
      const rows = await api.Details(filter, page);
      if (current !== ticket) return;
      if (!knownTools.length) {
        const o = await api.Overview({ Range: 'today', Source: '', Search: '' });
        if (current !== ticket) return;
        knownTools = o.Tools;
      }
      showRecords(rows);
    } else if (view === 'budgets') {
      const o = await api.Overview({ Range: 'today', Source: '', Search: '' });
      if (current !== ticket) return;
      showBudgets(o.Budgets);
    } else if (view === 'sources') showSources();
    else if (view === 'webdav') showWebDAV();
    else showSettings();
    const content = $('content');
    content.toggleAttribute('data-enter', content.dataset.view !== view);
    content.dataset.view = view;
  } finally {
    if (current === ticket) $('content').setAttribute('aria-busy', 'false');
  }
}
async function refresh(full) {
  if (scanBusy || state.SyncStatus.Running) return;
  scanBusy = true;
  header();
  notice('');
  try {
    await api.Refresh(full);
    state = await api.State();
    knownTools = [];
    const errs = (state.Scan.Sources || []).filter((r) => r.Error);
    if (errs.length)
      notice(
        t('部分数据源读取失败，详情见「数据源」。', 'Some sources could not be read. See Data sources.'),
        true,
      );
    if (
      usageView() ||
      view === 'sources' ||
      (view === 'budgets' && !document.querySelector('form[data-edited]'))
    )
      await render();
  } finally {
    scanBusy = false;
    header();
  }
}
function metric(k, label, value, sub, full) {
  return box(
    'metric-tile metric-' + k,
    box('metric-icon', icon(k)),
    box('metric-copy',
      el('span', { className: 'metric-label' }, label),
      el('strong', { title: full || value }, value),
      el('small', {}, sub),
    ),
  );
}
function sourceFilter() {
  return select(
    [['', t('所有工具', 'All tools')], ...knownTools.map((s) => [s, tool(s)])],
    filter.Source,
    async (s) => {
      filter.Source = s;
      page = 0;
      await render();
    },
    t('筛选工具', 'Filter by tool'),
  );
}
function showOverview(o, rows) {
  const v = o.Totals,
    rate = v.Input + v.Cache ? v.Cache / (v.Input + v.Cache) : 0;
  const metrics = box(
    'metrics section',
    metric('cost', t('预估费用', 'Estimated cost'), money(v.Cost), 'USD'),
    metric(
      'requests',
      t('请求数', 'Requests'),
      compact(v.Requests),
      t('去重后记录', 'Deduplicated records'),
      fmt(v.Requests),
    ),
    metric(
      'cache',
      t('缓存占比', 'Cached input share'),
      (rate * 100).toFixed(1) + '%',
      t('缓存 / 全部输入', 'Cache / all input'),
    ),
  );
  const peak = o.Trend.reduce((highest, point) => Math.max(highest, point.Total), 0);
  const hero = box('usage-hero',
    box('hero-heading',
      box('hero-total',
        box('hero-label', icon('total'), t('总 Token', 'Total tokens')),
        el('strong', { className: 'hero-value', title: fmt(v.Total) }, compact(v.Total)),
      ),
      box('hero-peak',
        el('small', {}, t('峰值', 'Peak')),
        el('strong', { title: fmt(peak) + ' tokens' }, compact(peak)),
      ),
    ),
    box('hero-chart-head', el('h2', {}, t('用量趋势', 'Usage trend')), el('small', {}, t(...ranges[filter.Range]))),
  );
  const chart = v.Requests && o.Trend.length ? createTrend(o.Trend, peak) : null;
  hero.append(chart ? chart.element : empty());
  const dist = panel(heading(t('工具分布', 'Usage by tool'), sourceFilter()));
  dist.classList.add('distribution-panel');
  if (o.Distribution?.length) {
    const body = el('tbody');
    const segments = [];
    let cumulative = 0;
    for (const g of o.Distribution) {
      const pct = v.Total ? (g.Total / v.Total) * 100 : 0;
      const start = cumulative;
      cumulative += pct;
      segments.push(color(g.Source) + ' ' + start + '% ' + cumulative + '%');
      body.append(
        el('tr', {},
          el('th', { scope: 'row' }, box('key',
            el('i', { className: 'swatch', style: 'background:' + color(g.Source) }),
            tool(g.Source),
          )),
          el('td', { className: 'num', title: fmt(g.Total) + ' tokens' }, compact(g.Total)),
          el('td', { className: 'num share' }, pct.toFixed(1) + '%'),
        ),
      );
    }
    const ring = box('distribution-ring',
      box('ring-center',
        el('strong', {}, fmt(o.Distribution.length)),
        el('small', {}, t('个工具', o.Distribution.length === 1 ? 'tool' : 'tools')),
      ),
    );
    if (v.Total) {
      ring.style.background = segments.length === 1
        ? color(o.Distribution[0].Source)
        : 'conic-gradient(' + segments.join(', ') + ')';
    }
    const list = box('distribution-list', el('table', {}, el('thead', {}, el('tr', {},
      el('th', { scope: 'col' }, t('工具', 'Tool')),
      el('th', { scope: 'col', className: 'num' }, 'Tokens'),
      el('th', { scope: 'col', className: 'num' }, t('占比', 'Share')),
    )), body));
    if (o.Distribution.length > 4) list.tabIndex = 0;
    dist.append(box('distribution-body', ring, list));
  } else dist.append(empty());
  const recent = panel(
    heading(
      t('最近请求', 'Recent requests'),
      btn(t('查看全部 →', 'View all →'), () => navigate('records')),
    ),
    rows.length ? table(rows.slice(0, 5), true) : empty(),
  );
  $('content').replaceChildren(box('overview-grid', hero, dist), metrics, box('section recent', recent));
  if (chart) {
    chart.draw();
    chartObserver = new ResizeObserver(chart.draw);
    chartObserver.observe(chart.element);
  }
}
function bar(pct, shade) {
  return box(
    'track',
    el('span', { style: 'width:' + Math.min(Math.max(0, pct), 100) + '%;background:' + shade }),
  );
}
function table(rows, brief) {
  const cols = [
    t('时间', 'Time'),
    t('工具', 'Tool'),
    t('模型', 'Model'),
    ...(brief
      ? []
      : [
          t('输入', 'Input'),
          t('输出', 'Output'),
          t('缓存读', 'Cache read'),
          t('缓存写', 'Cache write'),
        ]),
    'Tokens',
    t('费用', 'Cost'),
  ];
  return box(
    'table-wrap',
    el(
      'table',
      {},
      el(
        'thead',
        {},
        el(
          'tr',
          {},
          cols.map((s, i) => el('th', { scope: 'col', className: i >= 3 ? 'num' : '' }, s)),
        ),
      ),
      el(
        'tbody',
        {},
        rows.map((r) => {
          const d = new Date(r.Timestamp * 1000);
          const ts = d.toLocaleString(loc(), {
            month: '2-digit',
            day: '2-digit',
            hour: '2-digit',
            minute: '2-digit',
            hour12: false,
          });
          const values = brief ? [] : [r.Input, r.Output, r.CacheRead, r.CacheWrite];
          return el(
            'tr',
            {},
            el('td', { title: d.toLocaleString(loc()) }, ts),
            el(
              'td',
              {},
              box(
                'key',
                el('i', { className: 'swatch', style: 'background:' + color(r.Source) }),
                tool(r.Source),
              ),
            ),
            el('td', { className: 'model', title: r.Model }, r.Model),
            [...values, r.Input + r.Output + r.CacheRead + r.CacheWrite].map((n) =>
              el('td', { className: 'num' }, fmt(n)),
            ),
            el('td', { className: 'num' }, money(r.Cost)),
          );
        }),
      ),
    ),
  );
}
function showRecords(result) {
  const filters = box(
    'filters',
    sourceFilter(),
    btn(t('导出 CSV', 'Export CSV'), async () => {
      const path = await api.ExportCSV(filter);
      if (path) notice(t('已导出 · ', 'Exported · ') + path);
    }),
  );
  $('content').replaceChildren(panel(filters, el('div', { id: 'record-list' })));
  fillRecords(result);
}
function fillRecords(r) {
  page = r.Page;
  const pages = Math.max(1, Math.ceil(r.Count / 50));
  const previous = btn('←', () => {
      page--;
      return render();
    }),
    next = btn('→', () => {
      page++;
      return render();
    });
  previous.title = t('上一页', 'Previous page');
  next.title = t('下一页', 'Next page');
  previous.disabled = page === 0;
  next.disabled = page + 1 >= pages;
  $('record-list').replaceChildren(
    r.Rows.length ? table(r.Rows, false) : empty(),
    box(
      'pager',
      el('small', {}, fmt(r.Count) + t(' 条记录', ' records')),
      box('row', previous, el('small', {}, page + 1 + ' / ' + pages), next),
    ),
  );
}
function meter(label, value, limit, format) {
  const pct = limit > 0 ? (value / limit) * 100 : 0;
  const amount = format(value) + (limit > 0 ? ' / ' + format(limit) : '');
  return box(
    'meter',
    box('row', label, amount),
    bar(pct, pct >= 100 ? '#ba485b' : pct >= 80 ? '#b47621' : '#7958e1'),
  );
}
function showBudgets(items) {
  const fields = [];
  const cards = items.map(({ Rule, Tokens, Cost }) => {
    const token = el('input', {
      type: 'number',
      min: 0,
      step: 1,
      value: Rule.tokenLimit,
      required: true,
    });
    const cost = el('input', {
      type: 'number',
      min: 0,
      step: 'any',
      value: Rule.costLimit,
      required: true,
    });
    fields.push({ period: Rule.period, token, cost });
    return panel(
      el('h2', {}, t(...periods[Rule.period])),
      meter('Tokens', Tokens, Rule.tokenLimit, compact),
      meter('USD', Cost, Rule.costLimit, money),
      el('label', {}, t('Token 上限', 'Token limit'), token),
      el('label', {}, t('费用上限（美元）', 'Cost limit (USD)'), cost),
    );
  });
  const form = el(
    'form',
    {
      oninput: (e) => {
        e.currentTarget.dataset.edited = 'true';
      },
      onsubmit: (e) => {
        e.preventDefault();
        task(async () => {
          const budgets = fields.map((f) => ({
            period: f.period,
            tokenLimit: Number(f.token.value),
            costLimit: Number(f.cost.value),
          }));
          await api.SaveSettings({ ...state.Settings, Budgets: budgets });
          state = await api.State();
          await render();
          notice(t('预算已保存。', 'Budgets saved.'));
        });
      },
    },
    box('budget-grid', cards),
    box(
      'setting-row',
      note(
        t(
          '上限为 0 时关闭该项预算。每周从周一开始。',
          'A limit of 0 disables that budget. Weeks start on Monday.',
        ),
      ),
      el('button', { className: 'primary', type: 'submit' }, t('保存预算', 'Save budgets')),
    ),
  );
  $('content').replaceChildren(form);
}
function showSources() {
  const reports = state.Scan.Sources || [],
    found = reports.filter((x) => x.Found || x.Error),
    missing = reports.filter((x) => !x.Found && !x.Error);
  function source(r) {
    return box(
      'source',
      el('strong', {}, r.Name),
      el('div', {}, r.Path),
      r.Found
        ? note(
            fmt(r.Files) +
              t(' 个文件 · 本次解析 ', ' files · ') +
              fmt(r.Records) +
              t(' 条记录', ' records read'),
          )
        : null,
      r.Error ? el('p', { className: 'err' }, r.Error) : null,
    );
  }
  const status = panel(
    heading(
      t('扫描结果', 'Scan results'),
      btn(t('重新扫描全部文件', 'Rescan all files'), () => refresh(true)),
    ),
    note(fmt(state.Scan.Skipped) + t(' 个未更改的日志已跳过。', ' unchanged logs skipped.')),
    found.length
      ? found.map(source)
      : box(
          'empty',
          t(
            '尚未检测到本地用量。可添加自定义路径后刷新。',
            'No local usage detected. Add a custom location and refresh.',
          ),
        ),
    missing.length
      ? el(
          'details',
          { className: 'group' },
          el('summary', {}, t('未找到的默认路径', 'Missing paths') + ' (' + missing.length + ')'),
          missing.map(source),
        )
      : null,
  );
  const type = select(
    state.SourceTypes.map((s, i) => [String(i), s.Name]),
    '0',
    () => (help.textContent = hints[Number(type.value)]),
    t('工具', 'Tool'),
  );
  const hints = [
    t('选择 Claude Code 的 projects 文件夹。', 'Choose the Claude Code projects directory.'),
    t('选择 local-agent-mode-sessions 文件夹。', 'Choose the local-agent-mode-sessions directory.'),
    t('选择含 sessions 的 Codex 主目录。', 'Choose the Codex home containing sessions.'),
    t('选择 opencode.db 文件。', 'Choose the opencode.db file.'),
    t('选择 .gemini 或 conversations 文件夹。', 'Choose .gemini or a conversations directory.'),
  ];
  hints.push(
    t('选择 OpenClaw 的 agents 文件夹。', 'Choose the OpenClaw agents directory.'),
    t('选择 ZCode 的 rollout 文件夹。', 'Choose the ZCode rollout directory.'),
    t('选择 Hermes 的 state.db 文件。', 'Choose the Hermes state.db file.'),
    t(
      '选择 Kimi Code 的数据目录（.kimi-code 或旧版 .kimi）、sessions 文件夹或单个会话文件夹。',
      'Choose a Kimi Code data folder (.kimi-code or legacy .kimi), its sessions folder or a session folder.',
    ),
    t('选择 MiniMax Code 的数据目录（默认为 .minimax）。', 'Choose the MiniMax Code data folder (normally .minimax).'),
  );
  const help = note(hints[0]);
  const custom = panel(
    heading(t('自定义路径', 'Custom locations')),
    box(
      'actions',
      type,
      btn(t('选择路径…', 'Choose location…'), async () => {
        if (await api.AddSource(Number(type.value))) {
          state = await api.State();
          await render();
          await refresh(false);
        }
      }),
    ),
    help,
  );
  for (const l of state.Extra || [])
    custom.append(
      box(
        'setting-row',
        box('source', el('strong', {}, l.Name), l.Path),
        btn(t('移除', 'Remove'), async () => {
          await api.RemoveSource(l.Kind, l.Path);
          state = await api.State();
          await render();
          await refresh(false);
        }),
      ),
    );
  $('content').replaceChildren(status, box('section', custom));
}
function setting(label, detail, action) {
  return box('setting-row', box('', el('h3', {}, label), detail ? note(detail) : null), action);
}
async function changeSetting(name, value) {
  await api.SaveSettings({ ...state.Settings, [name]: value });
  state = await api.State();
  schedule();
  await render();
}
function showSettings() {
  const pref = panel(
    heading(t('本机偏好', 'Preferences')),
    setting(
      t('界面语言', 'Language'),
      '',
      select(
        [
          ['zh', '简体中文'],
          ['en', 'English'],
        ],
        state.Settings.Language,
        (v) => changeSetting('Language', v),
        t('界面语言', 'Language'),
      ),
    ),
    setting(
      t('自动刷新', 'Automatic refresh'),
      t('应用打开时扫描本地用量。', 'Scan local usage while the app is open.'),
      select(
        [0, 1, 5, 15, 60].map((n) => [String(n), n ? n + t(' 分钟', ' min') : t('关闭', 'Off')]),
        String(state.Settings.RefreshMinutes),
        (v) => changeSetting('RefreshMinutes', Number(v)),
        t('自动刷新', 'Automatic refresh'),
      ),
    ),
  );
  const restore = el('input', { type: 'checkbox' });
  const backups = panel(
    heading(t('备份与恢复', 'Backup & restore')),
    setting(
      t('导出完整备份', 'Export full backup'),
      t(
        '包含全部记录、来源路径、账户标签、价格和预算。',
        'Includes all records, source paths, account labels, prices and budgets.',
      ),
      btn(t('保存 JSON…', 'Save JSON…'), async () => {
        const path = await api.Backup();
        if (path) notice(t('备份已保存 · ', 'Backup saved · ') + path);
      }),
    ),
    setting(
      t('导入 TokenScope 备份', 'Import a TokenScope backup'),
      t(
        '支持 Mac 和 Windows 的 JSON 备份；已有记录会自动跳过。',
        'Mac and Windows JSON backups are supported. Existing records are skipped.',
      ),
      btn(t('选择文件…', 'Choose file…'), async () => {
        const n = await api.Import(restore.checked);
        if (n < 0) return;
        state = await api.State();
        knownTools = [];
        await render();
        notice(t('已新增 ', 'Added ') + fmt(n) + t(' 条记录。', ' records.'));
      }),
    ),
    el(
      'label',
      { className: 'check' },
      restore,
      t('同时使用备份中的价格和预算', 'Also apply prices and budgets from the backup'),
    ),
  );
  $('content').replaceChildren(pref, box('section', backups));
}
function schedule() {
  clearInterval(timer);
  if (state.Settings.RefreshMinutes)
    timer = setInterval(() => {
      if (!scanBusy) task(() => refresh(false));
    }, state.Settings.RefreshMinutes * 60000);
}
async function start() {
  api = window.go.main.Desktop;
  new ResizeObserver(alignNavIndicator).observe($('nav'));
  window.runtime.EventsOn('dav-status', () => task(onWebDAVStatus));
  state = await api.State();
  await render();
  schedule();
  if (!state.WebDAV.Minutes) await refresh(false);
}
window.addEventListener('DOMContentLoaded', () => task(start));
