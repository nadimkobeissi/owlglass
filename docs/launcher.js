// Use the same match order as the macOS launcher. All sample names are local.
function launcherRank(item, query) {
  const name = item.name.toLowerCase();
  const app = item.kind === 'window' ? item.task.dataset.app.toLowerCase() : '';
  if (name === query) return 0;
  if (name.startsWith(query)) return 1;
  if (query.split(' ').every(word => name.includes(word) || app.includes(word))) return 2;
  if (item.kind === 'folder' || item.kind === 'file') return -1;
  return abbreviation(item.name, query)?.rank ?? abbreviation(app, query)?.rank ?? -1;
}

function abbreviation(text, query) {
  if (!/^[a-z]{3,32}$/.test(query)) return null;
  const initials = [];
  const letters = [];
  for (let i = 0; i < text.length; i++) {
    const letter = text[i].toLowerCase();
    if (letter === query[initials.length] && (!i || /[A-Z]/.test(text[i]) || !/[a-z]/i.test(text[i - 1]))) {
      initials.push(i);
      if (initials.length === query.length) return { rank: 3, indexes: initials };
    }
    if (letter === query[letters.length]) letters.push(i);
  }
  return letters.length === query.length ? { rank: 4, indexes: letters } : null;
}

function highlightedText(text, query) {
  const fragment = document.createDocumentFragment();
  const indexes = new Set();
  for (const word of query.split(' ')) {
    const start = text.toLowerCase().indexOf(word);
    if (start >= 0) for (let i = 0; i < word.length; i++) indexes.add(start + i);
  }
  if (!indexes.size) abbreviation(text, query)?.indexes.forEach(i => indexes.add(i));
  for (let i = 0; i < text.length;) {
    const marked = indexes.has(i);
    const start = i++;
    while (i < text.length && indexes.has(i) === marked) i++;
    const run = text.slice(start, i);
    if (marked) {
      const mark = document.createElement('mark');
      mark.textContent = run;
      fragment.append(mark);
    } else fragment.append(run);
  }
  return fragment;
}

function sampleLocations() {
  const locations = [
    ['~/Documents'], ['~/Desktop'], ['~/Downloads'], ['/Applications'],
    ['~/Documents/Posters'], ['~/Desktop/Orbit Studio'], ['~/Downloads/Fonts'],
    ['~/Documents/Posters/Orbit.pdf', 'orbit'], ['~/Downloads/Orbit.pdf', 'orbit'],
    ['~/Documents/Posters/Echo.pdf', 'echo'], ['~/Documents/Posters/Fold.pdf', 'fold'],
    ['~/Downloads/Tickets.pdf'], ['~/Downloads/Receipt 2026.pdf'],
    ['~/Desktop/Orbit Studio/Knot.blend'], ['~/Desktop/Orbit Studio/Orbit 2048×2048.png', 'orbit'],
    ['~/Documents/Code/orbit/src/knot.ts'], ['~/Documents/Guest list.numbers']
  ];
  return locations.map(([path, artwork]) => {
    const name = path.split('/').pop();
    const kind = name.includes('.') ? 'file' : 'folder';
    return { name, kind, path, artwork, parent: path.slice(0, path.lastIndexOf('/')) || '/' };
  });
}

