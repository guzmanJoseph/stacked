import { supabase } from '../supabaseClient';

async function call(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}
export const socialRead = (action, args = {}) =>
  call('stacked_social_read', { action, args });
export const socialWrite = (action, args = {}) =>
  call('stacked_social_write', { action, args });
export const socialRankings = (scope, groupKey = null, period = 'all') =>
  call('stacked_rankings', { scope, group_key: groupKey, period });

export const rankingPreferences = (enabled = null) =>
  call('stacked_ranking_preferences', { enabled });
