import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import { supabase } from './supabaseClient';
jest.mock('./supabaseClient', () => ({
  supabase: {
    auth: {
      getSession: jest.fn(),
      onAuthStateChange: jest.fn()
    },
    from: jest.fn(),
    rpc: jest.fn()
  }
}));
jest.mock('react-chartjs-2', () => ({
  Line: () => null
}));
global.IS_REACT_ACT_ENVIRONMENT = true;
let root, host, signIn;
const session = {
  user: {
    id: '00000000-0000-0000-0000-000000000010',
    email: 'demo@example.invalid'
  }
};
async function start(signedIn) {
  supabase.auth.getSession.mockResolvedValue({
    data: {
      session: signedIn ? session : null
    }
  });
  await act(async () => {
    root.render(<App />);
  });
}
beforeEach(() => {
  jest.clearAllMocks();
  localStorage.clear();
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  supabase.auth.onAuthStateChange.mockImplementation(handler => {
    signIn = () => handler('SIGNED_IN', session);
    return {
      data: {
        subscription: {
          unsubscribe: jest.fn()
        }
      }
    };
  });
  supabase.from.mockImplementation(() => {
    const query = {
      data: []
    };
    for (const method of ['select', 'eq', 'order', 'range', 'is', 'lte']) query[method] = () => query;
    query.then = fn => Promise.resolve(fn({
      data: []
    }));
    return query;
  });
  supabase.rpc.mockImplementation(async (name, args) => {
    if (name === 'stacked_club' && args.action === 'preview') return {
      data: {
        name: 'Friday night',
        count: 5
      }
    };
    if (name === 'stacked_social_read' && args.action === 'me') return {
      data: {
        unread: 0,
        profile: {
          id: session.user.id,
          username: 'Player'
        }
      }
    };
    if (name === 'stacked_standings') return {
      data: [{
        user_id: session.user.id,
        username: 'abcdefghijklmnopqrstuvwx',
        rank: 1,
        total_profit: -1234567,
        hours: 5,
        sessions: 1,
        win_rate: 0
      }]
    };
    return {
      data: []
    };
  });
});
afterEach(() => {
  act(() => root.unmount());
  host.remove();
});
test('signed-out invitation survives authentication, then waits for confirmation', async () => {
  localStorage.setItem('stacked.pending', JSON.stringify({
    kind: 'invite',
    value: 'ab'.repeat(32)
  }));
  await start(false);
  expect(host.querySelector('#email')).not.toBeNull();
  expect(supabase.rpc).not.toHaveBeenCalled();
  await act(async () => signIn());
  expect(host.textContent).toContain('Friday night');
  expect(host.textContent).toContain('Join Group');
  expect(supabase.rpc.mock.calls.some(([, args]) => args.action === 'join')).toBe(false);
  await act(async () => Array.from(host.querySelectorAll('button')).find(b => b.textContent === 'Decline').click());
  expect(localStorage.getItem('stacked.pending')).toBeNull();
});
test.each([320, 390, 430])('navigation and empty account DOM at %i CSS pixels', async width => {
  window.innerWidth = width;
  await start(true);
  const tabs = host.querySelectorAll('nav[aria-label="Main navigation"] button');
  expect(Array.from(tabs, b => b.textContent.trim())).toEqual(['Home', 'Sessions', 'Payouts', 'Social', 'Calendar']);
  expect(host.textContent).toContain('No sessions yet');
  await act(async () => tabs[2].click());
  expect(host.querySelector('.fab')).toBeNull();
  await act(async () => tabs[3].click());
  const social = host.querySelectorAll('nav[aria-label="Social"] button');
  expect(Array.from(social, b => b.textContent)).toEqual(['Feed', 'Friends', 'Rankings', 'Groups']);
  await act(async () => social[2].click());
  expect(host.textContent).toContain('abcdefghijklmnopqrstuvwx');
  expect(host.textContent).toContain('-$1234567.00');
  await act(async () => tabs[4].click());
  await act(async () => tabs[3].click());
  expect(host.querySelector('nav[aria-label="Social"] [aria-pressed=true]').textContent).toBe('Rankings');
});
