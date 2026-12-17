import {performanceTotals} from '../utils/performance';
import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../supabaseClient';
import { board } from '../services/social';
import { fmt, today } from '../utils/calc';
import './Dashboard.css';
import './Leaderboard.css';

const filters=[['everyone','Everyone','world'],['friends','Friends','users'],['groups','Groups','circles'],['personal','Personal','user']];
export const periods=[['week','This week'],['month','This month'],['year','This year'],['all','All time']];
const icon=name=><i className={'ti ti-'+name} aria-hidden="true"/>;
const moneyClass=n=>Number(n)<0?'rank-negative':'rank-positive';
const nameOf=row=>row.username||row.display_name||'Player';

function RankAvatar({row}){
 const [failed,setFailed]=useState(false);
 useEffect(()=>setFailed(false),[row.avatar_url]);
 return <span className="rank-avatar">{row.avatar_url&&!failed?<img src={row.avatar_url} alt="" referrerPolicy="no-referrer" onError={()=>setFailed(true)}/>:nameOf(row).slice(0,1).toUpperCase()}</span>;
}
export function formatMetric(row,key){
 const n=row?.[key];
 return n==null?'—':key==='win_rate'?Number(n).toFixed(1)+'%':fmt(n)+(key==='hourly'?'/hr':'');
}
function RankRow({row,user,onProfile,metric}){
 const mine=row.user_id===user.id;
 return <button className={'rank-row'+(mine?' rank-row-me':'')} type="button" onClick={()=>onProfile?.(row.user_id)}>
  <span className={'rank-number rank-number-'+row.rank}>{row.rank??'—'}</span>
  <RankAvatar row={row}/>
  <span className="rank-player"><strong>{nameOf(row)}{mine&&<small> You</small>}</strong><small>{row.movement!=null&&row.movement!==0&&(row.movement>0?"↑ ":"↓ ")+Math.abs(row.movement)+" · "}{row.sessions} sessions · {Number(row.hours||0).toFixed(1)}h</small></span>
  <span className="rank-value"><strong className={moneyClass(row[metric])}>{formatMetric(row,metric)}</strong><small>{formatMetric(row,metric==='total_profit'?'win_rate':'total_profit')}</small></span>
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
 const [metric,setMetric]=useState('total_profit');
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const [groupError,setGroupError]=useState('');
 const [revision,setRevision]=useState(0);
 const key=JSON.stringify([user.id,filter,period,group,metric,revision]);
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
  setLoading(true);setError('');setRows([]);setPersonal([]);
  (async()=>{
   try{
    if(filter==='personal'){
     const sessions=[];
     for(let offset=0;active;offset+=500){
     let query=supabase.from('poker_sessions').select('pnl,hours,date').eq('user_id',user.id).is('group_id',null).lte('date',today()).order('id').range(offset,offset+499);
     const since=periodStart(period);if(since)query=query.gte('date',since);
     const {data,error}=await query;if(error)throw error;sessions.push(...data);
     if(data.length<500)break;
     }
     if(active)setPersonal(sessions);
    }else if(filter!=='groups'||group){
     const data=await board(filter,filter==='groups'?String(group):null,period,metric);
     if(active)setRows(data||[]);
    }
   }catch(e){if(active)setError(e.message);}
   finally{if(active){setLoadedKey(key);setLoading(false);}}
  })();
  return()=>{active=false;};
 },[user.id,filter,period,group,key,metric]);
 const stats=useMemo(()=>performanceTotals(personal),[personal]);
 const ready=!loading&&loadedKey===key;
 const ranked=rows.filter(r=>r.is_ranked!==false);
 const mine=rows.find(r=>r.user_id===user.id);
 const social=filter==='everyone'||filter==='friends';
 const heading=filter==='groups'?(groups.find(g=>g.id===group)?.name||'Group rankings'):filter==='friends'?'Friends rankings':'Community rankings';
 return <div className="page rank-page">
  <header className="rank-header"><div><h1 className="page-title">Leaderboard</h1><p>Track your edge.</p></div><span className="rank-header-icon">{icon('trophy')}</span></header>
  <nav className="rank-tabs" aria-label="Leaderboard views">{filters.map(([id,label,glyph])=><button key={id} type="button" aria-pressed={filter===id} className={filter===id?'active':''} onClick={()=>setFilter(id)}>{icon(glyph)}<span>{label}</span></button>)}</nav>
  <div className="rank-toolbar"><strong>{filter==='personal'?'Your performance':heading}</strong><label className="rank-period">{icon('calendar')}<select aria-label="Ranking period" value={period} onChange={e=>setPeriod(e.target.value)}>{periods.map(([id,label])=><option value={id} key={id}>{label}</option>)}</select>{icon('chevron-down')}</label></div>
  {filter==='groups'&&<label className="rank-group-label">Choose a group<select className="form-input" value={group} onChange={e=>setGroup(e.target.value)}><option value="" disabled>Select group</option>{groups.map(g=><option key={g.id} value={g.id}>{g.name}</option>)}</select></label>}
  {filter==='groups'&&groupError&&<p role="alert" className="rank-negative">{groupError}</p>}
  {error&&<div role="alert" className="rank-error">{error}<button type="button" onClick={()=>setRevision(v=>v+1)}>Retry</button></div>}
  {filter!=='personal'&&<div className="segments">{Object.entries({total_profit:'Net profit',win_rate:'Win rate',hourly:'Hourly'}).map(([id,title])=><button key={id} aria-pressed={metric===id} onClick={()=>setMetric(id)}>{title}</button>)}</div>}
  {!ready?<div className="rank-loading" role="status" aria-label="Loading rankings"><div/><div/></div>:!error&&(
   filter==='personal'?<><section className="rank-summary"><div className="rank-summary-label">{icon('chart-line')} Your net profit <small>Private · non-group sessions</small></div><strong className={moneyClass(stats.total)}>{fmt(stats.total)}</strong><div className="rank-summary-meta"><span>{personal.length} sessions</span><span>{stats.hours.toFixed(1)} hours</span></div></section><div className="rank-personal-grid">{[['Hourly rate',formatMetric(stats,'hourly'),moneyClass(stats.hourly)],['Win rate',personal.length?stats.winRate.toFixed(0)+'%':'—',''],['Biggest win',fmt(stats.biggest),'rank-positive'],['Sessions',personal.length,'']].map(([label,value,cls])=><div key={label}><small>{label}</small><strong className={cls}>{value}</strong></div>)}</div></>:<>
    {mine&&<button className="rank-text-action" onClick={()=>onProfile(user.id)}>You · {mine.rank?'#'+mine.rank:'Unranked'} · {formatMetric(mine,metric)}</button>}
    {ranked.length>0?<><div className="podium">{ranked.filter(r=>r.rank&&r.rank<=3).slice(0,3).map(r=><button key={r.user_id} data-place={r.rank} onClick={()=>onProfile(r.user_id)}>
      <small>{r.rank===1&&icon('crown')} #{r.rank}</small><RankAvatar row={r}/><strong>{nameOf(r)}</strong>{formatMetric(r,metric)}
    </button>)}</div><section className="rank-list"><div className="rank-list-heading"><span>PLAYER</span><span>{metric.replace('_',' ')}</span></div>{ranked.map(r=><RankRow key={r.user_id} row={r} metric={metric} user={user} onProfile={onProfile}/>)}</section></>:<div className="rank-empty"><span>{icon(filter==='groups'?'users':'trophy')}</span><h2>{filter==='groups'&&!group?'No group selected':'No ranked players yet'}</h2><p>{filter==='groups'?'Choose a group with logged sessions.':filter==='friends'?'Add friends to compare results.':'Eligible players appear after logging a session.'}</p>{social&&<button className="rank-text-action" type="button" onClick={()=>onProfile?.(user.id)}>Manage your profile</button>}</div>}
   </>)}
 </div>;
}
