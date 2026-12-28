// The clock and the in-page example share one panel. All edits live in this tab.
function setupDashboard(panel, clock) {
  const gear = panel.querySelector('.gear');
  const settings = panel.querySelector('#dashboard-settings');
  const sections = panel.querySelector('.dashboard-sections');
  const name = settings.querySelector('input');
  const choice = settings.querySelector('select');
  const status = panel.querySelector('[role="status"]');
  const player = setupPlayer(panel.querySelector('.player'), choice);
  const timer = setupTimer(panel.querySelector('#timers'), clock, settings.querySelector('[aria-controls="timers"]'), status);
  const agenda = setupAgenda(panel, status);
  let visible = false;

  function updateGreeting(now) {
    const hour = now.getHours();
    const greeting = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
    panel.querySelector('.greeting').textContent = greeting + ', ' + (name.value.trim() || name.placeholder);
  }

  function updateTime(now, time) {
    updateGreeting(now);
    panel.querySelector('.full-date').textContent = now.toLocaleDateString('en-US', {
      weekday: 'long', month: 'long', day: 'numeric'
    });
    const display = panel.querySelector('time');
    display.textContent = time;
    display.dateTime = now.toISOString();
    agenda.updateDay(now);
  }

  function setVisible(value) {
    visible = value;
    player.setVisible(visible && settings.hidden);
    timer.setVisible(visible && settings.hidden);
  }

  function toggleSettings() {
    settings.hidden = !settings.hidden;
    sections.hidden = !settings.hidden;
    gear.setAttribute('aria-expanded', !settings.hidden);
    setVisible(visible);
    if (settings.hidden) gear.focus({ preventScroll: true });
  }
  gear.addEventListener('click', toggleSettings);
  settings.querySelector('button').addEventListener('click', toggleSettings);
  name.addEventListener('input', () => updateGreeting(new Date()));
  for (const toggle of settings.querySelectorAll('input[type="checkbox"]')) {
    toggle.addEventListener('change', () => {
      document.getElementById(toggle.getAttribute('aria-controls')).hidden = !toggle.checked;
    });
  }

  panel.hidden = false;
  return { updateTime, setVisible };
}

function durationLabel(seconds) {
  const minutes = Math.floor(seconds / 60);
  const prefix = minutes >= 60 ? Math.floor(minutes / 60) + ':' + String(minutes % 60).padStart(2, '0') : minutes;
  return prefix + ':' + String(seconds % 60).padStart(2, '0');
}

// The silent player only advances the slider through fictional tracks.
function setupPlayer(player, choice) {
  const tracks = [
    { title: 'Blue Hour', artist: 'June Park', length: 214 },
    { title: 'Night Bus', artist: 'North Arcade', length: 245 },
    { title: 'Afterimage', artist: 'Pale Oaks', length: 182 }
  ];
  const source = player.querySelector('select');
  const slider = player.querySelector('input');
  const [previous, play, next] = player.querySelectorAll('button');
  const [elapsed, duration] = player.querySelectorAll('.transport span');
  let index = 0;
  let playing = false;
  let interval;

  function progress() {
    elapsed.textContent = durationLabel(slider.valueAsNumber);
    slider.style.setProperty('--progress', 100 * slider.valueAsNumber / slider.max + '%');
    slider.setAttribute('aria-valuetext', elapsed.textContent);
  }

  function track(i, position = 0) {
    index = (i + tracks.length) % tracks.length;
    const item = tracks[index];
    player.dataset.track = index;
    player.querySelector('b').textContent = item.title;
    player.querySelector('.track span').textContent = item.artist;
    slider.max = item.length;
    slider.value = position;
    duration.textContent = durationLabel(item.length);
    progress();
  }

  function setVisible(visible) {
    clearInterval(interval);
    if (!playing || !visible || player.hidden) return;
    interval = setInterval(() => {
      if (slider.valueAsNumber >= Number(slider.max)) return track(index + 1);
      slider.stepUp();
      progress();
    }, 1000);
  }

  function selectPlayer(value) {
    player.hidden = value === 'Off';
    choice.value = value;
    if (player.hidden) return;
    source.value = value;
    source.title = value;
    track(source.selectedIndex);
  }
  choice.addEventListener('change', () => selectPlayer(choice.value));
  source.addEventListener('change', () => selectPlayer(source.value));
  previous.addEventListener('click', () => track(index - 1));
  next.addEventListener('click', () => track(index + 1));
  play.addEventListener('click', () => {
    playing = !playing;
    play.setAttribute('aria-label', playing ? 'Pause' : 'Play');
    play.querySelector('use').setAttribute('href', playing ? '#pause-icon' : '#play-icon');
    setVisible(true);
  });
  slider.addEventListener('input', progress);
  track(0, 83);
  return { setVisible };
}

