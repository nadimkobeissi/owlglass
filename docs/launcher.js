function exceedsByteLimit(text, limit) {
  return text.length > limit || new TextEncoder().encode(text).length > limit;
}

// Parse the launcher's arithmetic grammar. Anything else stays a name search.
function calculationResult(query, locale = navigator.language) {
  if (!/[+\-−*×/÷%^]/u.test(query) || exceedsByteLimit(query, 256)) return null;
  const format = new Intl.NumberFormat(locale, { useGrouping: false, maximumSignificantDigits: 16 });
  const decimal = format.formatToParts(1.5).find(part => part.type === 'decimal').value;
  const text = decimal === ',' ? query.replaceAll(',', '.') : query;
  const tokens = [...text.matchAll(/(\d+\.?\d*|\.\d+)(?:[eE]([+-]?\d{1,3}))?|\S/gu)];
  let pos = 0;
  let depth = 0;
  let calculated = false;

  function take(operators) {
    if (operators.includes(tokens[pos]?.[0])) return tokens[pos++][0];
  }

  // Use fixed-point decimals so rounding a binary float never changes a copied
  // integer or leaves a remainder in an expression like 0.1 + 0.2 - 0.3.
  const places = 128;
  const scale = 10n ** BigInt(places);
  // Decimal exponents run from -128 through 127.
  const limit = 10n ** 128n * scale;
  function checked(value) {
    if (value >= limit || value <= -limit) throw new RangeError();
    return value;
  }

  function quotient(a, b) {
    const result = a / b;
    if (a !== 0n && result === 0n) throw new RangeError();
    return checked(result);
  }

  function number() {
    const [, literal, exponent = '0'] = tokens[pos++] || [];
    if (!literal) throw new SyntaxError();
    const [whole, fraction = ''] = literal.split('.');
    const shift = places + Number(exponent) - fraction.length;
    const digits = BigInt(whole + fraction);
    return shift < 0 ? quotient(digits, 10n ** BigInt(-shift)) : checked(digits * 10n ** BigInt(shift));
  }

  function sum() {
    let value = product();
    let op;
    while ((op = take('+-−'))) {
      const right = product();
      value = checked(op === '+' ? value + right : value - right);
      calculated = true;
    }
    return value;
  }

  function product() {
    let value = factor();
    let op;
    while ((op = take('*/×÷'))) {
      const right = factor();
      value = op === '*' || op === '×' ? quotient(value * right, scale) : quotient(value * scale, right);
      calculated = true;
    }
    return value;
  }

  function factor() {
    if (++depth > 24) throw new RangeError();
    const sign = take('+-−');
    let value;
    if (take('(')) {
      value = sum();
      if (!take(')')) throw new SyntaxError();
    } else {
      value = number();
    }
    if (take('%')) {
      value = quotient(value, 100n);
      calculated = true;
    }
    if (take('^')) {
      const power = factor();
      if (power % scale || power < -128n * scale || power > 128n * scale) throw new RangeError();
      const base = power < 0n ? quotient(scale * scale, value) : value;
      const count = Math.abs(Number(power / scale));
      value = scale;
      for (let i = 0; i < count; i++) value = quotient(value * base, scale);
      calculated = true;
    }
    depth--;
    return sign === '-' || sign === '−' ? -value : value;
  }

  let value;
  try {
    value = sum();
  } catch (error) {
    if (error instanceof SyntaxError || error instanceof RangeError) return null;
    throw error;
  }
  if (!calculated || pos !== tokens.length) return null;
  const digits = (value < 0n ? -value : value).toString().padStart(places + 1, '0');
  const fraction = digits.slice(-places).replace(/0+$/, '');
  const exact = (value < 0n ? '-' : '') + digits.slice(0, -places) + (fraction ? '.' + fraction : '');
  if (exact.length <= 30) return exact.replace('.', decimal);
  const answer = format.format(exact);
  return answer.length > 30
    ? new Intl.NumberFormat(locale, { notation: 'scientific', maximumSignificantDigits: 16 }).format(exact)
    : answer;
}

