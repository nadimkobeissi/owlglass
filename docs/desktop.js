// The two Finder windows in the introduction become part of the working desktop.
// Reuse the taskbar's window titles, artwork and thumbnail contents.
function setupDesktop(hero, tasks, windowContent, activate, closePopups, desktopChanged) {
  const desktop = hero.querySelector('#desktop');
  const controls = hero.querySelector('.arrange');
  const layouts = controls.querySelectorAll('[data-layout]');
  const leftHalf = controls.querySelector('[data-layout="left"]');
  const reveal = controls.querySelector('.show-desktop');
  const start = hero.querySelector('.try-demo');
  const exit = hero.querySelector('.leave-demo');
  const frames = new Map();
  const folders = tasks.filter(task => task.dataset.app === 'Finder');
  const models = new Map();
  let selected;
  let layer = 0;
  let drag;

  function createFrame(task, index) {
    const app = task.dataset.app;
    const title = task.querySelector('span').textContent;
    const frame = document.createElement('div');
    frame.className = 'desk-window ' + task.dataset.window;
    const bar = document.createElement('button');
    bar.className = 'titlebar';
    const label = document.createElement('span');
    label.textContent = title;
    bar.append(label);
    bar.setAttribute('aria-label', app === title ? app : app + ', ' + title);
    const icon = task.querySelector('img').cloneNode();
    icon.alt = '';
    const sheet = windowContent(task);
    sheet.setAttribute('aria-hidden', 'true');
    const shape = sheet.querySelector('.trefoil');
    if (shape) models.set(frame, shape);
    frame.append(bar, icon, sheet);
    task.dataset.slot = index + 1;
    desktop.append(frame);
    frames.set(task, frame);

    frame.addEventListener('click', () => {
      if (exit.hidden) enter(task);
      else if (frame !== selected) activate(task, false, false);
    });
    frame.addEventListener('focusin', event => {
      if (!exit.hidden && frame !== selected && event.target.matches(':focus-visible')) activate(task, false, false);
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

  // Keep the front window in sync with the underline, even before entering the demo.
  function showStack() {
    const active = tasks.find(task => task.getAttribute('aria-pressed') === 'true');
    const order = new Set([active, ...folders, ...tasks]);
    const [front, back] = [...order].filter(task => task && !task.hidden && !task.classList.contains('minimized'));
    for (const [task, frame] of frames) {
      frame.hidden = task !== front && task !== back;
      frame.classList.toggle('front', task === front);
    }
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
    const side = x < 20 ? 'left' : x > bounds.width - 20 ? 'right' : '';
    const edge = y < 24 ? 'top' : y > bounds.height - 24 ? 'bottom' : '';
    if (side && leftHalf.offsetWidth) {
      desktop.dataset.snap = edge ? edge + '-' + side : side;
    } else {
      desktop.dataset.snap = y < 16 ? 'fill' : '';
    }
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
    const changed = desktop.classList.contains('cleared') !== clear;
    desktop.classList.toggle('cleared', clear);
    reveal.setAttribute('aria-pressed', clear);
    reveal.querySelector('span').textContent = clear ? 'Show windows' : 'Show desktop';
    for (const button of layouts) button.disabled = clear || !selected;
    if (changed) desktopChanged();
  }

  function select(task, minimize) {
    const frame = frames.get(task);
    if (exit.hidden) {
      showStack();
      return;
    }
    selected?.classList.remove('front');
    frame.hidden = minimize;
    if (!minimize) {
      frame.style.zIndex = ++layer;
      frame.classList.add('front');
    }
    selected = minimize ? null : frame;
    showDesktop(false);
    for (const [view, shape] of models) {
      if (view.hidden) continue;
      models.delete(view);
      enableOrbit(shape);
    }
  }

  function enter(task) {
    exit.hidden = controls.hidden = false;
    hero.classList.add('playing');
    hero.scrollIntoView({ block: 'start', behavior: 'instant' });
    for (const [item, frame] of frames) {
      frame.classList.remove('front');
      item.setAttribute('aria-keyshortcuts', 'Alt+' + item.dataset.slot);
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
      task.removeAttribute('aria-keyshortcuts');
    }
    showStack();
    start.focus({ preventScroll: true });
  }

  function shortcut(event) {
    if (drag) return;
    // Option can turn event.key into a symbol, so use the physical digit key.
    if (!event.ctrlKey) {
      const task = tasks.find(item => !item.hidden && event.code === 'Digit' + item.dataset.slot);
      if (!task) return;
      event.preventDefault();
      activate(task, false, false);
      selected.querySelector('.titlebar').focus({ preventScroll: true });
    } else {
      const button = [...layouts].find(item =>
        item.getAttribute('aria-keyshortcuts') === 'Control+Alt+' + event.key);
      if (!button || button.disabled || !button.offsetWidth) return;
      event.preventDefault();
      button.click();
    }
  }

  tasks.forEach(createFrame);
  showStack();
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
  function initialTask() {
    return tasks.find(task => task.getAttribute('aria-pressed') === 'true') || tasks.find(task => !task.hidden) || tasks[0];
  }
  start.addEventListener('click', () => enter(initialTask()));
  exit.addEventListener('click', leave);
  hero.querySelector('.brand').addEventListener('click', () => {
    if (!exit.hidden) leave();
  });
  return {
    select, leave, shortcut,
    arrange(task, position) {
      if (exit.hidden) enter(task);
      else activate(task, false, false);
      selected.dataset.position = position;
      hero.scrollIntoView({ block: 'start', behavior: 'instant' });
    },
    hide(task) {
      const frame = frames.get(task);
      if (selected === frame) {
        selected.classList.remove('front');
        selected = null;
        showDesktop(false);
      }
      frame.hidden = true;
      task.setAttribute('aria-pressed', 'false');
      if (exit.hidden) showStack();
    },
    toggleDesktop() {
      if (exit.hidden) enter(initialTask());
      closePopups();
      reveal.click();
      reveal.focus({ preventScroll: true });
      hero.scrollIntoView({ block: 'start', behavior: 'instant' });
    },
    get playing() { return !exit.hidden; },
    get cleared() { return desktop.classList.contains('cleared'); }
  };
}
