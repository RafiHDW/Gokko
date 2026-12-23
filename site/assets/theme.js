// The night and day button. The small script in each page's <head> has already
// put a remembered choice in place, before anything was drawn.
(() => {
  const root = document.documentElement;
  const button = document.querySelector('.theme');
  const bar = document.querySelector('meta[name="theme-color"]');

  function label() {
    const day = root.dataset.theme === 'day';
    button.setAttribute('aria-label', day ? 'Switch to night mode' : 'Switch to day mode');
    button.title = day ? 'Night mode' : 'Day mode';
    bar.content = getComputedStyle(root).getPropertyValue('--page').trim();
  }

  button.addEventListener('click', () => {
    const day = root.dataset.theme !== 'day';
    if (day) root.dataset.theme = 'day';
    else delete root.dataset.theme;
    try { localStorage.setItem('gokko-theme', day ? 'day' : 'night'); } catch {}
    label();
  });
  label();
})();