// The embedded example and the taskbar popup share windows, pins and favorites.
// Keep their queries separate, and never query the visitor's filesystem.
function setupLauncher(panel, tasks, activate, workspace) {
  const stage = panel.parentElement;
  const find = selector => panel.querySelector(selector);
  const input = find('input[type="search"]');
  const scope = find('select');
  const clear = find('.clear-search');
  const results = find('.results');
  const empty = find('.no-matches');
  const samples = find('.queries');
  const options = find('.folder-options');
  const access = find('.folder-access');
  const feedback = find('.search-feedback');
  const action = find('.submit-action');
  const actions = find('.show-actions');
  const menu = find('.item-actions');
  const settings = find('.launcher-settings');
  const done = find('.launcher-done');
  const preview = find('.file-preview');
  const popup = () => panel.parentElement !== stage;
  const focus = element => element.focus({ preventScroll: true });
  const windows = tasks.map(task => ({ name: task.textContent.trim(), task, kind: 'window' }));
  const locations = sampleLocations();
  const systemApps = { Finder: '/System/Library/CoreServices', Messages: '/System/Applications' };
  const apps = [...new Set(tasks.map(task => task.dataset.app))].sort().map(name => ({
    name, task: tasks.find(task => task.dataset.app === name), kind: 'app',
    path: (systemApps[name] || '/Applications') + '/' + name + '.app'
  }));
  const appOf = item => apps.find(app => app.name === item.task.dataset.app);
  const recent = windows.slice();
  const pins = [windows.find(item => item.task.dataset.window === 'posters'), apps.find(app => app.name === 'Safari')];
  const favorites = new Set();
  const prompts = { All: 'Search or calculate', Windows: 'Search windows', Apps: 'Search apps',
    Files: 'Search files and folders', Commands: 'Search commands' };
  let hits = [];
  let selected = 0;
  let inlineSearch;
  let query = '';

  function status(item) {
    if (item.kind !== 'window') return '';
    if (item.task.classList.contains('minimized')) return 'Minimized';
    if (workspace.cleared) return 'Hidden';
    return item.task.getAttribute('aria-pressed') === 'true' ? 'Active' : '';
  }

  function verb(item) {
    if (item.kind === 'result') return 'Copy';
    if (item.kind === 'command') return 'Run';
    if (item.kind !== 'window') return 'Open';
    return ['Minimized', 'Hidden'].includes(status(item)) ? 'Restore' : 'Switch';
  }

  function groups(text) {
    const sections = [];
    const filter = scope.value;
    const all = filter === 'All';
    const available = recent.filter(item => !item.task.hidden);
    const allowed = [...options.querySelectorAll(':checked')].map(box => box.value);
    const visible = locations.filter(item => !item.path.startsWith('~/') || allowed.includes(item.path.split('/')[1]));
    query = text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/\s+/g, ' ');
    function add(title, items, rank = false) {
      if (rank && query) {
        const buckets = [[], [], [], [], []];
        for (const item of items) buckets[launcherRank(item, query)]?.push(item);
        items = buckets.flat();
      }
      if (items.length) sections.push({ title, items });
    }
    if (all && !text) {
      const previous = available.find(item => status(item) !== 'Active');
      if (previous) add('Switch back', [previous]);
      add('Pinned', pins.filter(item => item !== previous));
      add('Windows', available.filter(item => item !== previous && !pins.includes(item)));
      add('Favorite folders', visible.filter(item => favorites.has(item)));
      return sections;
    }
    if ((all || filter === 'Files') && /^(~\/|\/|~$)/.test(text)) {
      const path = text.replace(/\/+$/, '').toLowerCase();
      const exact = visible.filter(item => item.path.toLowerCase() === path);
      add('Folders', exact.filter(item => item.kind === 'folder'));
      add('Files', exact.filter(item => item.kind === 'file'));
      return sections;
    }
    if (all) {
      const answer = calculationResult(text);
      if (answer !== null) add('Result', [{ name: answer, kind: 'result' }]);
      add('Apps and windows', [...apps, ...available], true);
    }
    if (filter === 'Windows') add('Windows', available, true);
    if (filter === 'Apps') add('Applications', apps, true);
    if (all || filter === 'Commands') {
      const commands = [workspace.cleared ? 'Restore Windows' : 'Show Desktop',
        'OwlGlass Settings', 'Keyboard Shortcuts', 'Folder Access'];
      add('Commands', commands.map(name => ({ name, kind: 'command' })), true);
    }
    if (all || filter === 'Files') {
      if (text && query.split(' ').length <= 32) {
        add('Folders', visible.filter(item => item.kind === 'folder'), true);
        add('Files', visible.filter(item => item.kind === 'file'), true);
      } else if (!text) add('Favorite folders', visible.filter(item => favorites.has(item)));
    }
    return sections;
  }

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const use = document.createElementNS(svg.namespaceURI, 'use');
    use.setAttribute('href', '#' + name + '-icon');
    svg.setAttribute('aria-hidden', 'true');
    svg.append(use);
    return svg;
  }

  function artwork(item) {
    if (item.task || item.artwork) {
      const image = item.task ? item.task.querySelector('img').cloneNode() : new Image();
      if (item.artwork) image.src = 'assets/' + item.artwork + '.svg';
      image.alt = '';
      return image;
    }
    return icon(item.kind);
  }

  function select(index, scroll = false) {
    results.querySelector('[aria-selected="true"]')?.setAttribute('aria-selected', 'false');
    selected = index;
    const row = results.querySelectorAll('[role="option"]')[index];
    row.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', row.id);
    action.querySelector('span').textContent = verb(hits[index]);
    if (scroll) row.scrollIntoView({ block: 'nearest', behavior: 'instant' });
  }

  function resultRow(item, index) {
    const row = document.createElement('button');
    row.className = 'match ' + item.kind;
    row.id = 'match-' + index;
    row.tabIndex = -1;
    row.setAttribute('role', 'option');
    row.setAttribute('aria-selected', 'false');
    const title = document.createElement('span');
    const name = document.createElement('span');
    name.append(highlightedText(item.name, item.kind === 'result' ? '' : query));
    title.append(name);
    const subtitle = item.kind === 'window' ? item.task.dataset.app : item.parent;
    if (subtitle && subtitle !== item.name) {
      const line = document.createElement('small');
      line.append(highlightedText(subtitle, item.kind === 'window' ? query : ''));
      title.append(line);
    }
    row.append(artwork(item), title);
    const meta = document.createElement('small');
    meta.className = 'match-meta';
    if (status(item)) meta.append(status(item));
    if (pins.includes(item)) {
      const pin = document.createElement('span');
      pin.className = 'pinned';
      pin.append(icon('pin'), item.kind === 'app' ? 'App' : 'Window');
      pin.setAttribute('aria-label', 'Pinned ' + item.kind);
      meta.append(pin);
    }
    if (favorites.has(item)) {
      const favorite = icon('favorite');
      favorite.removeAttribute('aria-hidden');
      favorite.setAttribute('aria-label', 'Favorite folder');
      meta.append(favorite);
    }
    if (item.kind === 'result') meta.append(icon('copy'));
    const more = document.createElement('span');
    more.className = 'item-more';
    more.setAttribute('aria-hidden', 'true');
    more.title = 'Actions (⌘K)';
    more.append(icon('more'));
    row.append(meta, more);
    row.addEventListener('mousedown', event => event.preventDefault());
    row.addEventListener('click', event => {
      select(index);
      if (more.contains(event.target)) showMenu(item);
      else open(item);
    });
    row.addEventListener('contextmenu', event => {
      event.preventDefault();
      select(index);
      showMenu(item);
    });
    return row;
  }

  function render(keep) {
    closeMenu();
    feedback.textContent = '';
    find('.scope span').textContent = scope.value;
    input.placeholder = prompts[scope.value];
    const tooLong = exceedsByteLimit(input.value, 1024);
    const sections = tooLong ? [] : groups(input.value.trim());
    results.replaceChildren();
    hits = [];
    for (const section of sections) {
      const group = document.createElement('div');
      group.setAttribute('role', 'group');
      group.setAttribute('aria-label', section.title);
      const heading = document.createElement('b');
      heading.textContent = section.title;
      heading.setAttribute('aria-hidden', 'true');
      group.append(heading);
      for (const item of section.items) {
        group.append(resultRow(item, hits.length));
        hits.push(item);
      }
      results.append(group);
    }
    clear.hidden = !input.value;
    empty.hidden = hits.length !== 0;
    empty.querySelector('span').textContent = tooLong ? 'Search text is too long' :
      !input.value && scope.value === 'Files' ? 'Try a sample path like ~/Downloads' : 'No matches in the demo';
    access.hidden = tooLong || !input.value.trim() || !['Files', 'All'].includes(scope.value);
    find('.navigate').hidden = hits.length < 2;
    action.hidden = actions.hidden = !hits.length;
    input.setAttribute('aria-expanded', hits.length > 0);
    input.removeAttribute('aria-activedescendant');
    results.scrollTop = 0;
    if (hits.length) select(Math.max(0, hits.indexOf(keep)), !!keep);
  }

  function orderTasks() {
    // Resolve window pins before app pins, keeping the numbered shortcuts
    // aligned with the visible order after pinning, closing or reopening.
    const ordered = new Set();
    for (const pin of pins) {
      if (pin.kind === 'window') ordered.add(pin.task);
      else for (const item of windows) {
        if (appOf(item) === pin && !pins.includes(item)) ordered.add(item.task);
      }
    }
    for (const task of tasks) ordered.add(task);
    const bar = tasks[0].parentElement;
    let slot = 0;
    for (const task of ordered) {
      if (!task.hidden) task.dataset.slot = ++slot;
      if (workspace.playing) task.setAttribute('aria-keyshortcuts', 'Alt+' + task.dataset.slot);
    }
    bar.append(...ordered);
  }

  function update(task) {
    if (task) {
      const index = recent.findIndex(item => item.task === task);
      recent.unshift(...recent.splice(index, 1));
    }
    if (done.hidden) render();
  }

  function pin(item) {
    const index = pins.indexOf(item);
    if (index >= 0) pins.splice(index, 1);
    else pins.unshift(item);
    orderTasks();
    render(item);
    feedback.textContent = item.name + (index >= 0 ? ' unpinned.' :
      item.kind === 'app' ? ' pinned as an app in the demo.' : ' pinned as a window in the demo.');
  }

  function hide(items, close) {
    for (const item of items) {
      item.task.hidden = close;
      item.task.classList.toggle('minimized', !close);
      if (close && pins.includes(item)) pins.splice(pins.indexOf(item), 1);
      workspace.hide(item.task);
    }
    if (close) orderTasks();
    render();
    feedback.textContent = close ? 'Closed in the demo. Choose Apps to reopen.' : items[0].name + ' minimized.';
  }

  async function copy(text) {
    try {
      await navigator.clipboard.writeText(text);
      feedback.textContent = 'Copied ' + text;
    } catch {
      feedback.textContent = text;
      window.getSelection().selectAllChildren(feedback);
    }
  }

  function detail(view, restoreFocus = true) {
    const show = !!view;
    options.hidden = view !== options;
    preview.hidden = view !== preview;
    results.hidden = samples.hidden = settings.hidden = find('#search-help').hidden = show;
    done.hidden = !show;
    input.disabled = scope.disabled = show;
    if (show) {
      clear.hidden = empty.hidden = true;
      feedback.textContent = '';
      input.setAttribute('aria-expanded', 'false');
      input.removeAttribute('aria-activedescendant');
      view.scrollTop = 0;
      focus(view.querySelector('input') || done);
    } else {
      render(restoreFocus ? hits[selected] : null);
      if (restoreFocus) focus(input);
    }
  }

  function showFile(item, reveal = false) {
    const heading = document.createElement('b');
    heading.textContent = reveal ? 'Show in Finder' : item.kind === 'file' ? 'Quick Look' : 'Finder';
    const name = document.createElement('strong');
    name.textContent = item.name;
    const path = document.createElement('small');
    path.textContent = item.path;
    preview.replaceChildren(heading, artwork(item), name, path);
    if (item.kind === 'folder' && !reveal) {
      const children = item.path === '/Applications' ? apps : locations.filter(file => file.parent === item.path);
      for (const child of children) {
        const button = document.createElement('button');
        button.append(artwork(child), child.name);
        button.addEventListener('click', () => {
          if (child.kind === 'app') {
            detail(null);
            open(child);
          } else showFile(child);
        });
        preview.append(button);
      }
    }
    detail(preview);
  }

  function open(item) {
    if (!item) return;
    if (item.kind === 'command') {
      if (item.name === 'Show Desktop' || item.name === 'Restore Windows') workspace.toggleDesktop();
      else {
        detail(options);
        if (item.name === 'Keyboard Shortcuts') options.scrollTop = options.scrollHeight;
      }
    } else if (item.task) {
      const window = item.kind === 'app' ? recent.find(w => !w.task.hidden && appOf(w) === item) || item : item;
      const task = window.task;
      const fromBar = popup();
      if (task.hidden) {
        task.hidden = false;
        orderTasks();
      }
      if (fromBar) focus(task);
      activate(task, false, fromBar);
      if (!fromBar) feedback.textContent = task.textContent.trim() + ' is active in the taskbar demo.';
    } else if (item.kind === 'result') copy(item.name);
    else showFile(item);
  }

  function closeMenu() {
    menu.hidden = true;
    actions.setAttribute('aria-expanded', 'false');
  }

  function showMenu(item) {
    if (!item) return;
    const title = document.createElement('b');
    title.textContent = item.name;
    menu.replaceChildren(title);
    menu.setAttribute('aria-label', 'Actions for ' + item.name);
    function add(label, run, shortcut) {
      const button = document.createElement('button');
      button.setAttribute('role', 'menuitem');
      button.tabIndex = -1;
      button.textContent = label;
      if (shortcut) {
        const key = document.createElement('kbd');
        key.textContent = shortcut;
        button.append(key);
      }
      button.addEventListener('click', () => {
        closeMenu();
        focus(input);
        run();
      });
      menu.append(button);
    }
    function pinAction(hit, kind) {
      add((pins.includes(hit) ? 'Unpin ' : 'Pin ') + kind, () => pin(hit));
    }
    if (item.kind === 'window') {
      const app = appOf(item);
      add(verb(item) === 'Restore' ? 'Restore' : 'Bring to Front', () => open(item));
      pinAction(item, 'Window');
      pinAction(app, 'App');
      if (verb(item) !== 'Restore') {
        if (matchMedia('(min-width: 541px)').matches) {
          add('Left Half', () => workspace.arrange(item.task, 'left'));
          add('Right Half', () => workspace.arrange(item.task, 'right'));
        }
        add('Fill Screen', () => workspace.arrange(item.task, 'fill'));
        add('Minimize', () => hide([item], false));
      }
      add('Close Window', () => hide([item], true));
    } else if (item.kind === 'result') {
      add('Copy Result', () => copy(item.name));
      add('Copy Expression', () => copy(input.value));
    } else if (item.kind === 'command') {
      add(item.name, () => open(item));
    } else {
      add('Open', () => open(item));
      if (item.kind === 'app') pinAction(item, 'App');
      if (item.kind === 'file') {
        add('Quick Look', () => showFile(item));
        add('Open With…', () => {
          feedback.textContent = 'On your Mac, choose an installed app to open ' + item.name + '.';
        });
      }
      add('Show in Finder', () => showFile(item, true), '⌘↵');
      if (item.kind === 'app') {
        const running = windows.filter(w => !w.task.hidden && appOf(w) === item);
        if (running.length && item.name !== 'Finder') add('Quit ' + item.name, () => hide(running, true));
      } else {
        add('Copy Path', () => copy(item.path));
      }
      if (item.kind === 'folder') {
        add('Open in Terminal', () => {
          feedback.textContent = 'On your Mac, Terminal opens in ' + item.path + '.';
        });
        add(favorites.has(item) ? 'Remove from Favorites' : 'Add to Favorites', () => {
          if (favorites.has(item)) favorites.delete(item);
          else favorites.add(item);
          render(item);
          feedback.textContent = favorites.has(item) ? 'Added to Favorite Folders.' : 'Removed from Favorite Folders.';
        });
      }
    }
    menu.hidden = false;
    menu.scrollTop = 0;
    actions.setAttribute('aria-expanded', 'true');
    focus(menu.querySelector('button'));
  }

  function setSearch(text, filter = 'All') {
    input.value = text;
    scope.value = filter;
    render();
    focus(input);
  }

  input.addEventListener('input', () => render());
  scope.addEventListener('change', () => setSearch(input.value, scope.value));
  clear.addEventListener('click', () => setSearch('', scope.value));
  for (const example of samples.querySelectorAll('button')) {
    example.addEventListener('click', () => setSearch(example.textContent));
  }
  actions.addEventListener('click', () => {
    if (menu.hidden) showMenu(hits[selected]);
    else { closeMenu(); focus(input); }
  });
  action.addEventListener('click', () => open(hits[selected]));
  for (const button of [settings, access]) button.addEventListener('click', () => detail(options));
  done.addEventListener('click', () => detail(null));
  document.addEventListener('pointerdown', event => {
    if (!menu.hidden && !menu.contains(event.target) && !actions.contains(event.target)) closeMenu();
  });
  panel.addEventListener('keydown', event => {
    if (event.isComposing || (event.target === scope && event.key !== 'Escape')) return;
    const key = event.key;
    const shortcut = event.metaKey || event.ctrlKey;
    if (!menu.hidden) {
      const items = [...menu.querySelectorAll('button')];
      const index = items.indexOf(document.activeElement);
      if (key === 'Escape' || key === 'Tab' || (shortcut && key.toLowerCase() === 'k')) {
        closeMenu();
        focus(input);
      } else if (key === 'ArrowDown' || key === 'ArrowUp') {
        const next = items[(index + (key === 'ArrowDown' ? 1 : -1) + items.length) % items.length];
        next.focus();
      } else return;
    } else if (key === 'Escape') {
      if (!done.hidden) detail(null);
      else if (input.value || scope.value !== 'All') setSearch('');
      else return;
    } else if (!done.hidden || !hits.length) return;
    else if (shortcut && key.toLowerCase() === 'k') showMenu(hits[selected]);
    else if (event.target !== input) return;
    else if (key === 'Enter') {
      if (!shortcut) open(hits[selected]);
      else if (hits[selected].path) showFile(hits[selected], true);
    } else if (key === 'ArrowDown' || key === 'ArrowUp') {
      feedback.textContent = '';
      select((selected + (key === 'ArrowDown' ? 1 : -1) + hits.length) % hits.length, true);
    } else return;
    event.preventDefault();
  });

  render();
  panel.hidden = false;
  return {
    update,
    get recentWindows() {
      return recent.filter(item => !item.task.hidden).map(item => ({ ...item, status: status(item) }));
    },
    show(container) {
      inlineSearch = { text: input.value, scope: scope.value };
      container.append(panel);
      input.value = '';
      scope.value = 'All';
      detail(null, false);
      focus(input);
    },
    restore() {
      stage.append(panel);
      input.value = inlineSearch.text;
      scope.value = inlineSearch.scope;
      detail(null, false);
    }
  };
}
