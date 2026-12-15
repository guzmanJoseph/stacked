import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../supabaseClient';
import { socialRankings, rankingPreferences } from '../services/social';
import { fmt, today } from '../utils/calc';
import './Dashboard.css';
import './Leaderboard.css';

const filters=[['everyone','Everyone','world'],['friends','Friends','users'],['groups','Groups','circles'],['personal','Personal','user']];
const periods=[['week','This week'],['month','This month'],['year','This year'],['all','All time']];
const icon=name=><i className={'ti ti-'+name} aria-hidden="true"/>;
const moneyClass=n=>Number(n)<0?'rank-negative':'rank-positive';
const nameOf=row=>row.username||row.display_name||'Player';

function RankAvatar({row}){
 const [failed,setFailed]=useState(false);
 useEffect(()=>setFailed(false),[row.avatar_url]);
 return <span className="rank-avatar">{row.avatar_url&&!failed?<img src={row.avatar_url} alt="" referrerPolicy="no-referrer" onError={()=>setFailed(true)}/>:nameOf(row).slice(0,1).toUpperCase()}</span>;
}
function RankRow({row,user,onProfile}){
 const mine=row.user_id===user.id;
 return <button className={'rank-row'+(mine?' rank-row-me':'')} type="button" onClick={()=>onProfile?.(row.user_id)}>
  <span className={'rank-number rank-number-'+row.rank}>{row.rank===1?icon('crown'):row.rank}</span>
  <RankAvatar row={row}/>
  <span className="rank-player"><strong>{nameOf(row)}{mine&&<small> You</small>}</strong><small>{row.sessions} sessions · {Number(row.hours||0).toFixed(1)}h</small></span>
  <span className="rank-value"><strong className={moneyClass(row.total_profit)}>{fmt(row.total_profit)}</strong><small>{Number(row.hours)>0?fmt(Number(row.total_profit)/Number(row.hours))+'/hr':'—'}</small></span>
 </button>;
}
function periodStart(period){
 if(period==='all')return '';
 const date=today();
 if(period==='month')return date.slice(0,7)+'-01';
 if(period==='year')return date.slice(0,4)+'-01-01';
 const d=new Date(date+'T00:00:00Z');
 d.setUTCDate(d.getUTCDate()-(d.getUTCDay()+6)%7);
 return d.toISOString().slice(0,10);
}
export default function Leaderboard({user,onProfile}){
 const [filter,setFilter]=useState('everyone');
 const [period,setPeriod]=useState('all');
 const [groups,setGroups]=useState([]);
 const [group,setGroup]=useState('');
 const [rows,setRows]=useState([]);
 const [personal,setPersonal]=useState([]);
 const [pref,setPref]=useState(null);
 const [loading,setLoading]=useState(true);
 const [saving,setSaving]=useState(false);
 const [error,setError]=useState('');
 const [prefError,setPrefError]=useState('');
 const [groupError,setGroupError]=useState('');
 const [revision,setRevision]=useState(0);
 const key=JSON.stringify([user.id,filter,period,group,revision]);
 const [loadedKey,setLoadedKey]=useState('');
 useEffect(()=>{
  let active=true;
  supabase.from('group_members').select('group_id,groups(id,name)').eq('user_id',user.id).then(({data,error})=>{
   if(!active)return;
   if(error){setGroupError(error.message);return;}
   const list=(data||[]).map(m=>({id:m.group_id,name:m.groups?.name||'Unnamed group'}));
   setGroups(list);setGroup(v=>list.some(g=>g.id===v)?v:list[0]?.id||'');
  });
  return()=>{active=false;};
 },[user.id]);
 useEffect(()=>{
  let active=true;
  rankingPreferences().then(p=>{if(active){setPref(p);setPrefError('');}}).catch(e=>{if(active)setPrefError(e.message);});
  return()=>{active=false;};
 },[user.id,revision]);
 useEffect(()=>{
  let active=true;
  setLoading(true);setError('');setRows([]);setPersonal([]);
  (async()=>{
   try{
    if(filter==='personal'){
     let query=supabase.from('poker_sessions').select('pnl,hours,date').eq('user_id',user.id).is('group_id',null);
     const since=periodStart(period);if(since)query=query.gte('date',since);
     const {data,error}=await query;if(error)throw error;if(active)setPersonal(data||[]);
    }else if(filter!=='groups'||group){
     const data=await socialRankings(filter,filter==='groups'?String(group):null,period);
     if(active)setRows(data||[]);
    }
   }catch(e){if(active)setError(e.message);}
   finally{if(active){setLoadedKey(key);setLoading(false);}}
  })();
  return()=>{active=false;};
 },[user.id,filter,period,group,key]);
 const stats=useMemo(()=>{
  const total=personal.reduce((a,s)=>a+Number(s.pnl||0),0),hours=personal.reduce((a,s)=>a+Number(s.hours||0),0);
  const wins=personal.filter(s=>Number(s.pnl)>0).length;
  return {total,hours,hourly:hours?total/hours:0,winRate:personal.length?100*wins/personal.length:0,biggest:personal.reduce((a,s)=>Math.max(a,Number(s.pnl||0)),0)};
 },[personal]);
 const toggle=async()=>{
  if(!pref?.has_profile){onProfile?.(user.id);return;}
  const enabled=!pref.enabled;
  if(enabled&&!window.confirm('Join rankings? Your totals, session count and hours for all logged sessions, including ones not posted to your feed, will be visible to '+(pref.is_private?'approved followers who follow you.':'signed-in players.')+' Raw sessions and buy-in/cash-out are not shared.'))return;
  setSaving(true);setPrefError('');
  try{setPref(await rankingPreferences(enabled));setRevision(v=>v+1);}
  catch(e){setPrefError(e.message);}
  finally{setSaving(false);}
 };
 const ready=!loading&&loadedKey===key;
 const ranked=rows.filter(r=>r.is_ranked!==false);
 const mine=rows.find(r=>r.user_id===user.id);
 const social=filter==='everyone'||filter==='friends';
 const heading=filter==='groups'?(groups.find(g=>g.id===group)?.name||'Group rankings'):filter==='friends'?'Friends rankings':'Community rankings';
 const privateEveryone=filter==='everyone'&&pref?.enabled&&pref.is_private;
 return <div className="page rank-page">
  <header className="rank-header"><div><h1 className="page-title">Leaderboard</h1><p>Track your edge.</p></div><span className="rank-header-icon">{icon('trophy')}</span></header>
  <nav className="rank-tabs" aria-label="Leaderboard views">{filters.map(([id,label,glyph])=><button key={id} type="button" aria-pressed={filter===id} className={filter===id?'active':''} onClick={()=>setFilter(id)}>{icon(glyph)}<span>{label}</span></button>)}</nav>
  <div className="rank-toolbar"><strong>{filter==='personal'?'Your performance':heading}</strong><label className="rank-period">{icon('calendar')}<select aria-label="Ranking period" value={period} onChange={e=>setPeriod(e.target.value)}>{periods.map(([id,label])=><option value={id} key={id}>{label}</option>)}</select>{icon('chevron-down')}</label></div>
  {filter==='groups'&&<label className="rank-group-label">Choose a group<select className="form-input" value={group} onChange={e=>setGroup(e.target.value)}><option value="" disabled>Select group</option>{groups.map(g=><option key={g.id} value={g.id}>{g.name}</option>)}</select></label>}
  {filter==='groups'&&groupError&&<p role="alert" className="rank-negative">{groupError}</p>}
  {error&&<div role="alert" className="rank-error">{error}<button type="button" onClick={()=>setRevision(v=>v+1)}>Retry</button></div>}
  {prefError&&social&&<p role="alert" className="rank-negative rank-note">{prefError}</p>}
  {!ready?<div className="rank-loading" role="status" aria-label="Loading rankings"><div/><div/></div>:!error&&(
   filter==='personal'?<><section className="rank-summary"><div className="rank-summary-label">{icon('chart-line')} Your net profit <small>Private · non-group sessions</small></div><strong className={moneyClass(stats.total)}>{fmt(stats.total)}</strong><div className="rank-summary-meta"><span>{personal.length} sessions</span><span>{stats.hours.toFixed(1)} hours</span></div></section><div className="rank-personal-grid">{[['Hourly rate',fmt(stats.hourly),moneyClass(stats.hourly)],['Win rate',stats.winRate.toFixed(0)+'%',''],['Biggest win',fmt(stats.biggest),'rank-positive'],['Sessions',personal.length,'']].map(([label,value,cls])=><div key={label}><small>{label}</small><strong className={cls}>{value}</strong></div>)}</div></>:<>
    {mine&&<section className="rank-summary"><div className="rank-summary-label">{icon('chart-line')} Your net profit <small>{mine.is_ranked===false?'Only you':mine.rank?'Rank #'+mine.rank:'Your results'}</small></div><strong className={moneyClass(mine.total_profit)}>{fmt(mine.total_profit)}</strong><div className="rank-summary-meta"><span>{mine.sessions} sessions</span><span>{Number(mine.hours||0).toFixed(1)} hours</span></div></section>}
    {social&&pref&&<div className="rank-consent"><div><strong>{pref.enabled?(privateEveryone?'Private account':'You’re in the rankings'):'Join the rankings'}</strong><p>{pref.enabled?(privateEveryone?'Public rankings require a public profile. Friends can still see your totals.':'Your aggregate results are shared. You can opt out anytime.'):'Share aggregate results from all logged sessions, without posting them.'}</p></div><button type="button" disabled={saving} className="rank-consent-button" onClick={privateEveryone?()=>onProfile?.(user.id):toggle}>{saving?'Saving…':privateEveryone?'Profile':pref.enabled?'Opt out':pref.has_profile?'Join':'Set up'}</button></div>}
    {privateEveryone&&<button type="button" className="rank-text-action" disabled={saving} onClick={toggle}>Opt out of rankings</button>}
    {ranked.length>0?<section className="rank-list"><div className="rank-list-heading"><span>PLAYER</span><span>NET PROFIT</span></div>{ranked.map((r,i)=><RankRow key={r.user_id} row={{...r,rank:r.rank??i+1}} user={user} onProfile={onProfile}/>)}</section>:<div className="rank-empty"><span>{icon(filter==='groups'?'users':'trophy')}</span><h2>{filter==='groups'&&!group?'No group selected':'No ranked players yet'}</h2><p>{filter==='groups'?'Choose a group with logged sessions.':filter==='friends'?'Follow players who have joined rankings.':'Players appear after opting in and logging a session.'}</p>{social&&<button className="rank-text-action" type="button" onClick={()=>onProfile?.(user.id)}>Manage your profile</button>}</div>}
   </>)}
 </div>;
}
