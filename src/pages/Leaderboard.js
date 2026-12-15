import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../supabaseClient';
import { socialRankings } from '../services/social';
import { fmt } from '../utils/calc';
import './Dashboard.css';
import './Friends.css';

const filters = [['everyone','Everyone'],['friends','Friends'],['groups','My Groups'],['personal','Personal']];
const periods = [['week','This week'],['month','This month'],['year','This year'],['all','All time']];
export default function Leaderboard({ user, onProfile }) {
  const [filter, setFilter] = useState('everyone');
  const [period, setPeriod] = useState('all');
  const [groups, setGroups] = useState([]);
  const [group, setGroup] = useState('');
  const [rows, setRows] = useState([]);
  const [personal, setPersonal] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [groupError, setGroupError] = useState('');
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    let active = true;
    setGroupError('');
    supabase.from('group_members').select('group_id,groups(id,name)').eq('user_id', user.id).then(({data,error}) => {
      if (!active) return;
      if (error) { setGroupError(error.message); return; }
      const list = (data || []).map(m => ({ id: m.group_id, name: m.groups?.name || 'Unnamed Group' }));
      setGroups(list); setGroup(current => list.some(g => g.id === current) ? current : list[0]?.id || '');
    });
    return () => { active = false; };
  }, [user.id, revision]);
  useEffect(() => {
    let active = true;
    setLoading(true); setRows([]); setPersonal([]); setError('');
    (async () => {
      try {
        if (filter === 'personal') {
          const { data, error } = await supabase.from('poker_sessions').select('pnl,hours,date').eq('user_id',user.id).is('group_id',null);
          if (error) throw error;
          if (active) setPersonal(data || []);
        } else if (filter !== 'groups' || group) {
          const data = await socialRankings(filter, filter === 'groups' ? String(group) : null, period);
          if (active) setRows(data || []);
        }
      } catch (e) { if (active) setError(e.message); }
      finally { if (active) setLoading(false); }
    })();
    return () => { active = false; };
  }, [user.id, filter, group, period, revision]);
  const stats = useMemo(() => {
    const total = personal.reduce((a,s) => a + Number(s.pnl || 0),0);
    const hours = personal.reduce((a,s) => a + Number(s.hours || 0),0);
    const wins = personal.filter(s => Number(s.pnl || 0) > 0).length;
    return { total, hours, wins, hourly: hours ? total/hours : 0, winRate: personal.length ? 100*wins/personal.length : 0, biggest: personal.reduce((a,s) => Math.max(a,Number(s.pnl || 0)),0) };
  }, [personal]);
  const color = value => Number(value) >= 0 ? 'pos' : 'neg';
  return <div className="page">
    <div className="page-header"><div><h1 className="page-title">Leaderboard</h1><p className="page-subtitle">Compare shared performance, groups and personal sessions.</p></div></div>
    <div className="social-tabs" aria-label="Leaderboard filter">{filters.map(([key,label]) => <button key={key} className={filter === key ? 'active' : ''} type="button" onClick={() => {setFilter(key);setPeriod('all');}}>{label}</button>)}</div>
    {filter !== 'personal' && <div className="social-tabs" aria-label="Ranking period">{periods.map(([key,label]) => <button key={key} className={period === key ? 'active' : ''} type="button" onClick={() => setPeriod(key)}>{label}</button>)}</div>}
    {filter === 'groups' && <div className="leaderboard-group-tabs">{groups.map(g => <button type="button" key={g.id} className={'leaderboard-group-tab ' + (group === g.id ? 'active' : '')} onClick={() => setGroup(g.id)}>{g.name}</button>)}{groupError && <p role="alert">{groupError}</p>}{!groups.length && !groupError && <p className="day-empty">You're not in any groups yet.</p>}</div>}
    {filter === 'friends' && <p className="social-muted">Results from you and people you follow who opted into shared statistics.</p>}
    {filter === 'everyone' && <p className="social-muted">Only players who explicitly share financial statistics on public social profiles are ranked, plus your own opted-in results.</p>}
    {error && <div className="social-card" role="alert">{error} <button className="social-pill" type="button" onClick={() => setRevision(v=>v+1)}>Retry</button></div>}
    {loading ? <div className="social-skeletons" role="status" aria-label="Loading leaderboard"><div/><div/></div> : !error && (filter === 'personal' ? <>
      <div className="section-hdr"><span className="section-label">Personal Sessions</span></div>
      {!personal.length ? <p className="day-empty">No personal sessions yet.</p> : <div className="personal-leaderboard-stats">
        {[['Total P&L',fmt(stats.total),color(stats.total)],['Sessions',personal.length,''],['Hours',stats.hours.toFixed(1),''],['Hourly',fmt(stats.hourly)+'/hr',color(stats.hourly)],['Win Rate',stats.winRate.toFixed(0)+'%',''],['Biggest Win',fmt(stats.biggest),'pos']].map(([label,value,cls])=><div className="personal-stat-card" key={label}><span>{label}</span><strong className={cls}>{value}</strong></div>)}
      </div>}
    </> : <>
      <div className="section-hdr"><span className="section-label">{filter === 'groups' ? (groups.find(g=>g.id===group)?.name || 'Group') + ' Rankings' : filter === 'friends' ? 'Friends Rankings' : 'App Rankings'}</span></div>
      {!rows.length ? <p className="day-empty">No eligible leaderboard results yet.</p> : rows.map((row,index) => <div className={'entry-card ' + (row.user_id === user.id ? 'active' : '')} key={row.user_id}>
        <div className="entry-left"><button type="button" className="entry-name" style={{textAlign:'left'}} onClick={() => onProfile?.(row.user_id)}>#{index+1} {row.username || row.display_name || 'Player'}{row.user_id === user.id ? ' (You)' : ''}</button><span className="entry-sub">{row.sessions} sessions · {Number(row.hours).toFixed(1)}h · {fmt(Number(row.hours) ? Number(row.total_profit)/Number(row.hours) : 0)}/hr</span></div>
        <div className="entry-right"><span className={'entry-amount ' + color(row.total_profit)}>{fmt(row.total_profit)}</span></div>
      </div>)}
    </>)}
  </div>;
}
