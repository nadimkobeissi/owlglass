function exceedsByteLimit(text, limit) {
  return text.length > limit || new TextEncoder().encode(text).length > limit;
}

// Each family uses a common base. The last two values give scale and offset.
const launcherUnits = new Map();
for (const family of [
  [['m meter meters metre metres', 1], ['km kilometer kilometers kilometre kilometres', 1000],
   ['cm centimeter centimeters centimetre centimetres', .01], ['mm millimeter millimeters millimetre millimetres', .001],
   ['in inch inches', .0254], ['ft foot feet', .3048], ['yd yard yards', .9144], ['mi mile miles', 1609.344]],
  [['kg kilogram kilograms', 1], ['g gram grams', .001], ['mg milligram milligrams', .000001],
   ['lb lbs pound pounds', .453592], ['oz ounce ounces', .0283495]],
  [['L liter liters litre litres', 1], ['mL milliliter milliliters millilitre millilitres', .001], ['gal gallon gallons', 3.78541]],
  [['°C c celsius', 1], ['°F f fahrenheit', 5 / 9, -32], ['K kelvin', 1, -273.15]],
  [['s sec second seconds', 1], ['min mins minute minutes', 60], ['h hr hour hours', 3600]],
  [['km/h kph', 1], ['mph', 1.609344], ['m/s', 3.6]],
  [['kB', 1000], ['MB', 1e6], ['GB', 1e9], ['TB', 1e12], ['MiB', 2 ** 20], ['GiB', 2 ** 30]]
]) {
  for (const [names, scale, offset = 0] of family) {
    const [symbol, ...aliases] = names.split(' ');
    const unit = { family, scale, offset, symbol };
    for (const name of [symbol.toLowerCase(), ...aliases]) launcherUnits.set(name, unit);
  }
}

// Use the browser's local day for "today", then do calendar arithmetic in UTC
// so that even a day with a clock change counts as one day.
function dateResult(text, now) {
  function parse(value) {
    if (value === 'today') return new Date(Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()));
    const date = new Date(value + 'T00:00:00Z');
    if (date.getUTCFullYear() > 0 && date.toISOString().slice(0, 10) === value) return date;
    return null;
  }
  const difference = text.match(/^(today|\d{4}-\d\d-\d\d)\s*-\s*(today|\d{4}-\d\d-\d\d)$/);
  if (difference) {
    const start = parse(difference[2]);
    const end = parse(difference[1]);
    if (!start || !end) return null;
    const days = (end - start) / 86400000;
    return days + (Math.abs(days) === 1 ? ' day' : ' days');
  }
  const match = text.match(/^(today|\d{4}-\d\d-\d\d)\s*([+-])\s*(\d{1,5})\s*(day|week|month|year)s?$/);
  if (!match) return null;
  const date = parse(match[1]);
  if (!date) return null;
  const amount = match[3] * (match[2] === '+' ? 1 : -1);
  if (match[4] === 'day' || match[4] === 'week') {
    date.setUTCDate(date.getUTCDate() + amount * (match[4] === 'week' ? 7 : 1));
  } else {
    const day = date.getUTCDate();
    const month = date.getUTCMonth() + amount * (match[4] === 'year' ? 12 : 1);
    date.setUTCMonth(month + 1, 0);
    date.setUTCDate(Math.min(day, date.getUTCDate()));
  }
  if (date.getUTCFullYear() < 1 || date.getUTCFullYear() > 9999) return null;
  return date.toISOString().slice(0, 10);
}