// The app uses Spotlight. The site only filters these examples and the demo taskbar.
function setupLauncher(panel, tasks, activate) {
  const stage = panel.parentElement;
  const input = panel.querySelector('input[type="search"]');
  const clear = panel.querySelector('.clear-search');
  const results = panel.querySelector('.results');
  const empty = panel.querySelector('.no-matches');
  const samples = panel.querySelector('.queries');
  const options = panel.querySelector('.folder-options');
  const access = panel.querySelector('.folder-access');
  const feedback = panel.querySelector('.search-feedback');
  const navigate = panel.querySelector('.navigate');
  const action = panel.querySelector('.submit-action');
  // Show Finder once under Applications and both folders under Windows.
  const apps = tasks.filter((task, index) =>
    tasks.findIndex(item => item.dataset.app === task.dataset.app) === index
  ).map(task => ({ name: task.dataset.app, task, group: 'Applications' }));
  const windows = tasks.map(task => ({
    name: task.textContent.trim(), subtitle: task.dataset.app, task, group: 'Windows'
  }));
  const locations = [
    { name: 'Posters', parent: 'Documents', group: 'Folders' },
    { name: 'Orbit Studio', parent: 'Desktop', group: 'Folders' },
    { name: 'Fonts', parent: 'Downloads', group: 'Folders' },
    { name: 'Orbit.pdf', parent: 'Documents/Posters' },
    { name: 'Orbit.pdf', parent: 'Downloads' },
    { name: 'Echo.pdf', parent: 'Documents/Posters' },
    { name: 'Fold.pdf', parent: 'Documents/Posters' },
    { name: 'Tickets.pdf', parent: 'Downloads' },
    { name: 'Receipt 2026.pdf', parent: 'Downloads' },
    { name: 'Knot.blend', parent: 'Desktop/Orbit Studio' },
    { name: 'knot.ts', parent: 'Documents/Code/orbit/src' },
    { name: 'Orbit 2048×2048.png', parent: 'Desktop/Orbit Studio' },
    { name: 'Guest list.numbers', parent: 'Documents' }
  ].map(item => ({ group: 'Files', ...item, subtitle: '~/' + item.parent }));
  let hits = [];
  let selected = 0;
  let inlineQuery = samples.querySelector('button').textContent;

  function normalize(text) {
    return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
  }

  function matches(query) {
    if (!query) return [...windows, ...apps];
    const answer = calculationResult(query);
    const words = answer === null ? normalize(query).split(/\s+/) : [normalize(query)];
    const phrase = words.join(' ');
    const included = [...options.querySelectorAll(':checked')].map(box => box.value);
    const visible = words.length > 32 ? [] : locations.filter(item => included.includes(item.parent.split('/')[0]));

    // Rank exact names and prefixes first within each group. Paths are for display only.
    function ranked(items) {
      const ranks = [[], [], []];
      for (const item of items) {
        const name = normalize(item.name);
        const text = item.group === 'Windows' ? name + ' ' + normalize(item.subtitle) : name;
        if (words.every(word => text.includes(word))) {
          ranks[name === phrase ? 0 : name.startsWith(phrase) ? 1 : 2].push(item);
        }
      }
      return ranks.flat();
    }

    return [
      ...(answer === null ? [] : [{ name: answer, group: 'Result' }]),
      ...ranked(apps), ...ranked(windows),
      ...ranked(visible.filter(item => item.group === 'Folders')),
      ...ranked(visible.filter(item => item.group === 'Files'))
    ];
  }

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const use = document.createElementNS(svg.namespaceURI, 'use');
    use.setAttribute('href', '#' + name + '-icon');
    svg.setAttribute('aria-hidden', 'true');
    svg.append(use);
    return svg;
  }

  function select(index, scroll = false) {
    results.querySelector('[aria-selected="true"]')?.setAttribute('aria-selected', 'false');
    selected = index;
    const row = results.querySelectorAll('[role="option"]')[index];
    row.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', row.id);
    action.textContent = hits[index].group === 'Result' ? '↵ Copy result' : '↵ Open';
    if (scroll) row.scrollIntoView({ block: 'nearest', behavior: 'instant' });
  }

  async function open(index) {
    select(index);
    const hit = hits[index];
    if (hit.task) {
      const popup = panel.parentElement !== stage;
      if (popup) hit.task.focus({ preventScroll: true });
      activate(hit.task, false, popup);
      if (!popup) feedback.textContent = hit.task.textContent.trim() + ' is active in the taskbar demo.';
    } else if (hit.group === 'Result') {
      const row = results.querySelector('[aria-selected="true"]');
      try {
        await navigator.clipboard.writeText(hit.name);
        if (row.isConnected) feedback.textContent = 'Copied ' + hit.name;
      } catch {
        if (!row.isConnected) return;
        window.getSelection().selectAllChildren(row.querySelector('span'));
        feedback.textContent = 'Copy the selected answer with your device’s Copy command.';
      }
    } else {
      const target = hit.group === 'Folders' ? 'Finder' : 'its default app';
      feedback.textContent = 'On your Mac, “' + hit.name + '” opens in ' + target + '.';
    }
  }

  function render() {
    feedback.textContent = '';
    const tooLong = exceedsByteLimit(input.value, 1024);
    hits = tooLong ? [] : matches(input.value.trim());
    results.replaceChildren();
    clear.hidden = !input.value;
    empty.hidden = hits.length !== 0;
    if (!hits.length) empty.textContent = tooLong ? 'Search text is too long' : 'No matches in the demo';
    navigate.hidden = hits.length < 2;
    action.hidden = hits.length === 0;
    input.setAttribute('aria-expanded', hits.length > 0);
    input.removeAttribute('aria-activedescendant');
    let group;
    hits.forEach((hit, index) => {
      if (hit.group !== hits[index - 1]?.group) {
        group = document.createElement('div');
        group.setAttribute('role', 'group');
        group.setAttribute('aria-label', hit.group);
        const heading = document.createElement('b');
        heading.textContent = hit.group;
        heading.setAttribute('aria-hidden', 'true');
        group.append(heading);
        results.append(group);
      }
      const row = document.createElement('button');
      row.id = 'match-' + index;
      row.tabIndex = -1;
      row.setAttribute('role', 'option');
      row.setAttribute('aria-selected', 'false');
      const title = document.createElement('span');
      title.textContent = hit.name;
      if (hit.task) {
        const img = hit.task.querySelector('img').cloneNode();
        img.alt = '';
        row.append(img, title);
      } else if (hit.group === 'Result') {
        row.setAttribute('aria-label', 'Copy result ' + hit.name);
        row.append(icon('result'), title, icon('copy'));
      } else {
        row.append(icon(hit.group === 'Folders' ? 'folder' : 'file'), title);
      }
      if (hit.subtitle && hit.subtitle !== hit.name) {
        const subtitle = document.createElement('small');
        subtitle.textContent = hit.subtitle;
        row.append(subtitle);
      }
      row.addEventListener('mousedown', event => event.preventDefault());
      row.addEventListener('click', () => open(index));
      group.append(row);
    });
    if (hits.length) select(0);
    results.scrollTop = 0;
  }

  function setQuery(value) {
    input.value = value;
    render();
    input.focus({ preventScroll: true });
  }
  input.addEventListener('input', render);
  input.addEventListener('keydown', event => {
    if (event.isComposing || !hits.length) return;
    if (event.key === 'Enter') {
      event.preventDefault();
      open(selected);
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      feedback.textContent = '';
      select((selected + (event.key === 'ArrowDown' ? 1 : -1) + hits.length) % hits.length, true);
    }
  });
  clear.addEventListener('click', () => setQuery(''));
  for (const example of samples.querySelectorAll('button')) {
    example.addEventListener('click', () => setQuery(example.textContent));
  }

  function showFolders(show) {
    options.hidden = !show;
    results.hidden = samples.hidden = input.disabled = show;
    access.setAttribute('aria-expanded', show);
    access.querySelector('span').textContent = show ? 'Done' : 'Folder Access…';
    if (show) {
      feedback.textContent = '';
      empty.hidden = navigate.hidden = action.hidden = clear.hidden = true;
      input.setAttribute('aria-expanded', 'false');
      input.removeAttribute('aria-activedescendant');
      options.querySelector('input').focus({ preventScroll: true });
    } else {
      render();
    }
  }
  access.addEventListener('click', () => {
    showFolders(options.hidden);
    if (options.hidden) input.focus({ preventScroll: true });
  });
  input.value = inlineQuery;
  render();
  panel.hidden = false;
  return {
    show(popup) {
      inlineQuery = input.value;
      popup.append(panel);
      input.value = '';
      showFolders(false);
      input.focus({ preventScroll: true });
    },
    restore() {
      stage.append(panel);
      input.value = inlineQuery;
      showFolders(false);
    }
  };
}
