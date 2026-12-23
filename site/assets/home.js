// Draws each speech bubble with its tail aimed at the speaker's mouth.
// data-mouth is "<figure class> <x%> <y%>": where the mouth is in that picture.
(() => {
  const SVG = 'http://www.w3.org/2000/svg';
  const TAIL = 40; // longest tail, px
  const SPIKES = 17;
  const bubbles = [...document.querySelectorAll('.bubble')];

  function draw(bubble) {
    const [name, mouthX, mouthY] = bubble.dataset.mouth.split(' ');
    const figure = bubble.parentNode.querySelector(`.${name}`).getBoundingClientRect();
    const box = bubble.getBoundingClientRect();
    if (!figure.height || !box.width) return;

    // Everything below is measured from the middle of the bubble.
    const rx = box.width / 2;
    const ry = box.height / 2;
    const toX = figure.left + (figure.width * mouthX) / 100 - box.left - rx;
    const toY = figure.top + (figure.height * mouthY) / 100 - box.top - ry;
    const distance = Math.hypot(toX, toY);
    const dirX = toX / distance;
    const dirY = toY / distance;
    const angle = Math.atan2(toY / ry, toX / rx);

    const edge = (a, scale = 1) => [rx + Math.cos(a) * rx * scale, ry + Math.sin(a) * ry * scale];
    const text = ([x, y]) => `${x.toFixed(1)} ${y.toFixed(1)}`;
    const start = edge(angle);
    const room = Math.hypot(rx + toX - start[0], ry + toY - start[1]);
    const length = Math.min(TAIL, room * 0.7);
    const tip = [start[0] + dirX * length, start[1] + dirY * length];

    let path;
    if (bubble.classList.contains('shout')) {
      const points = [tip];
      for (let i = 1; i < SPIKES * 2; i++) {
        const scale = i % 2 ? 0.86 : 1.05 + (0.09 * ((i * 7) % 5)) / 4;
        points.push(edge(angle + (Math.PI * i) / SPIKES, scale));
      }
      path = `M${points.map(text).join('L')}Z`;
    } else {
      const half = Math.min(0.3, 13 / Math.hypot(Math.sin(angle) * rx, Math.cos(angle) * ry));
      const from = edge(angle + half);
      const to = edge(angle - half);
      const bend = toX < 0 ? 5 : -5;
      const curve = ([x, y]) => [(x + tip[0]) / 2 - dirY * bend, (y + tip[1]) / 2 + dirX * bend];
      path = `M${text(from)}A${rx} ${ry} 0 1 1 ${text(to)}Q${text(curve(to))} ${text(tip)}Q${text(curve(from))} ${text(from)}Z`;
    }

    let svg = bubble.querySelector('svg');
    if (!svg) {
      svg = document.createElementNS(SVG, 'svg');
      svg.setAttribute('aria-hidden', 'true');
      svg.append(document.createElementNS(SVG, 'path'));
      bubble.append(svg);
      bubble.classList.add('drawn');
    }
    svg.setAttribute('viewBox', `0 0 ${box.width} ${box.height}`);
    svg.firstElementChild.setAttribute('d', path);
  }

  const drawAll = () => bubbles.forEach(draw);
  drawAll();
  addEventListener('resize', drawAll);
  document.fonts.ready.then(drawAll);
})();