function calculationResult(query, locale = navigator.language) {
  if (exceedsByteLimit(query, 256) || !/\d|today/i.test(query)) return null;
  const format = new Intl.NumberFormat(locale, { useGrouping: false, maximumSignificantDigits: 16 });
  const decimal = format.formatToParts(1.5).find(part => part.type === 'decimal').value;
  const text = (decimal === ',' ? query.replaceAll(',', '.') : query).trim().toLowerCase().replaceAll('−', '-');
  if (/^(today|\d{4}-\d\d-\d\d)/.test(text)) return dateResult(text, new Date());
  const conversion = text.match(/^([+-]?(?:\d+\.?\d*|\.\d+))\s*([a-z°/]+)\s+(?:to|in)\s+([a-z°/]+)$/);
  if (conversion) {
    const from = launcherUnits.get(conversion[2]);
    const to = launcherUnits.get(conversion[3]);
    if (!from || !to || from.family !== to.family) return null;
    const value = (Number(conversion[1]) + from.offset) * from.scale / to.scale - to.offset;
    if (!Number.isFinite(value)) return null;
    const options = { useGrouping: false, maximumSignificantDigits: 10 };
    let number = value.toLocaleString(locale, options);
    if (number.length > 24) number = value.toLocaleString(locale, { ...options, notation: 'scientific' });
    return number + ' ' + to.symbol;
  }
  const percent = text.match(/^([+-]?(?:\d+\.?\d*|\.\d+))\s*(is what|as)?\s*%\s*of\s+([+-]?(?:\d+\.?\d*|\.\d+))$/);
  if (percent) {
    const [, a, ratio, b] = percent;
    const result = arithmeticResult(ratio ? a + '/' + b + '*100' : a + '%*' + b, locale, format, decimal);
    return ratio && result !== null ? result + '%' : result;
  }
  if (!/[+\-*×/÷%^]/u.test(text)) return null;
  return arithmeticResult(text, locale, format, decimal);
}

function arithmeticResult(text, locale, format, decimal) {
  const tokens = [...text.matchAll(/(\d+\.?\d*|\.\d+)(?:[eE]([+-]?\d{1,3}))?|\S/gu)];
  let pos = 0;
  let depth = 0;
  let calculated = false;

  function take(operators) {
    if (operators.includes(tokens[pos]?.[0])) return tokens[pos++][0];
  }

  // Keep the numerator and denominator separate through chained operations.
  // Limit both the decimal range and storage for repeated powers.
  const places = 128;
  const scale = 10n ** BigInt(places);
  const limit = scale * scale;
  function ratio(n, d = 1n) {
    const scaled = n * scale / d;
    if ((n !== 0n && scaled === 0n) || scaled >= limit || scaled <= -limit) throw new RangeError();
    if (n % d === 0n) return [n / d, 1n];
    return d >= limit || d <= -limit ? [scaled, scale] : [n, d];
  }

  function number() {
    const [, literal, exponent = '0'] = tokens[pos++] || [];
    if (!literal) throw new SyntaxError();
    const [whole, decimals = ''] = literal.split('.');
    const shift = Number(exponent) - decimals.length;
    const digits = BigInt(whole + decimals);
    return shift < 0 ? ratio(digits, 10n ** BigInt(-shift)) : ratio(digits * 10n ** BigInt(shift));
  }

  function sum() {
    let [a, b] = product();
    let op;
    while ((op = take('+-'))) {
      const [c, d] = product();
      [a, b] = ratio(a * d + (op === '+' ? c : -c) * b, b * d);
      calculated = true;
    }
    return [a, b];
  }

  function product() {
    let [a, b] = factor();
    let op;
    while ((op = take('*/×÷'))) {
      const [c, d] = factor();
      [a, b] = op === '*' || op === '×' ? ratio(a * c, b * d) : ratio(a * d, b * c);
      calculated = true;
    }
    return [a, b];
  }

  function factor() {
    if (++depth > 24) throw new RangeError();
    const sign = take('+-');
    const grouped = take('(');
    let [n, d] = grouped ? sum() : number();
    if (grouped && !take(')')) throw new SyntaxError();
    if (take('%')) {
      [n, d] = ratio(n, d * 100n);
      calculated = true;
    }
    if (take('^')) {
      const [a, b] = factor();
      const power = a / b;
      if (a % b || power < -128n || power > 128n) throw new RangeError();
      [n, d] = power < 0n ? ratio(d ** -power, n ** -power) : ratio(n ** power, d ** power);
      calculated = true;
    }
    depth--;
    return [sign === '-' ? -n : n, d];
  }

  let value;
  try {
    const [n, d] = sum();
    value = n * scale / d;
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
