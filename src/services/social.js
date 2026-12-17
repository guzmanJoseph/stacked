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
export const board = (scope, group_key, period, metric) =>
  call('stacked_standings', { scope, group_key, period, metric });
export const privacy = (changes = {}) => call('stacked_privacy', {changes});
export const community = (action, args = {}) => call('stacked_community', {action,args});
export const club = (action, args = {}) => call('stacked_club', {action,args});

export const categories=(muted=null)=>call('stacked_categories',{muted});

export const inbox=()=>call('stacked_inbox',{});
export const reportMonth=month_key=>call('stacked_report_month',{month_key});
export const device=(device_token,enabled)=>call('stacked_device',{device_token,enabled});
export const crowns=gid=>call('stacked_crowns',{gid});
