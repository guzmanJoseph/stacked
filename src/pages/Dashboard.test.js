import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import Dashboard from './Dashboard';

jest.mock('../supabaseClient', () => ({ supabase: {} }));
jest.mock('react-chartjs-2', () => ({ Line: props => <div data-testid="plot">{props['aria-label']}</div> }));
global.IS_REACT_ACT_ENVIRONMENT = true;

test('the selected range drives the total, chart, statistics and missing-hours note', () => {
  jest.useFakeTimers('modern').setSystemTime(new Date('2026-03-31T15:00:00Z'));
  const host = document.createElement('div');
  const root = createRoot(host);
  try {
    const poker = [
      {id:1,date:'2026-02-27',pnl:70,hours:0,buyin:20},
      {id:2,date:'2026-02-28',pnl:-20,hours:2,buyin:20},
      {id:3,date:'2026-03-15',pnl:10,hours:2,buyin:40},
    ];
    act(() => root.render(<Dashboard data={{poker}}/>));
    expect(host.querySelector('.performance-heading strong').textContent).toBe('+$60.00');
    expect(host.querySelector('.hours-note').textContent).toContain('1 session needs');
    act(() => host.querySelector('.performance-periods button').click());
    expect(host.querySelector('.performance-heading strong').textContent).toBe('-$10.00');
    expect(host.querySelector('.month-result b').textContent).toBe('+$10.00');
    expect(host.querySelector('[data-testid="plot"]').textContent).toContain('-$10.00');
    expect(host.querySelector('.stat-grid').textContent).toContain('-$2.50');
    expect(host.querySelector('.hours-note')).toBeNull();
  } finally {
    act(() => root.unmount());
    jest.useRealTimers();
  }
});
