// The two windows framing the headline become part of the working desktop.
// Reuse the taskbar's window titles, artwork and thumbnail contents.
function setupDesktop(hero, tasks, thumbnails, activate, closePopups) {
  const desktop = hero.querySelector('#desktop');
  const controls = hero.querySelector('.arrange');
  const layouts = controls.querySelectorAll('[data-layout]');
  const reveal = controls.querySelector('.show-desktop');
  const start = hero.querySelector('.try-demo');
  const exit = hero.querySelector('.leave-demo');
  const frames = new Map();
  const featured = new Set(['Safari', 'Notes']);
  let selected;
  let layer = 0;
  let drag;

  function createFrame(task) {
    const app = task.dataset.app;
    const title = task.querySelector('span').textContent;
    const frame = document.createElement('div');
    frame.className = 'desk-window ' + app.toLowerCase();
    const bar = document.createElement('button');
    bar.className = 'titlebar';
    bar.textContent = app;
    bar.setAttribute('aria-label', app === title ? app : app + ', ' + title);
    const icon = task.querySelector('img').cloneNode();
    icon.alt = '';
    const sheet = thumbnails.querySelector('[data-app="' + app + '"]').cloneNode(true);
    sheet.removeAttribute('data-app');
    sheet.setAttribute('aria-hidden', 'true');
    frame.append(bar, icon, sheet);
    frame.hidden = !featured.has(app);
    desktop.append(frame);
    frames.set(task, frame);

    frame.addEventListener('click', () => {
      if (exit.hidden) enter(task);
      else if (frame !== selected) activate(task, false, false);
    });
    bar.addEventListener('focus', () => {
      if (!exit.hidden && frame !== selected && bar.matches(':focus-visible')) activate(task, false, false);
    });
    bar.addEventListener('pointerdown', event => {
      if (exit.hidden || !event.isPrimary || event.button !== 0) return;
      activate(task, false, false);
      bar.setPointerCapture(event.pointerId);
      const rect = frame.getBoundingClientRect();
      drag = {
        frame, id: event.pointerId, bounds: desktop.getBoundingClientRect(),
        x: event.clientX, y: event.clientY,
        anchor: (event.clientX - rect.left) / rect.width,
        offset: event.clientY - rect.top
      };
    });
  }

  function onDrag(event) {
    if (!drag || drag.id !== event.pointerId) return;
    if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 4 && !drag.moving) return;
    const { frame, bounds, anchor, offset } = drag;
    if (!drag.moving) {
      drag.moving = true;
      frame.classList.add('dragging');
      delete frame.dataset.position;
    }
    const x = event.clientX - bounds.left;
    const y = event.clientY - bounds.top;
    frame.style.setProperty('--x', (x - frame.offsetWidth * anchor) / bounds.width * 100 + '%');
    frame.style.setProperty('--y', (y - offset) / bounds.height * 100 + '%');
    const halves = bounds.width > 500;
    desktop.dataset.snap = y < 16 ? 'fill' :
      halves && x < 20 ? 'left' : halves && x > bounds.width - 20 ? 'right' : '';
  }

  function endDrag(event) {
    if (!drag || (event && event.pointerId !== drag.id)) return;
    if (event?.type === 'pointerup' && desktop.dataset.snap) {
      drag.frame.dataset.position = desktop.dataset.snap;
    }
    drag.frame.classList.remove('dragging');
    delete desktop.dataset.snap;
    drag = null;
  }

  function showDesktop(clear) {
    desktop.classList.toggle('cleared', clear);
    reveal.setAttribute('aria-pressed', clear);
    reveal.querySelector('span').textContent = clear ? 'Show windows' : 'Show desktop';
    for (const button of layouts) button.disabled = clear || !selected;
  }

  function select(task, minimize) {
    if (exit.hidden) return;
    const frame = frames.get(task);
    selected?.classList.remove('front');
    frame.hidden = minimize;
    if (!minimize) {
      frame.style.zIndex = ++layer;
      frame.classList.add('front');
    }
    selected = minimize ? null : frame;
    showDesktop(false);
  }

  function enter(task) {
    exit.hidden = controls.hidden = false;
    hero.classList.add('playing');
    hero.scrollIntoView({ block: 'start', behavior: 'instant' });
    for (const [item, frame] of frames) {
      if (!frame.hidden) item.classList.remove('minimized');
    }
    activate(task, false, false);
    selected.querySelector('.titlebar').focus({ preventScroll: true });
  }

  function leave() {
    endDrag();
    closePopups();
    hero.classList.remove('playing');
    exit.hidden = controls.hidden = true;
    selected?.classList.remove('front');
    selected = null;
    layer = 0;
    showDesktop(false);
    for (const [task, frame] of frames) {
      frame.style.removeProperty('--x');
      frame.style.removeProperty('--y');
      frame.style.removeProperty('z-index');
      delete frame.dataset.position;
      frame.hidden = !featured.has(task.dataset.app);
    }
    start.focus({ preventScroll: true });
  }

  tasks.forEach(createFrame);
  desktop.addEventListener('pointermove', onDrag);
  desktop.addEventListener('pointerup', endDrag);
  desktop.addEventListener('pointercancel', endDrag);
  desktop.addEventListener('lostpointercapture', endDrag);
  reveal.addEventListener('click', () => showDesktop(!desktop.classList.contains('cleared')));
  for (const button of layouts) {
    button.addEventListener('click', () => {
      if (button.dataset.layout === 'restore') delete selected.dataset.position;
      else selected.dataset.position = button.dataset.layout;
    });
  }
  start.hidden = false;
  start.addEventListener('click', () => enter(tasks.find(task => task.dataset.app === 'Safari')));
  exit.addEventListener('click', leave);
  hero.querySelector('.brand').addEventListener('click', () => {
    if (!exit.hidden) leave();
  });
  return {
    select, leave,
    get playing() { return !exit.hidden; },
    get cleared() { return desktop.classList.contains('cleared'); }
  };
}
