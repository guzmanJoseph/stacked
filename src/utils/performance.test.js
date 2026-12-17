import { performanceTotals, filterSessions } from './performance';
import { buildDailyMap, fmt, fmtPlain, today } from './calc';
const rows = [{
  date: '2026-01-01',
  pnl: -100,
  hours: 2,
  location: 'North',
  play_mode: 'Live'
}, {
  date: '2026-01-01',
  pnl: 30,
  hours: 1,
  play_mode: 'Online'
}, {
  date: '2026-01-02',
  pnl: 10,
  hours: 1
}];
test('dashboard, net losses and win denominator', () => {
  const totals = performanceTotals(rows);
  expect(totals.hourly).toBe(-15);
  expect(totals.total).toBe(-60);
  expect(totals.winRate).toBeCloseTo(66.6667);
  expect(fmt(totals.total)).toBe('-$60.00');
  expect(fmtPlain(20)).toBe('$20.00');
});
test.each([null, 0, undefined, -1])('incomplete hours %p do not inflate earnings', hours => {
  expect(performanceTotals([...rows, {
    pnl: 90,
    hours
  }]).hourly).toBeNull();
});
test('empty sample', () => expect(performanceTotals([])).toMatchObject({
  total: 0,
  winRate: null,
  hourly: null
}));
test('edits and deletion recompute the calendar', () => {
  expect(buildDailyMap(rows)['2026-01-01']).toBe(-70);
  expect(buildDailyMap([{
    ...rows[1],
    pnl: -8
  }])['2026-01-01']).toBe(-8);
  expect(buildDailyMap([])).toEqual({});
});
test('Eastern boundary', () => {
  jest.useFakeTimers('modern').setSystemTime(new Date('2026-01-01T04:59:00Z'));
  try {
    expect(today()).toBe('2025-12-31');
  } finally {
    jest.useRealTimers();
  }
});
test('inclusive date, location, result and mode filters', () => {
  expect(filterSessions(rows, {
    from: '2026-01-01',
    to: '2026-01-01',
    venue: 'North',
    mode: 'Live',
    result: '-1',
    q: 'north'
  })).toEqual([rows[0]]);
  expect(filterSessions(rows, {
    sort: 'Profit'
  })[0]).toBe(rows[1]);
});
