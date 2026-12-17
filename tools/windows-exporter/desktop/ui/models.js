'use strict';

// Keep all groups in the table. The chart excludes zero values, retaining
// six separate slices when exactly six models contributed to the measure.
function rankModels(groups, metric) {
  const ranked = [...groups].sort((a, b) =>
    b.Usage[metric] - a.Usage[metric] || compareNames(a.Model, b.Model));
  const positive = ranked.filter((g) => g.Usage[metric] > 0);
  const total = positive.reduce((sum, g) => sum + g.Usage[metric], 0);
  const slices = positive.slice(0, positive.length > 6 ? 5 : 6);
  if (positive.length > 6) slices.push(combineModels(positive.slice(5)));
  return { ranked, slices, total };
}

function compareNames(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

function combineModels(groups) {
  const fields = ['Total', 'Input', 'Output', 'Cache', 'Creation', 'Cost', 'Requests'];
  const combined = { Models: groups, Usage: {}, Tools: Object.create(null) };
  function add(target, usage) {
    for (const key of fields) target[key] = (target[key] || 0) + usage[key];
  }
  for (const group of groups) {
    add(combined.Usage, group.Usage);
    for (const [source, usage] of Object.entries(group.Tools))
      add(combined.Tools[source] ??= {}, usage);
  }
  return combined;
}

function rankedTools(group, metric) {
  return Object.entries(group.Tools).sort(([a, x], [b, y]) =>
    y[metric] - x[metric] || compareNames(a, b));
}

function modelShare(value, total) {
  if (!total) return '—';
  const f = value / total;
  if (f > 0 && f < 0.001) return '<0.1%';
  if (f > 0.999 && f < 1) return '>99.9%';
  return (f * 100).toFixed(1) + '%';
}

const modelColors = ['#2975ea', '#ef8b20', '#db467b', '#00a2b3', '#42a568', '#e9bc16'];
const modelMeasures = { Total: ['Tokens', 'Tokens'], Cost: ['费用', 'Cost'], Requests: ['请求数', 'Requests'] };
const expandedModels = new Set();
const modelCost = new Intl.NumberFormat('en-US', {
  style: 'currency', currency: 'USD', maximumFractionDigits: 8,
});
const exactFigure = (value, metric) => metric === 'Cost' ? modelCost.format(value) : fmt(value);
const shortFigure = (value, metric) => metric === 'Cost'
  ? (value >= 1000 ? '$' + compact(value) : money(value)) : compact(value);
const modelCount = (n) => t(fmt(n) + ' 个模型', fmt(n) + (n === 1 ? ' model' : ' models'));
const modelName = (g) => g.Models
  ? t('其他（' + modelCount(g.Models.length) + '）', 'Other (' + modelCount(g.Models.length) + ')')
  : g.Model || t('未知模型', 'Unknown model');
const modelSwatch = (shade) => el('i', { className: 'swatch', style: 'background:' + shade });

function showModels(groups) {
  const saved = localStorage.getItem('TokenScopeModelShareMetric');
  let metric = Object.hasOwn(modelMeasures, saved) ? saved : 'Total';
  const picker = el('div', {
    className: 'range-picker model-picker', role: 'radiogroup', 'aria-label': t('统计口径', 'Measure'),
  });
  const chart = box('model-share');
  const detail = box('section');
  function paint() {
    picker.style.setProperty('--range-index', Object.keys(modelMeasures).indexOf(metric));
    if (!groups.length) {
      const filtered = filter.Source || filter.Search;
      chart.replaceChildren(box('empty',
        filtered ? t('没有符合当前筛选的模型用量', 'No models match the current filter')
          : t('该时间范围内暂无模型用量', 'No model usage in this range'),
        filtered ? btn(t('清除筛选', 'Clear filter'), () => {
          filter.Source = filter.Search = '';
          return render();
        }, 'textbutton') : null,
      ));
      return;
    }
    const data = rankModels(groups, metric);
    const links = modelChart(chart, data, metric);
    detail.replaceChildren(panel(heading(t('模型明细', 'Model details'),
      el('small', {}, modelCount(groups.length))), modelTable(data, metric, links)));
  }
  for (const [key, labels] of Object.entries(modelMeasures)) {
    const input = el('input', {
      type: 'radio', name: 'model-measure', value: key, checked: metric === key,
      onchange: () => {
        metric = key;
        localStorage.setItem('TokenScopeModelShareMetric', metric);
        paint();
      },
    });
    picker.append(el('label', {}, input, el('span', {}, t(...labels))));
  }
  $('content').replaceChildren(panel(
    heading(t('模型占比', 'Model share'), box('actions', sourceFilter(), picker)), chart,
  ), detail);
  paint();
}

// Each wedge has its own pointer target. A matching legend button makes even
// the smallest slice accessible to the keyboard, and can pin its readout.
function modelChart(container, { ranked, slices, total }, metric) {
  const links = new Map();
  if (!total) {
    container.replaceChildren(box('empty', metric === 'Cost'
      ? t('这些模型没有记录费用', 'No cost recorded for these models')
      : t('该统计口径下没有用量', 'No usage in this measure')));
    return links;
  }
  const svgNS = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(svgNS, 'svg');
  svg.setAttribute('viewBox', '0 0 100 100');
  svg.setAttribute('aria-hidden', 'true');
  const center = box('model-center');
  const legend = box('model-legend');
  const readout = box('model-readout');
  readout.setAttribute('aria-live', 'polite');
  const all = combineModels(ranked);
  const items = [];
  let pinned = null;
  let active;
  function highlight(item) {
    item = item || pinned;
    if (item === active) return;
    active = item;
    for (const entry of items) {
      entry.arc.classList.toggle('dimmed', !!item && entry !== item);
      entry.button.classList.toggle('selected', entry === item);
      for (const row of entry.rows) row.classList.toggle('highlighted', entry === item);
    }
    const value = item ? item.group.Usage[metric] : total;
    center.replaceChildren(
      el('small', {}, item ? modelShare(value, total) : t('合计', 'Total')),
      el('strong', { title: exactFigure(value, metric) }, shortFigure(value, metric)),
      el('small', {}, item ? t(...modelMeasures[metric]) : modelCount(ranked.length)),
    );
    readout.replaceChildren(modelReadout(item?.group || all, metric, total, !item));
    readout.scrollTop = 0;
  }
  let start = 0;
  slices.forEach((g, index) => {
    const shade = g.Models ? '#8996aa' : modelColors[index];
    const length = 100 * g.Usage[metric] / total;
    const gap = slices.length === 1 ? 0 : Math.min(0.45, length * 0.1);
    const arc = document.createElementNS(svgNS, 'circle');
    for (const [key, value] of Object.entries({
      cx: 50, cy: 50, r: 40, fill: 'none', stroke: shade, 'stroke-width': 18,
      pathLength: 100, 'stroke-dasharray': (length - gap) + ' 100',
      'stroke-dashoffset': -start - gap / 2, transform: 'rotate(-90 50 50)',
    })) arc.setAttribute(key, value);
    start += length;
    svg.append(arc);
    const button = el('button', {
      type: 'button', 'aria-pressed': 'false',
      title: (g.Models ? g.Models.map(modelName) : g.StoredNames).join('\n'),
    }, modelSwatch(shade), el('span', {}, modelName(g)),
      el('strong', {}, shortFigure(g.Usage[metric], metric)),
      el('span', {}, modelShare(g.Usage[metric], total)));
    legend.append(button);
    const entry = { group: g, arc, button, shade, rows: [],
      enter: () => highlight(entry), leave: () => highlight(null) };
    items.push(entry);
    for (const model of g.Models || [g]) links.set(model, entry);
    for (const target of [arc, button]) {
      target.addEventListener('pointerenter', entry.enter);
      target.addEventListener('pointerleave', entry.leave);
      target.addEventListener('click', () => {
        pinned = pinned === entry ? null : entry;
        for (const x of items) x.button.setAttribute('aria-pressed', String(x === pinned));
        highlight(pinned);
      });
    }
    button.addEventListener('focus', entry.enter);
    button.addEventListener('blur', entry.leave);
  });
  container.replaceChildren(box('model-chart', box('model-donut', svg, center), legend, readout));
  highlight(null);
  return links;
}

function modelReadout(group, metric, total, all) {
  const usage = group.Usage;
  const title = all ? t('全部模型', 'All models') : modelName(group);
  const tools = rankedTools(group, metric).filter(([, u]) => u[metric] > 0);
  return box('model-inspector',
    box('model-summary', el('strong', { title }, title),
      all ? null : el('span', {}, modelShare(usage[metric], total))),
    box('model-amount', exactFigure(usage[metric], metric),
      el('small', {}, metric === 'Cost' ? 'USD' : t(...modelMeasures[metric]))),
    el('small', { className: 'model-figures' },
      Object.keys(modelMeasures).filter((k) => k !== metric).map((k) => {
        const value = exactFigure(usage[k], k);
        if (k === 'Requests') return value + t(' 次请求', usage[k] === 1 ? ' request' : ' requests');
        return value + (k === 'Total' ? ' Tokens' : '');
      }).join(' · ')),
    !all && group.Models ? el('small', { className: 'folded-models' },
      group.Models.map(modelName).join(' · ')) : null,
    box('model-tools-title', t('各工具占比', 'Share by tool') + ' (' + tools.length + ')'),
    el('div', { className: 'model-tool-list', tabIndex: tools.length > 3 ? 0 : null },
      tools.map(([source, u]) => box('model-tool',
        box('row', box('key', modelSwatch(color(source)), tool(source)),
          el('span', { title: exactFigure(u[metric], metric) }, modelShare(u[metric], usage[metric]))),
        bar(100 * u[metric] / usage[metric], color(source)),
      ))),
  );
}

function modelTable({ ranked, total }, metric, links) {
  const columns = [t('模型 · 工具', 'Model · Tools'), 'Tokens', t('占比', 'Share'),
    t('输入', 'Input'), t('输出', 'Output'), t('缓存', 'Cache'), t('请求数', 'Requests'), t('费用', 'Cost')];
  const body = el('tbody');
  const figures = (u, base, isTool) => {
    const number = (n) => el('td', { className: 'num', title: fmt(n) }, compact(n));
    const cache = number(u.Cache);
    cache.title = fmt(u.Cache) + ' · ' + t('缓存读 ', 'Read ') + fmt(u.Cache - u.Creation)
      + ' · ' + t('缓存写 ', 'Write ') + fmt(u.Creation);
    return [
      el('td', { className: 'num' }, fmt(u.Total)),
      el('td', { className: 'num model-pct', title: isTool
        ? t('占该模型的比例', 'Share of this model') : t('占总量的比例', 'Share of total') },
      modelShare(u[metric], base)), number(u.Input), number(u.Output), cache,
      el('td', { className: 'num' }, fmt(u.Requests)),
      el('td', { className: 'num', title: modelCost.format(u.Cost) }, money(u.Cost)),
    ];
  };
  for (const g of ranked) {
    const entry = links.get(g);
    const tools = rankedTools(g, metric);
    const summary = tools.map(([s]) => tool(s)).join(' · ');
    const toggle = el('button', {
      type: 'button', className: 'model-toggle', 'aria-label': modelName(g),
      title: g.StoredNames.join('\n'),
    }, el('span', { className: 'chevron', 'aria-hidden': 'true' }, '›'),
    modelSwatch(entry?.shade || '#d5deeb'),
    box('model-label', el('strong', {}, modelName(g)), el('small', { title: summary }, summary)));
    const row = el('tr', { className: 'model-row' },
      el('th', { scope: 'row' }, toggle), figures(g.Usage, total, false));
    body.append(row);
    if (entry) {
      entry.rows.push(row);
      row.addEventListener('pointerenter', entry.enter);
      row.addEventListener('pointerleave', entry.leave);
      toggle.addEventListener('focus', entry.enter);
      toggle.addEventListener('blur', entry.leave);
    }
    const children = [];
    function setExpanded(expand) {
      toggle.setAttribute('aria-expanded', String(expand));
      if (expand && !children.length) {
        for (const [source, usage] of tools) {
          children.push(el('tr', { className: 'tool-row' },
            el('th', { scope: 'row' }, box('key', modelSwatch(color(source)), tool(source))),
            figures(usage, g.Usage[metric], true)));
        }
        row.after(...children);
      }
      for (const child of children) child.hidden = !expand;
    }
    row.addEventListener('click', () => {
      const expand = !expandedModels.has(g.Model);
      if (expand) expandedModels.add(g.Model);
      else expandedModels.delete(g.Model);
      setExpanded(expand);
    });
    setExpanded(expandedModels.has(g.Model));
  }
  return box('table-wrap', el('table', { className: 'model-table' },
    el('thead', {}, el('tr', {}, columns.map((label, i) =>
      el('th', { scope: 'col', className: i ? 'num' : '' }, label)))), body));
}
