// A Jalali task's days in the Jalali calendar (`docs/specs/jalali-dates-on-tasks.md`
// in daftar-linux): the conversion, which rules count, and the chips.

import { test } from "node:test";
import assert from "node:assert/strict";
import { jalaliDate, jalaliRelativeDay, jalaliRuleText, isJalaliRule, isPersianText, toJalali } from "../src/jalali.js";
import { taskChip } from "../src/controls.js";

test("a day is said with its month name in Persian digits", () => {
  assert.equal(jalaliDate("2026-03-21"), "۱ فروردین ۱۴۰۵");
  assert.equal(jalaliDate("2026-12-05"), "۱۴ آذر ۱۴۰۵");
  assert.equal(jalaliDate("2027-01-02"), "۱۲ دی ۱۴۰۵");
  assert.equal(jalaliDate("2027-03-01"), "۱۰ اسفند ۱۴۰۵");
  assert.equal(jalaliDate("2025-03-20"), "۳۰ اسفند ۱۴۰۳");
  assert.equal(jalaliDate("2026-02-30"), null);
  assert.equal(jalaliDate("soon"), null);
});

test("the conversion is the apps' to the day", () => {
  assert.deepEqual(toJalali("2024-03-20"), { year: 1403, month: 1, day: 1 });
  assert.deepEqual(toJalali("2026-10-27"), { year: 1405, month: 8, day: 5 });
  assert.deepEqual(toJalali("1979-02-11"), { year: 1357, month: 11, day: 22 });
});

test("a task repeats by jalali only with a jalali rule it reads", () => {
  assert.ok(isJalaliRule("every jalali month"));
  assert.ok(isJalaliRule(" Every 3 Jalali Months when done "));
  assert.ok(isJalaliRule("every jalali year"));
  assert.ok(!isJalaliRule("every month"));
  assert.ok(!isJalaliRule("every jalali week"));
  assert.ok(!isJalaliRule("every 0 jalali months"));
  assert.ok(!isJalaliRule(undefined));
});

test("a Jalali task's planned day is its Jalali day, its label still the Gregorian day", () => {
  const chip = taskChip({ emoji: "⏳", day: "2027-01-02", closed: false, today: "2026-12-09", jalali: true });
  assert.match(chip, /aria-label="scheduled 2027-01-02"/);
  assert.match(chip, /data-day="2027-01-02" dir="rtl" lang="fa">۱۲ دی ۱۴۰۵<\/span>$/);
  const late = taskChip({ emoji: "📅", day: "2026-12-01", closed: false, today: "2026-12-09", jalali: true });
  assert.match(late, /class="query-date is-late"/);
  assert.match(late, />۱۰ آذر ۱۴۰۵</);
});

test("a Jalali task's other days are relative days in Persian", () => {
  const today = "2026-12-09";
  assert.equal(jalaliRelativeDay("2026-12-09", today), "امروز");
  assert.equal(jalaliRelativeDay("2026-12-10", today), "فردا");
  assert.equal(jalaliRelativeDay("2026-12-08", today), "دیروز");
  assert.equal(jalaliRelativeDay("2026-12-11", today), "جمعه");
  assert.equal(jalaliRelativeDay("2026-12-16", today), "۲۵ آذر");
  assert.equal(jalaliRelativeDay("2027-03-25", today), "۵ فروردین ۱۴۰۶");
  assert.equal(jalaliRelativeDay("2026-12-04", today), "۵ روز پیش");
  assert.equal(jalaliRelativeDay("2026-12-04", today, true), "۵ روز تأخیر");
  assert.equal(jalaliRelativeDay("2026-12-02", today), "۷ روز پیش");
  assert.equal(jalaliRelativeDay("2026-11-02", today), "۵ هفته پیش");
  assert.equal(jalaliRelativeDay("2026-06-01", today), "۶ ماه پیش");
  assert.equal(jalaliRelativeDay("2026-02-30", today), null);
});

test("a plain task keeps the relative day in English, a Jalali task's done day says it in Persian", () => {
  assert.match(taskChip({ emoji: "⏳", day: "2027-01-02", closed: false, today: "2026-12-09" }), />2 Jan 2027</);
  const done = taskChip({ emoji: "✅", day: "2026-11-02", closed: true, today: "2026-12-09", jalali: true });
  assert.match(done, /aria-label="done 2026-11-02"/);
  assert.match(done, /dir="rtl" lang="fa">۵ هفته پیش<\/span>$/);
});

test("a Jalali rule reads in Persian", () => {
  assert.equal(jalaliRuleText("every jalali month"), "هر ماه شمسی");
  assert.equal(jalaliRuleText(" Every 3 Jalali Months when done "), "هر ۳ ماه شمسی، پس از انجام");
  assert.equal(jalaliRuleText("every jalali year"), "هر سال شمسی");
  assert.equal(jalaliRuleText("every month"), null);
});

test("every chip of a Jalali task is right to left, and its rule is Persian", () => {
  const rule = taskChip({ rule: " every jalali month", closed: false, today: "2026-12-09", jalali: true });
  assert.match(rule, /aria-label="repeats every jalali month" title="repeats every jalali month" lang="fa" dir="rtl">هر ماه شمسی<\/span>$/);
  assert.match(taskChip({ emoji: "✅", day: "2026-12-09", closed: true, today: "2026-12-09", jalali: true }), /dir="rtl" lang="fa">امروز<\/span>$/);
  // A plain task's chips stay as they were.
  assert.equal(taskChip({ rule: "every month", closed: false, today: "2026-12-09" }), '<span class="query-date is-repeat" role="img" aria-label="repeats every month">every month</span>');
  assert.doesNotMatch(taskChip({ emoji: "⏳", day: "2027-01-02", closed: false, today: "2026-12-09" }), /dir=/);
});

test("a task written in Persian has Persian chips whatever its rule", () => {
  assert.ok(isPersianText("پرداخت قسط وام ازدواج بانک سامان"));
  assert.ok(isPersianText("  ۱۲ پرداخت"));
  assert.ok(isPersianText("[[وام]] قسط"));
  assert.ok(!isPersianText("Pay rent پرداخت"));
  assert.ok(!isPersianText("12 Pay"));
  assert.ok(!isPersianText(""));
  const done = taskChip({ emoji: "✅", day: "2025-10-04", closed: true, today: "2026-12-10", persian: true });
  assert.match(done, /aria-label="done 2025-10-04"/);
  assert.match(done, /dir="rtl" lang="fa">۱۴ ماه پیش<\/span>$/);
  // Its plain rule and planned days stay Gregorian, right to left.
  assert.match(taskChip({ rule: "every month", persian: true }), /dir="rtl">every month<\/span>$/);
  assert.doesNotMatch(taskChip({ emoji: "⏳", day: "2025-10-05", closed: true, today: "2026-12-10", persian: true }), /۵ مهر/);
});
