const appearance = document.querySelector('.appearance');
function setDarkMode(dark) {
  document.documentElement.classList.toggle('dark', dark);
  appearance.setAttribute('aria-checked', dark);
}
setDarkMode(systemDarkMode.matches);
systemDarkMode.addEventListener('change', event => setDarkMode(event.matches));
appearance.addEventListener('click', () => setDarkMode(!document.documentElement.classList.contains('dark')));

const menuToggle = document.querySelector('.menu-toggle');
const navigation = menuToggle.closest('nav');
function closeNavigation() {
  if (menuToggle.getAttribute('aria-expanded') === 'true') menuToggle.setAttribute('aria-expanded', 'false');
}
menuToggle.hidden = false;
menuToggle.addEventListener('click', () => {
  menuToggle.setAttribute('aria-expanded', menuToggle.getAttribute('aria-expanded') !== 'true');
});
navigation.addEventListener('click', event => {
  if (!menuToggle.contains(event.target)) closeNavigation();
});
for (const type of ['pointerdown', 'focusin']) {
  document.addEventListener(type, event => {
    if (!navigation.contains(event.target)) closeNavigation();
  });
}
// A pointer click on a button doesn't move focus into the navigation in Safari.
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape' || menuToggle.getAttribute('aria-expanded') !== 'true') return;
  event.preventDefault();
  closeNavigation();
  menuToggle.focus();
});
matchMedia('(max-width: 760px)').addEventListener('change', closeNavigation);

const setup = document.querySelector('#setup');
const switcher = document.querySelector('#window-switcher');
const copyCommands = setup.querySelector('.copy-commands');
const copyStatus = copyCommands.querySelector('span');
const copyLabel = copyStatus.textContent;
copyCommands.addEventListener('click', async () => {
  const commands = setup.querySelector('code');
  try {
    await navigator.clipboard.writeText(commands.textContent);
    copyStatus.textContent = 'Copied';
  } catch {
    window.getSelection().selectAllChildren(commands);
    copyStatus.textContent = 'Selected for copying';
  }
});
setup.addEventListener('close', () => { copyStatus.textContent = copyLabel; });
for (const link of document.querySelectorAll('a[aria-haspopup="dialog"]')) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    setup.showModal();
  });
}
for (const dialog of [setup, switcher]) {
  dialog.addEventListener('click', event => {
    if (event.target !== dialog) return;
    const { left, right, top, bottom } = dialog.getBoundingClientRect();
    if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) {
      dialog.close();
    }
  });
}

const demo = document.querySelector('.demo');
const tasks = [...demo.querySelectorAll('.windows button')];
const preview = demo.querySelector('.preview');
const windowInfo = preview.querySelector('.window-info');
const thumbnails = document.querySelector('#thumbnails').content;
const launcher = demo.querySelector('.launcher');
const search = demo.querySelector('#search');
const clock = demo.querySelector('.clock');
const dashboardPopup = demo.querySelector('.dashboard-popup');
const stage = document.querySelector('.dashboard-stage');
const panel = stage.querySelector('.dashboard-panel');
const dashboard = setupDashboard(panel, clock);
const workspace = setupDesktop(document.querySelector('.hero'), tasks, windowContent, activate, closePopups,
  () => launcherDemo.update());
const launcherDemo = setupLauncher(document.querySelector('.launcher-panel'), tasks, activate, workspace);
setupSwitcher(switcher, launcherDemo, windowContent, task => {
  task.focus({ preventScroll: true });
  activate(task, false, false);
  document.querySelector('.hero').scrollIntoView({ block: 'nearest', behavior: 'instant' });
  demo.scrollIntoView({ block: 'nearest', behavior: 'instant' });
});
let previewTimer;

// Window identity is independent of the app, including in the hover preview.
function windowContent(task) {
  return thumbnails.querySelector(`[data-window="${task.dataset.window}"]`).cloneNode(true);
}

function closePopups() {
  clearTimeout(previewTimer);
  preview.hidden = true;
  if (!search.hidden) {
    search.hidden = true;
    launcherDemo.restore();
  }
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
  preview.querySelector('.thumbnail').replaceChildren(windowContent(task));
  windowInfo.querySelector('img').src = task.querySelector('img').src;
  windowInfo.querySelector('strong').textContent = title;
  windowInfo.querySelector('span').textContent = title === app ? status : app + ' · ' + status;
  preview.hidden = false;
}

function activate(task, toggle, previewWindow = true) {
  closePopups();
  task.hidden = false;
  const minimize = toggle && !workspace.cleared && task.getAttribute('aria-pressed') === 'true';
  tasks.forEach(item => item.setAttribute('aria-pressed', item === task && !minimize));
  task.classList.toggle('minimized', minimize);
  demo.querySelector(':scope > [role="status"]').textContent = task.textContent.trim() +
    (minimize ? ' minimized' : ' active');
  workspace.select(task, minimize);
  launcherDemo.update(minimize ? null : task);
  if (previewWindow && !workspace.playing) showPreview(task);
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
  task.addEventListener('click', () => activate(task, true, false));
}

function toggleLauncher() {
  const open = search.hidden;
  closePopups();
  if (!open) {
    launcher.focus({ preventScroll: true });
    return;
  }
  search.hidden = false;
  launcher.setAttribute('aria-expanded', 'true');
  launcherDemo.show(search);
  demo.scrollIntoView({ block: 'nearest', behavior: 'instant' });
  search.scrollIntoView({ block: 'nearest', behavior: 'instant' });
}
launcher.addEventListener('click', toggleLauncher);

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
  if (event.isComposing || event.defaultPrevented || setup.open || switcher.open) return;
  if ((event.code === 'Space' || event.key === ' ') && event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
    if (!search.contains(event.target) && event.target.closest?.('input, select, textarea, [contenteditable]')) return;
    event.preventDefault();
    if (!event.repeat) toggleLauncher();
    return;
  }
  if (workspace.playing && search.hidden && dashboardPopup.hidden && event.altKey &&
      !event.metaKey && !event.shiftKey && !event.target.closest?.('input, select, textarea, [contenteditable], .content')) {
    workspace.shortcut(event);
  }
  if (event.key !== 'Escape') return;
  if (workspace.playing && search.hidden && dashboardPopup.hidden && !event.target.closest?.('.content')) {
    workspace.leave();
    return;
  }
  if (!search.hidden) {
    // Keep the search field's native Escape action from clearing the restored example.
    event.preventDefault();
    launcher.focus({ preventScroll: true });
  }
  if (!dashboardPopup.hidden) clock.focus({ preventScroll: true });
  closePopups();
});
// Opening the on-screen keyboard can change viewport height while searching.
let viewportWidth = window.innerWidth;
window.addEventListener('resize', () => {
  if (viewportWidth !== window.innerWidth) closePopups();
  viewportWidth = window.innerWidth;
});
