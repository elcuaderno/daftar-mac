/**
 * The Solar Hijri (Jalali) calendar for the reader: a Gregorian day as the
 * Jalali day a person says, for a task that repeats by Jalali months
 * (`docs/specs/jalali-dates-on-tasks.md`). The port of `jalali.rs` in
 * daftar-linux and `Jalali.swift` here: jalaali-js's arithmetic (Borkowski's
 * leap years, as Iran's calendar sets them), good for Jalali years 1 to 3177.
 */

export const MONTHS = ["فروردین", "اردیبهشت", "خرداد", "تیر", "مرداد", "شهریور", "مهر", "آبان", "آذر", "دی", "بهمن", "اسفند"];

const BREAKS = [-61, 9, 38, 199, 426, 686, 756, 818, 1111, 1181, 1210, 1635, 2060, 2097, 2192, 2262, 2324, 2394, 2456, 3178];

/** Integer division as Rust's: toward zero. */
const div = (a, b) => Math.trunc(a / b);

/** Whether [year] is leap, the Gregorian year it starts in, and its day of March; null outside the calendar. */
function yearOf(year) {
  if (year < BREAKS[0] || year >= BREAKS[BREAKS.length - 1]) return null;
  const gregorian = year + 621;
  let leapJ = -14;
  let previous = BREAKS[0];
  let jump = 0;
  for (const next of BREAKS.slice(1)) {
    jump = next - previous;
    if (year < next) break;
    leapJ += div(jump, 33) * 8 + div(jump % 33, 4);
    previous = next;
  }
  let n = year - previous;
  leapJ += div(n, 33) * 8 + div((n % 33) + 3, 4);
  if (jump % 33 === 4 && jump - n === 4) leapJ += 1;
  const leapG = div(gregorian, 4) - div((div(gregorian, 100) + 1) * 3, 4) - 150;
  const march = 20 + leapJ - leapG;
  if (jump - n < 6) n = n - jump + div(jump + 4, 33) * 33;
  let leap = (((n + 1) % 33) - 1) % 4;
  if (leap === -1) leap = 4;
  return { leap: leap === 0, gregorian, march };
}

/** The Julian day number of a Gregorian day. */
function julian(year, month, day) {
  const d = div((year + div(month - 8, 6) + 100100) * 1461, 4) + div(153 * ((month + 9) % 12) + 2, 5) + day - 34840408;
  return d - div(div(year + 100100 + div(month - 8, 6), 100) * 3, 4) + 752;
}

function gregorianYear(jdn) {
  let j = 4 * jdn + 139361631;
  j += div(div(4 * jdn + 183187720, 146097) * 3, 4) * 4 - 3908;
  const i = div(j % 1461, 4) * 5 + 308;
  const month = (div(i, 153) % 12) + 1;
  return div(j, 1461) - 100100 + div(8 - month, 6);
}

/** `2026-12-05` as `{ year: 1405, month: 9, day: 14 }`, or null for text that is not a day. */
export function toJalali(iso) {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso ?? "");
  if (!match) return null;
  const [y, m, d] = [+match[1], +match[2], +match[3]];
  const at = new Date(Date.UTC(y, m - 1, d));
  if (at.getUTCFullYear() !== y || at.getUTCMonth() !== m - 1 || at.getUTCDate() !== d) return null;
  const jdn = julian(y, m, d);
  const gregorian = gregorianYear(jdn);
  let year = gregorian - 621;
  const start = yearOf(year);
  if (!start) return null;
  let k = jdn - julian(gregorian, 3, start.march);
  if (k >= 0) {
    if (k <= 185) return { year, month: 1 + div(k, 31), day: (k % 31) + 1 };
    k -= 186;
  } else {
    year -= 1;
    k += 179;
    if (yearOf(year)?.leap) k += 1;
  }
  if (year < 1) return null;
  return { year, month: 7 + div(k, 30), day: (k % 30) + 1 };
}

