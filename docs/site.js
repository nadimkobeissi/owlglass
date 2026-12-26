const appearance = document.querySelector('.appearance');
appearance.addEventListener('click', () => {
  const dark = document.documentElement.classList.toggle('dark');
  appearance.setAttribute('aria-checked', dark);
});

const setup = document.querySelector('dialog');
document.querySelector('.get').addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  setup.showModal();
});
setup.addEventListener('click', event => {
  if (event.target !== setup) return;
  const { left, right, top, bottom } = setup.getBoundingClientRect();
  if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) {
    setup.close();
  }
});

const demo = document.querySelector('.demo');
const tasks = [...demo.querySelectorAll('.windows button')];
const preview = demo.querySelector('.preview');
const thumbnails = document.querySelector('#thumbnails').content;
const launcher = demo.querySelector('.launcher');
const search = demo.querySelector('#search');
const input = search.querySelector('input');
const results = search.querySelector('.results');
const clock = demo.querySelector('.clock');
const dashboardPopup = demo.querySelector('.dashboard-popup');
const stage = document.querySelector('.dashboard-stage');
const panel = stage.querySelector('.dashboard-panel');
const dashboard = setupDashboard(panel, clock);
let previewTimer;

function closePopups() {
  clearTimeout(previewTimer);
  preview.hidden = search.hidden = true;
  if (!dashboardPopup.hidden) {
    dashboardPopup.hidden = true;
    stage.append(panel);
  }
  launcher.setAttribute('aria-expanded', 'false');
  clock.setAttribute('aria-expanded', 'false');
}

function showPreview(task) {
  clearTimeout(previewTimer);
  const { app } = task.dataset;
  const title = task.textContent.trim();
  const status = task.classList.contains('minimized') ? 'Minimized' :
    task.getAttribute('aria-pressed') === 'true' ? 'Active' : 'Open';
  const bounds = task.getBoundingClientRect();
  const center = bounds.left + bounds.width / 2 - demo.getBoundingClientRect().left;

  preview.style.setProperty('--x', center + 'px');
  preview.classList.toggle('minimized', status === 'Minimized');
  preview.querySelector('.thumbnail').replaceChildren(
    thumbnails.querySelector('[data-app="' + app + '"]').cloneNode(true)
  );
  preview.querySelector('img').src = task.querySelector('img').src;
  preview.querySelector('strong').textContent = title;
  preview.querySelector('span').textContent = title === app ? status : app + ' · ' + status;
  preview.hidden = false;
}

function activate(task, toggle) {
  closePopups();
  const minimize = toggle && task.getAttribute('aria-pressed') === 'true';
  tasks.forEach(item => item.setAttribute('aria-pressed', item === task && !minimize));
  task.classList.toggle('minimized', minimize);
  demo.querySelector(':scope > [role="status"]').textContent = task.textContent.trim() +
    (minimize ? ' minimized' : ' active');
  showPreview(task);
}

for (const task of tasks) {
  const title = task.textContent.trim();
  const app = task.dataset.app;
  task.setAttribute('aria-label', title === app ? title : title + ', ' + app);
  task.addEventListener('pointerenter', event => {
    if (event.pointerType === 'touch' || !search.hidden || !dashboardPopup.hidden) return;
    previewTimer = setTimeout(() => showPreview(task), 220);
  });
  task.addEventListener('pointerleave', event => {
    if (event.pointerType === 'touch') return;
    clearTimeout(previewTimer);
    preview.hidden = true;
  });
  task.addEventListener('focus', () => {
    if (task.matches(':focus-visible')) showPreview(task);
  });
  task.addEventListener('blur', () => { preview.hidden = true; });
  task.addEventListener('click', () => activate(task, true));
}

