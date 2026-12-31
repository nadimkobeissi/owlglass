// Use the launcher's focus history, frozen for the duration of one switch.
// The on-screen shortcut keeps the browser out of the Mac's own ⌘Tab handling.
function setupSwitcher(dialog, launcher, windowContent, activate) {
  const tiles = dialog.querySelector('.switcher-tiles');
  const preview = dialog.querySelector('.switcher-preview');
  const caption = dialog.querySelector('.switcher-caption');
  const help = dialog.querySelector('#switcher-help');
  let windows;
  let selected;

  function select(index) {
    if (selected === index) return;
    const previous = tiles.children[selected];
    if (previous) {
      previous.tabIndex = -1;
      previous.setAttribute('aria-pressed', 'false');
    }
    selected = index;
    const tile = tiles.children[index];
    tile.tabIndex = 0;
    tile.setAttribute('aria-pressed', 'true');
    tile.focus({ preventScroll: true });

    const { task, name, status } = windows[index];
    const app = document.createElement('strong');
    app.textContent = task.dataset.app;
    caption.replaceChildren(app, '  ' + name + (status ? ' · ' + status : ''));
    const thumbnail = tile.querySelector('.thumbnail');
    preview.replaceChildren(thumbnail ? windowContent(task) : tile.querySelector('img').cloneNode());
  }

  function makeTile({ name, task, status }, index) {
    const button = document.createElement('button');
    button.tabIndex = -1;
    button.setAttribute('aria-pressed', 'false');
    button.setAttribute('aria-label', [name, task.dataset.app, status].filter(Boolean).join(', '));
    const image = document.createElement('div');
    image.className = 'switcher-image';
    image.setAttribute('aria-hidden', 'true');
    if (status !== 'Minimized' && status !== 'Hidden') {
      const thumbnail = document.createElement('div');
      thumbnail.className = 'thumbnail';
      thumbnail.append(windowContent(task));
      image.append(thumbnail);
    }
    image.append(task.querySelector('img').cloneNode());
    const title = document.createElement('span');
    title.textContent = name;
    button.append(image, title);
    // Opening the strip beneath a stationary pointer must preserve the initial choice.
    button.addEventListener('pointermove', event => {
      if (event.pointerType !== 'touch') select(index);
    });
    button.addEventListener('click', () => {
      dialog.close();
      activate(task);
    });
    return button;
  }

  function open() {
    windows = launcher.recentWindows;
    selected = -1;
    tiles.replaceChildren(...windows.map(makeTile));
    preview.hidden = tiles.hidden = help.hidden = !windows.length;
    dialog.showModal();
    if (!windows.length) {
      caption.textContent = 'All sample windows are closed. Choose Apps in the launcher to reopen one.';
      return;
    }
    select(windows.length > 1 && windows[0].status === 'Active' ? 1 : 0);
  }

  tiles.addEventListener('keydown', event => {
    const forward = event.key === 'ArrowRight' || event.key === 'ArrowDown';
    if (!forward && event.key !== 'ArrowLeft' && event.key !== 'ArrowUp') return;
    event.preventDefault();
    select((selected + (forward ? 1 : -1) + windows.length) % windows.length);
  });
  document.querySelector('.switcher-hint').hidden = false;
  for (const button of document.querySelectorAll('[aria-controls="window-switcher"]')) {
    button.hidden = false;
    button.addEventListener('click', open);
  }
}