/** The digits 0-9 as Persian ones. */
export const persianDigits = (text) => String(text).replace(/[0-9]/g, (c) => String.fromCharCode(0x06f0 + +c));

/** `۱۴ آذر ۱۴۰۵`: a Jalali task's day as its chip shows it, or null. */
export function jalaliDate(iso) {
  const day = toJalali(iso);
  return day ? persianDigits(`${day.day} ${MONTHS[day.month - 1]} ${day.year}`) : null;
}

/** The weekdays in Persian, Sunday first as `getUTCDay` counts them. */
const WEEKDAYS = ["یکشنبه", "دوشنبه", "سه‌شنبه", "چهارشنبه", "پنجشنبه", "جمعه", "شنبه"];

/** `۵ روز`, `۲ هفته`, `۳ ماه`: a span of days as the English chip rounds it. */
function span(days) {
  const [n, unit] = days < 14 ? [days, "روز"] : days < 70 ? [Math.floor(days / 7), "هفته"] : [Math.floor(days / 30), "ماه"];
  return `${persianDigits(n)} ${unit}`;
}

/**
 * A Jalali task's day as a reader says it, in Persian, as `relativeDay`
 * says it in English: `امروز`, `فردا`, `پنجشنبه` in the coming week, `۲۱ آذر`
 * after it; `دیروز`, then `۵ روز تأخیر` for a due day that passed and
 * `۵ روز پیش` for any other. Null for a day that is not one.
 */
export function jalaliRelativeDay(day, today, late = false) {
  const at = (iso) => Date.UTC(+iso.slice(0, 4), +iso.slice(5, 7) - 1, +iso.slice(8, 10));
  const days = Math.round((at(day) - at(today)) / 86400000);
  const jalali = toJalali(day);
  if (Number.isNaN(days) || !jalali) return null;
  if (days === 0) return "امروز";
  if (days === 1) return "فردا";
  if (days === -1) return "دیروز";
  if (days >= 2 && days <= 6) return WEEKDAYS[new Date(at(day)).getUTCDay()];
  if (days >= 7) {
    const text = `${jalali.day} ${MONTHS[jalali.month - 1]}`;
    return persianDigits(jalali.year === toJalali(today)?.year ? text : `${text} ${jalali.year}`);
  }
  return `${span(-days)} ${late ? "تأخیر" : "پیش"}`;
}

/**
 * Text that reads right to left: its first letter is Persian, Arabic or
 * Hebrew. A task in such words has Persian chips whatever its rule
 * (`jalali-dates-on-tasks.md` §3).
 */
export const isPersianText = (text) => /^[^\p{L}]*[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]/u.test(text ?? "");

/** The parts of a Jalali `🔁` rule (`jalali-recurrence.md` §1), or null. */
function jalaliRule(rule) {
  const text = (rule ?? "").trim().toLowerCase();
  const match = /^every(?:\s+(\d+))?\s+jalali\s+(month|year)s?(\s+when done)?$/.exec(text);
  if (!match || (match[1] !== undefined && (+match[1] < 1 || +match[1] > 10000))) return null;
  return { every: match[1] === undefined ? 1 : +match[1], unit: match[2], whenDone: !!match[3] };
}

/** A `🔁` rule of the Jalali calendar that the apps repeat (`jalali-recurrence.md` §1). */
export const isJalaliRule = (rule) => jalaliRule(rule) !== null;

/** `هر ماه شمسی`: a Jalali rule as its chip shows it, in Persian, or null. */
export function jalaliRuleText(rule) {
  const parts = jalaliRule(rule);
  if (!parts) return null;
  const unit = parts.unit === "month" ? "ماه" : "سال";
  const every = parts.every === 1 ? "" : `${persianDigits(parts.every)} `;
  return `هر ${every}${unit} شمسی${parts.whenDone ? "، پس از انجام" : ""}`;
}