// The launcher searches only the example windows on this page.
function filterWindows() {
  const query = input.value.trim().toLowerCase();
  results.replaceChildren();
  for (const task of tasks) {
    const title = task.textContent.trim();
    const app = task.dataset.app;
    if (!(title + ' ' + app).toLowerCase().includes(query)) continue;
    const result = document.createElement('button');
    const icon = task.querySelector('img').cloneNode();
    icon.width = icon.height = 32;
    icon.alt = '';
    const subtitle = document.createElement('small');
    subtitle.textContent = title === app ? '' : app;
    result.append(icon, title, subtitle);
    result.addEventListener('click', () => {
      task.focus({ preventScroll: true });
      activate(task, false);
    });
    results.append(result);
  }
  search.querySelector('p').hidden = results.childElementCount > 0;
}

launcher.addEventListener('click', () => {
  const open = search.hidden;
  closePopups();
  if (!open) return;
  search.hidden = false;
  launcher.setAttribute('aria-expanded', 'true');
  input.value = '';
  filterWindows();
  input.focus();
});
input.addEventListener('input', filterWindows);
search.addEventListener('keydown', event => {
  if (event.key === 'Enter' && event.target === input) {
    event.preventDefault();
    results.firstElementChild?.click();
    return;
  }
  if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return;
  event.preventDefault();
  const items = [input, ...results.children];
  const next = items.indexOf(event.target) + (event.key === 'ArrowDown' ? 1 : -1);
  items[(next + items.length) % items.length].focus({ preventScroll: true });
});

const compactView = window.matchMedia('(max-width: 680px)');
let clockTimer;
let displayedDay;
let panelVisible = false;
function updateClock() {
  clearTimeout(clockTimer);
  const idle = document.hidden || (compactView.matches && !panelVisible);
  if (idle && displayedDay) return;
  const now = new Date();
  const time = clock.querySelector('time');
  time.dateTime = now.toISOString();
  time.textContent = now.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });
  dashboard.updateTime(now, time.textContent);
  if (displayedDay !== now.toDateString()) {
    displayedDay = now.toDateString();
    clock.querySelector('.date').textContent = now.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
  }
  if (!idle) clockTimer = setTimeout(updateClock, 60000 - now.getTime() % 60000);
}

// Both locations share the same sample agenda, settings and running timer.
function updateVisibility() {
  dashboard.setVisible(panelVisible && !document.hidden);
  updateClock();
}
new IntersectionObserver(([entry]) => {
  panelVisible = entry.isIntersecting;
  updateVisibility();
}).observe(panel);
new IntersectionObserver(([entry]) => {
  if (!entry.isIntersecting) closePopups();
}).observe(demo);
function updateScrollHint() {
  const { scrollHeight, scrollTop, clientHeight } = dashboardPopup;
  dashboardPopup.classList.toggle('can-scroll', scrollHeight - scrollTop > clientHeight + 1);
}
const dashboardSize = new ResizeObserver(updateScrollHint);
dashboardSize.observe(panel);
dashboardSize.observe(dashboardPopup);
dashboardPopup.addEventListener('scroll', updateScrollHint);
document.addEventListener('visibilitychange', updateVisibility);
compactView.addEventListener('change', updateClock);
updateClock();
clock.addEventListener('click', () => {
  const open = dashboardPopup.hidden;
  closePopups();
  if (!open) return;
  dashboardPopup.append(panel);
  dashboardPopup.hidden = false;
  dashboardPopup.scrollTop = 0;
  dashboardPopup.scrollIntoView({ block: 'nearest' });
  clock.setAttribute('aria-expanded', 'true');
});

document.addEventListener('pointerdown', event => {
  if (!demo.contains(event.target) || preview.contains(event.target)) closePopups();
});
document.addEventListener('focusin', event => {
  if (!demo.contains(event.target)) closePopups();
  else if (!search.hidden && !search.contains(event.target) && event.target !== launcher) closePopups();
  else if (!dashboardPopup.hidden && !dashboardPopup.contains(event.target) && event.target !== clock) closePopups();
});
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape') return;
  if (!search.hidden) launcher.focus({ preventScroll: true });
  if (!dashboardPopup.hidden) clock.focus({ preventScroll: true });
  closePopups();
});
// Opening the on-screen keyboard can change viewport height while searching.
let viewportWidth = window.innerWidth;
window.addEventListener('resize', () => {
  if (viewportWidth !== window.innerWidth) closePopups();
  viewportWidth = window.innerWidth;
});
