'use strict';

// Keep the axes still while the data layer draws in after a change of period or tool.
function createTrend(points, peak) {
  const axes = el('canvas', { className: 'trend-axes', 'aria-hidden': 'true' });
  const trace = el('canvas', { className: 'trend-trace', 'aria-hidden': 'true' });
  const cursor = box('trend-cursor', box('trend-dot'));
  const tooltip = el('output', { className: 'trend-tip', 'aria-live': 'off' });
  const element = box('chart', axes, trace, cursor, tooltip);
  element.tabIndex = 0;
  element.setAttribute('role', 'group');
  element.setAttribute('aria-label', t(
    'Token 用量趋势，使用左右方向键逐点查看。',
    'Token usage trend. Use the left and right arrow keys to inspect each point.',
  ));
  cursor.hidden = tooltip.hidden = true;
  const key = JSON.stringify([filter.Range, filter.Source]);
  if (lastTrendKey !== key) trace.dataset.reveal = '';
  lastTrendKey = key;

  let coordinates = [], left = 0, right = 0, bottom = 0, selected = -1;
  const last = points.length - 1;
  function inspect(index) {
    selected = index;
    cursor.hidden = tooltip.hidden = index < 0;
    if (index < 0 || !coordinates[index]) return;
    const { x, y } = coordinates[index];
    cursor.style.left = x + 'px';
    cursor.style.top = y + 'px';
    cursor.style.height = bottom - y + 'px';
    const point = points[index];
    const description = point.Label + ' · ' + fmt(point.Total) + ' tokens';
    if (tooltip.textContent !== description) tooltip.textContent = description;
    const maxLeft = element.clientWidth - tooltip.offsetWidth;
    tooltip.style.left = Math.max(0, Math.min(maxLeft, x - tooltip.offsetWidth / 2)) + 'px';
    tooltip.style.top = (y >= tooltip.offsetHeight + 12 ? y - tooltip.offsetHeight - 8 : y + 10) + 'px';
  }
  element.onpointermove = (event) => {
    const pointerX = event.clientX - element.getBoundingClientRect().left;
    if (pointerX < left - 4 || pointerX > right + 4) return inspect(-1);
    inspect(Math.max(0, Math.min(last, Math.round((pointerX - left) / (right - left) * last))));
  };
  element.onpointerleave = () => { if (document.activeElement !== element) inspect(-1); };
  element.onfocus = () => {
    tooltip.setAttribute('aria-live', 'polite');
    inspect(selected < 0 ? last : selected);
  };
  element.onblur = () => {
    tooltip.setAttribute('aria-live', 'off');
    inspect(-1);
  };
  element.onkeydown = (event) => {
    const target = { ArrowLeft: selected - 1, ArrowRight: selected + 1, Home: 0, End: last }[event.key];
    if (target === undefined) return;
    event.preventDefault();
    inspect(Math.max(0, Math.min(last, target)));
  };

  function draw() {
    const w = element.clientWidth, h = element.clientHeight;
    if (!w || !h) return;
    const dpr = window.devicePixelRatio || 1;
    const [grid, line] = [axes, trace].map((canvas) => {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
      const context = canvas.getContext('2d');
      context.setTransform(dpr, 0, 0, dpr, 0, 0);
      return context;
    });
    grid.font = '11px "Segoe UI", "Microsoft YaHei UI", sans-serif';
    const step = Math.max(1, peak / 3);
    const unit = 10 ** Math.floor(Math.log10(step));
    const tick = Math.ceil([1, 2, 2.5, 5, 10].find((n) => n * unit >= step) * unit);
    const topValue = Math.max(tick, Math.ceil(peak / tick) * tick);
    const top = 8;
    bottom = h - 23;
    left = Math.max(28, grid.measureText(compact(topValue)).width + 10);
    right = w - 14;
    if (right <= left || bottom <= top) return;
    const yFor = (n) => bottom - n / topValue * (bottom - top);
    grid.fillStyle = '#c5d1ef';
    grid.strokeStyle = 'rgba(203,220,255,.19)';
    for (let n = 0; n <= topValue; n += tick) {
      const y = yFor(n);
      grid.textAlign = 'right';
      grid.fillText(compact(n), left - 7, y + 3);
      grid.setLineDash(n ? [2, 4] : []);
      grid.beginPath();
      grid.moveTo(left, y);
      grid.lineTo(right, y);
      grid.stroke();
    }
    coordinates = points.map((point, i) => ({
      x: last ? left + i / last * (right - left) : (left + right) / 2,
      y: yFor(point.Total),
    }));
    const labelCount = Math.min(points.length, Math.max(2, Math.floor((right - left) / 55) + 1));
    for (let i = 0; i < labelCount; i++) {
      const index = last ? Math.round(i * last / (labelCount - 1)) : 0;
      const label = points[index].Label;
      const text = label.length === 10 ? label.slice(5).replace('-', '/') : label;
      const half = grid.measureText(text).width / 2;
      grid.textAlign = 'center';
      grid.fillText(text, Math.max(half, Math.min(w - half, coordinates[index].x)), h - 4);
    }
    const curve = new Path2D();
    const firstPoint = coordinates[0], lastPoint = coordinates[last];
    curve.moveTo(firstPoint.x, firstPoint.y);
    for (let i = 1; i <= last; i++) {
      const previous = coordinates[i - 1], current = coordinates[i];
      const half = (previous.x + current.x) / 2;
      curve.bezierCurveTo(half, previous.y, half, current.y, current.x, current.y);
    }
    const area = new Path2D(curve);
    area.lineTo(lastPoint.x, bottom);
    area.lineTo(firstPoint.x, bottom);
    area.closePath();
    const fill = line.createLinearGradient(0, top, 0, bottom);
    fill.addColorStop(0, 'rgba(111,211,255,.32)');
    fill.addColorStop(1, 'rgba(130,129,255,.025)');
    line.fillStyle = fill;
    line.fill(area);
    const stroke = line.createLinearGradient(left, 0, right, 0);
    stroke.addColorStop(0, '#72e7ff');
    stroke.addColorStop(0.55, '#98cfff');
    stroke.addColorStop(1, '#bca2ff');
    line.lineWidth = 2.8;
    line.lineJoin = line.lineCap = 'round';
    line.strokeStyle = stroke;
    line.stroke(curve);
    const peakIndex = points.findIndex((p) => p.Total === peak);
    coordinates.forEach(({x, y}, i) => {
      if (points.length > 9 && i !== peakIndex) return;
      line.beginPath();
      line.arc(x, y, i === peakIndex ? 3.8 : 2.3, 0, Math.PI * 2);
      line.fillStyle = '#243358';
      line.fill();
      line.lineWidth = 1.8;
      line.stroke();
    });
    inspect(selected);
  }
  return { element, draw };
}