function setupTimer(timers, clock, toggle, status) {
  const form = timers.querySelector('form');
  const input = form.querySelector('input');
  const countdown = timers.querySelector('.countdown');
  const title = countdown.querySelector('b');
  const time = countdown.querySelector('span');
  const [action, cancel] = countdown.querySelectorAll('button');
  let phase;
  let deadline;
  let remaining;
  let timeout;
  let visible = false;

  function nextPhase() {
    const { minutes, round, rest } = phase;
    if (!round) return { minutes, action: 'Repeat' };
    if (rest) return { minutes: 25, round: round % 4 + 1, action: 'Focus · 25m' };
    return round === 4
      ? { minutes: 15, round, rest: true, action: 'Long break · 15m' }
      : { minutes: 5, round, rest: true, action: 'Break · 5m' };
  }

  function render(pause = false) {
    clearTimeout(timeout);
    if (deadline) {
      remaining = Math.max(0, deadline - Date.now());
      if (pause) deadline = 0;
      if (!remaining) {
        deadline = 0;
        status.textContent = title.textContent + ' finished';
      }
    }
    const finished = remaining === 0;
    clock.dataset.timer = finished ? 'finished' : 'active';
    clock.title = finished ? 'Timer finished' : title.textContent;
    for (const icon of [clock.querySelector('use'), timers.querySelector('use')]) {
      icon.setAttribute('href', finished ? '#bell-icon' : '#timer-icon');
    }
    time.textContent = finished ? '' : durationLabel(Math.ceil(remaining / 1000));
    action.textContent = finished ? nextPhase().action : deadline ? 'Pause' : 'Resume';
    cancel.setAttribute('aria-label', finished ? 'Dismiss timer' : 'Cancel timer');
    // While the panel is out of view, only wake up for the deadline.
    if (deadline) timeout = setTimeout(render, visible ? remaining % 1000 || 1000 : remaining);
  }

  function start(next) {
    phase = next;
    form.hidden = toggle.disabled = true;
    countdown.hidden = false;
    title.textContent = !phase.round ? 'Timer' : !phase.rest ? 'Focus ' + phase.round + '/4' :
      phase.round === 4 ? 'Long break' : 'Break';
    deadline = Date.now() + phase.minutes * 60000;
    render();
    action.focus({ preventScroll: true });
  }

  for (const button of form.querySelectorAll('[data-minutes]')) {
    const minutes = Number(button.dataset.minutes);
    button.addEventListener('click', () => start({ minutes, round: minutes === 25 ? 1 : 0 }));
  }
  input.addEventListener('input', () => input.setCustomValidity(''));
  form.addEventListener('submit', event => {
    event.preventDefault();
    const match = input.value.trim().match(/^(?:(\d{1,2})\s*h\s*)?(?:(\d{1,4})\s*m?)?$/i);
    const minutes = Number(match?.[1] || 0) * 60 + Number(match?.[2] || 0);
    if (!minutes || minutes > 1440) {
      input.setCustomValidity('Enter 1 to 1440 minutes or a duration like 1h 30m.');
      input.reportValidity();
      return;
    }
    input.value = '';
    start({ minutes });
  });
  action.addEventListener('click', () => {
    if (!remaining) return start(nextPhase());
    if (deadline) return render(true);
    deadline = Date.now() + remaining;
    render();
  });
  cancel.addEventListener('click', () => {
    clearTimeout(timeout);
    delete clock.dataset.timer;
    clock.title = 'Clock dashboard';
    timers.querySelector('use').setAttribute('href', '#timer-icon');
    countdown.hidden = true;
    form.hidden = toggle.disabled = false;
    input.focus({ preventScroll: true });
  });
  return {
    setVisible(value) {
      visible = value;
      if (!countdown.hidden) render();
    }
  };
}

