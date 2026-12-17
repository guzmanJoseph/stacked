import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { Invitation } from './pages/Club';
import { Discover, Friendship } from './pages/Connections';
import { native } from './services/links';
import { supabase } from './supabaseClient';
import { usePayoutGame } from './hooks/usePayoutGame';
import Auth from './Auth';
import PrivacyControls from './pages/PrivacyControls';
import { formatMetric } from './pages/Leaderboard';
jest.mock('./supabaseClient', () => ({
  supabase: {
    rpc: jest.fn(),
    from: jest.fn(),
    auth: {
      signUp: jest.fn()
    }
  }
}));
jest.mock('./services/links', () => ({
  native: {
    contact: jest.fn()
  },
  ios: true,
  origin: 'https://example.invalid'
}));
global.IS_REACT_ACT_ENVIRONMENT = true;
const user = {
  id: 'a'
};
let root, host;
beforeEach(() => {
  jest.resetAllMocks();
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});
async function render(child) {
  await act(async () => {
    root.render(child);
  });
}
async function click(text) {
  const button = Array.from(host.querySelectorAll('button')).find(b => b.textContent.trim() === text);
  expect(button).toBeDefined();
  await act(async () => button.click());
}
test('onboarding discloses enrollment and sends notice with email signup', async () => {
  supabase.auth.signUp.mockResolvedValue({});
  await render(<Auth />);
  await click('Create an account');
  expect(host.textContent).toContain('leaderboards by default');
  for (const [id, value] of [['email', 'test@example.invalid'], ['password', 'test-12345']]) {
    const input = host.querySelector('#' + id);
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
    act(() => input.dispatchEvent(new Event('input', {
      bubbles: true
    })));
  }
  await act(async () => host.querySelector('form').dispatchEvent(new Event('submit', {
    bubbles: true,
    cancelable: true
  })));
  expect(supabase.auth.signUp).toHaveBeenCalledWith(expect.objectContaining({
    options: {
      data: {
        ranking_notice: 'v1'
      }
    }
  }));
});
test.each([true, false])('privacy honors stored value %p and saves explicit change', async enabled => {
  supabase.rpc.mockImplementation(async (name, args) => ({
    data: name === 'stacked_categories' ? [] : {
      enabled: args.changes.enabled ?? enabled
    }
  }));
  await render(<PrivacyControls />);
  const toggle = host.querySelector('input');
  expect(toggle.checked).toBe(enabled);
  await act(async () => toggle.click());
  expect(toggle.checked).toBe(!enabled);
});
test('preview requires explicit join and no membership on decline', async () => {
  const done = jest.fn();
  supabase.rpc.mockResolvedValue({
    data: {
      name: 'Club',
      count: 2
    }
  });
  await render(<Invitation link={{
    kind: 'invite',
    value: 'test'
  }} done={done} />);
  expect(supabase.rpc).toHaveBeenCalledTimes(1);
  expect(supabase.rpc.mock.calls[0][1].action).toBe('preview');
  await click('Decline');
  expect(done).toHaveBeenCalledWith(null);
  expect(supabase.rpc).toHaveBeenCalledTimes(1);
});
test.each(['expired', 'revoked'])('%s preview cannot be accepted', async message => {
  supabase.rpc.mockResolvedValue({
    error: {
      message
    }
  });
  await render(<Invitation link={{
    kind: 'invite',
    value: 'test'
  }} done={jest.fn()} />);
  expect(host.textContent).toContain(message);
  expect(host.textContent).not.toContain('Join Group');
});
test('denied picker keeps sharing and QR available and sends no emails', async () => {
  window.confirm = () => true;
  native.contact.mockRejectedValue(new Error('Denied'));
  await render(<Discover user={user} pairs={[]} />);
  expect(native.contact).not.toHaveBeenCalled();
  await click('Find from Contacts');
  expect(host.textContent).toContain('Denied');
  expect(host.textContent).toContain('Scan QR Code');
  expect(host.textContent).toContain('Share My Profile');
  expect(supabase.rpc).not.toHaveBeenCalled();
});
test('selected email is the only matching argument', async () => {
  window.confirm = () => true;
  native.contact.mockResolvedValue({
    email: 'one@example.invalid',
    phone: 'private',
    name: 'local'
  });
  supabase.rpc.mockResolvedValue({
    data: null
  });
  await render(<Discover user={user} pairs={[]} />);
  await click('Find from Contacts');
  expect(supabase.rpc).toHaveBeenCalledWith('stacked_community', {
    action: 'contact',
    args: {
      email: 'one@example.invalid'
    }
  });
  expect(host.textContent).toContain('Invite to Stacked');
});
test('acceptance reloads server relationships', async () => {
  const refresh = jest.fn();
  supabase.rpc.mockResolvedValue({
    data: {}
  });
  await render(<Friendship person={user} pairs={[{
    ...user,
    state: 'incoming'
  }]} refresh={refresh} />);
  await click('Accept');
  expect(supabase.rpc.mock.calls[0][1].action).toBe('accept');
  expect(refresh).toHaveBeenCalledTimes(1);
});
test('head-to-head and board formatting', () => {
  expect(formatMetric({
    hourly: null
  }, 'hourly')).toBe('—');
  expect(formatMetric({
    win_rate: 35.23
  }, 'win_rate')).toBe('35.2%');
  expect(formatMetric({
    total_profit: -1000000
  }, 'total_profit')).toBe('-$1000000.00');
});
test('original payout hook balances settled players', async () => {
  let game;
  const data = [{
    buyin: 50,
    cashout: 20,
    settled: true
  }, {
    buyin: 20,
    cashout: 50,
    settled: true
  }];
  supabase.from.mockImplementation(table => ({
    select: () => ({
      eq: () => ({
        order: async () => ({
          data: table === 'poker_games' ? [{
            id: 'game'
          }] : data
        })
      })
    })
  }));
  function Harness() {
    game = usePayoutGame(user);
    return null;
  }
  await render(<Harness />);
  expect(game).toMatchObject({
    balanced: true,
    allSettled: true,
    totalBuyins: 70,
    totalCashouts: 70
  });
  expect(game.leaderboard.map(p => p.net)).toEqual([30, -30]);
});
