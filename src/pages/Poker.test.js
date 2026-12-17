import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import Poker from './Poker';

global.IS_REACT_ACT_ENVIRONMENT = true;
const data = [
  { id: 1, date: '2026-01-01', opp: 'Alpha', play_mode: 'Live', location: 'Room', pnl: 20 },
  { id: 2, date: '2026-01-02', opp: 'Bravo', play_mode: 'Online', pnl: -10 },
  { id: 3, date: '2026-01-03', opp: 'Charlie', pnl: 0 },
];
let host, root;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  act(() => root.render(<Poker data={data}/>));
});
afterEach(() => { act(() => root.unmount()); host.remove(); });
function click(label) {
  const button = Array.from(host.querySelectorAll('button')).find(b => b.textContent.trim() === label);
  act(() => button.click());
}
function change(input, value) {
  Object.getOwnPropertyDescriptor(Object.getPrototypeOf(input), 'value').set.call(input, value);
  act(() => input.dispatchEvent(new Event('change', { bubbles: true })));
}
test('quick filters update net, include zero and reset', () => {
  click('Losses');
  expect(host.textContent).toContain('-$10.00 net');
  click('Even');
  expect(host.textContent).toContain('1 of 3 sessions');
  expect(host.textContent).toContain('Charlie');
  click('Reset all');
  expect(host.textContent).toContain('+$10.00 net');
});
test('collapse preserves filters, removable chips restore sessions', () => {
  click('Filters');
  click('Live');
  click('Show 1 session');
  expect(host.textContent).not.toContain('Bravo');
  click('Live ×');
  expect(host.textContent).toContain('Bravo');
});
test('date validation and sort', () => {
  change(host.querySelector('[aria-label="Sort sessions"]'), 'Profit');
  expect(host.querySelector('.entry-name').textContent).toBe('Alpha');
  click('Filters');
  const [from,to] = host.querySelectorAll('[type=date]');
  change(from,'2026-01-03');
  change(to,'2026-01-02');
  expect(host.querySelector('[role=alert]')).toBeTruthy();
  expect(host.querySelector('.session-apply').disabled).toBe(true);
});