// Use local calendar dates so weeks and due dates survive daylight saving changes.
function setupAgenda(panel, status) {
  function offset(day, days) {
    const date = new Date(day);
    date.setDate(date.getDate() + days);
    return date.setHours(0, 0, 0, 0);
  }
  function shortDate(day) {
    return new Date(day).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
  }
  function element(tag, text) {
    const node = document.createElement(tag);
    node.textContent = text;
    return node;
  }
  let today = new Date().setHours(0, 0, 0, 0);
  let selected = today;
  const reminders = [
    { title: 'Confirm print order', list: 'Studio', day: offset(today, -1) },
    { title: 'Pick up coffee', list: 'Personal', day: today, time: '10:30' },
    { title: 'Return library books', list: 'Personal', day: offset(today, 1) },
    { title: 'Update portfolio', list: 'Studio' }
  ];
  const events = [
    { title: 'Design review', location: 'Studio B', day: today, time: '11:00' },
    { title: 'Concert with Maya', day: today, time: '19:30' },
    { title: 'Gallery opening', day: offset(today, 1) }
  ];

  const filters = panel.querySelectorAll('.filters button');
  const list = panel.querySelector('.reminder-list');
  const more = panel.querySelector('.more-reminders');
  const reminderForm = panel.querySelector('#reminders form');
  const eventForm = panel.querySelector('#agenda form');
  const [month, reset, previous, next] = panel.querySelectorAll('.navigation button');
  const days = panel.querySelector('.days');
  const appointments = panel.querySelector('.event-list');
  let filter = 'today';
  let showAll = false;
  let expanded = false;

  function showReminders() {
    const shown = reminders.filter(item => filter === 'all' ||
      (item.day != null && (filter === 'today' ? item.day <= today : item.day > today)));
    shown.sort((a, b) => (a.day ?? Infinity) - (b.day ?? Infinity) ||
      (a.time || '').localeCompare(b.time || ''));
    for (const button of filters) {
      const current = button.value === filter;
      button.setAttribute('aria-pressed', current);
      button.textContent = button.value[0].toUpperCase() + button.value.slice(1) + (current ? '  ' + shown.length : '');
    }
    reminderForm.querySelector('input').placeholder = 'Add reminder' +
      (filter === 'today' ? ' for today' : filter === 'upcoming' ? ' for tomorrow' : '');
    more.hidden = shown.length <= 4;
    more.setAttribute('aria-expanded', showAll);
    if (!more.hidden) more.textContent = showAll ? 'Show fewer' : 'Show ' + (shown.length - 4) + ' more';
    list.replaceChildren();
    if (!shown.length) list.append(element('span', 'No reminders here'));
    for (const item of showAll ? shown : shown.slice(0, 4)) {
      const button = element('button', '');
      const action = element('span', 'Complete ');
      action.className = 'sr-only';
      const text = element('span', item.title);
      text.append(element('small', item.list));
      button.append(action, text);
      if (item.day != null) {
        const due = element('small', item.day === today && item.time ? item.time : shortDate(item.day));
        if (item.day < today) due.className = 'overdue';
        button.append(due);
      }
      button.addEventListener('click', () => {
        reminders.splice(reminders.indexOf(item), 1);
        status.textContent = item.title + ' completed';
        showReminders();
        (list.querySelector('button') || reminderForm.querySelector('input')).focus({ preventScroll: true });
      });
      list.append(button);
    }
  }

  more.addEventListener('click', () => {
    showAll = !showAll;
    showReminders();
  });
  for (const button of filters) {
    button.addEventListener('click', () => {
      if (filter !== button.value) showAll = false;
      filter = button.value;
      showReminders();
    });
  }

  const locale = new Intl.Locale(navigator.language);
  const firstDay = (locale.getWeekInfo?.() || locale.weekInfo)?.firstDay ?? 7;
  const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  function showCalendar() {
    const date = new Date(selected);
    const year = date.getFullYear();
    const m = date.getMonth();
    const start = expanded ? new Date(year, m, 1) : date;
    const leading = (start.getDay() - firstDay + 7) % 7;
    const last = new Date(year, m + 1, 0).getDate();
    const count = expanded ? Math.ceil((leading + last) / 7) * 7 : 7;
    month.querySelector('strong').textContent = date.toLocaleDateString('en', { month: 'long', year: 'numeric' });
    month.setAttribute('aria-expanded', expanded);
    month.title = expanded ? 'Show week' : 'Show month';
    reset.hidden = selected === today;
    previous.setAttribute('aria-label', expanded ? 'Previous month' : 'Previous week');
    next.setAttribute('aria-label', expanded ? 'Next month' : 'Next week');

    days.replaceChildren();
    for (let i = 0; i < 7; i++) days.append(element('span', weekdays[(firstDay + i) % 7]));
    for (let i = 0; i < count; i++) {
      const day = offset(start, i - leading);
      const value = new Date(day);
      // A time zone can skip a whole date. Leave its weekday column empty.
      if (value.getDay() !== (firstDay + i) % 7) {
        days.append(element('span', ''));
        continue;
      }
      const button = element('button', value.getDate());
      button.setAttribute('aria-label', value.toLocaleDateString('en-US', { dateStyle: 'full' }));
      button.setAttribute('aria-pressed', day === selected);
      if (day === today) {
        button.classList.add('today');
        button.setAttribute('aria-current', 'date');
      }
      if (expanded && value.getMonth() !== m) button.classList.add('outside');
      if (events.some(event => event.day === day)) button.classList.add('has-events');
      button.addEventListener('click', () => {
        selected = day;
        expanded = false;
        showCalendar();
        days.querySelector('[aria-pressed="true"]').focus({ preventScroll: true });
      });
      days.append(button);
    }

    appointments.replaceChildren();
    const items = events.filter(event => event.day === selected)
      .sort((a, b) => (a.time || '').localeCompare(b.time || ''));
    if (!items.length) appointments.append(element('span', 'No events'));
    for (const item of items) {
      const row = element('div', '');
      row.append(element('small', item.time || 'All day'), element('span', item.title));
      if (item.location) row.append(element('small', item.location));
      appointments.append(row);
    }
    eventForm.querySelector('input').placeholder = selected === today ? 'Add to today: Lunch 13:00' : 'Add event: Lunch 13:00';
  }

  function step(direction) {
    if (expanded) {
      const date = new Date(selected);
      const m = date.getMonth() + direction;
      const last = new Date(date.getFullYear(), m + 1, 0).getDate();
      date.setMonth(m, Math.min(date.getDate(), last));
      selected = date.setHours(0, 0, 0, 0);
    } else {
      selected = offset(selected, 7 * direction);
    }
    showCalendar();
  }
  previous.addEventListener('click', () => step(-1));
  next.addEventListener('click', () => step(1));
  month.addEventListener('click', () => {
    expanded = !expanded;
    showCalendar();
    if (expanded) days.scrollIntoView({ block: 'nearest' });
  });
  reset.addEventListener('click', () => { selected = today; showCalendar(); month.focus({ preventScroll: true }); });

  function quickAdd(form, getDay, save) {
    const input = form.querySelector('input');
    form.querySelector('button').addEventListener('click', event => {
      if (input.value) return;
      event.preventDefault();
      input.focus();
    });
    input.addEventListener('input', () => input.setCustomValidity(''));
    form.addEventListener('submit', event => {
      event.preventDefault();
      const text = input.value.trim();
      const match = text.match(/(?:^|\s+)(\d{1,2}):(\d{1,2})$/);
      const title = match ? text.slice(0, match.index) : text;
      const day = getDay() ?? (match ? today : null);
      let time;
      if (match) {
        const date = new Date(day);
        date.setHours(Number(match[1]), Number(match[2]));
        if (match[2].length !== 2 || date.getHours() !== Number(match[1]) || date.getMinutes() !== Number(match[2])) {
          input.setCustomValidity('Use a valid local time, such as 13:00.');
        }
        time = match[1].padStart(2, '0') + ':' + match[2];
      }
      if (!title) input.setCustomValidity('Enter a title.');
      if (!input.reportValidity()) return;
      save({ title, day, time });
      status.textContent = title + ' added';
      input.value = '';
      input.focus({ preventScroll: true });
    });
  }
  quickAdd(reminderForm, () => filter === 'all' ? null : filter === 'today' ? today : offset(today, 1), item => {
    reminders.push({ ...item, list: 'Personal' });
    showReminders();
  });
  quickAdd(eventForm, () => selected, item => {
    events.push(item);
    showCalendar();
  });

  showReminders();
  showCalendar();
  return {
    updateDay(now) {
      const day = new Date(now).setHours(0, 0, 0, 0);
      if (today === day) return;
      if (selected === today) selected = day;
      today = day;
      showReminders();
      showCalendar();
    }
  };
}
