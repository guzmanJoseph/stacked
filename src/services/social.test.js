import { supabase } from '../supabaseClient';
import { socialRead, socialWrite, socialRankings, rankingPreferences } from './social';

jest.mock('../supabaseClient', () => ({ supabase: { rpc: jest.fn() } }));

beforeEach(() => supabase.rpc.mockReset());

test('feed and profile are read through the authorized RPC', async () => {
  supabase.rpc.mockResolvedValue({ data: [], error: null });
  await expect(socialRead('feed', { offset: 50 })).resolves.toEqual([]);
  expect(supabase.rpc).toHaveBeenCalledWith('stacked_social_read', { action: 'feed', args: { offset: 50 } });
});

test('publication preserves explicit result opt-out', async () => {
  supabase.rpc.mockResolvedValue({ data: {}, error: null });
  const args = { session_id: '123', share_profit: false, caption: 'Session' };
  await socialWrite('publish', args);
  expect(supabase.rpc).toHaveBeenCalledWith('stacked_social_write', { action: 'publish', args });
});

test('friends rank uses authorized aggregate endpoint', async () => {
  supabase.rpc.mockResolvedValue({ data: [], error: null });
  await socialRankings('friends', null, 'week');
  expect(supabase.rpc).toHaveBeenCalledWith('stacked_rankings', { scope: 'friends', group_key: null, period: 'week' });
});

test('backend authorization errors are propagated', async () => {
  supabase.rpc.mockResolvedValue({ data: null, error: { message: 'Not authorized' } });
  await expect(socialWrite('like', { post_id: 'x' })).rejects.toThrow('Not authorized');
});

test('rankings consent is a separate explicit write', async () => {
 supabase.rpc.mockResolvedValue({ data: { enabled: true }, error: null });
 await rankingPreferences(true);
 expect(supabase.rpc).toHaveBeenCalledWith('stacked_ranking_preferences', { enabled: true });
});
