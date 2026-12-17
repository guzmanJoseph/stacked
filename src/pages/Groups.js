import Club,{Invitation,invite} from './Club';
import {today,fmt} from '../utils/calc';
import {club,board} from '../services/social';
import React, {
  useCallback,
  useEffect,
  useState,
} from 'react';

import { supabase } from '../supabaseClient';
import './Dashboard.css';

function GroupPreview({id,user}){
 const [details,set]=useState();
 useEffect(()=>{
  let live=true;
  Promise.all([club('info',{group:id}),board('groups',id,'month','total_profit')]).then(([info,rows])=>{
   if(live)set({...info,rank:rows.find(r=>r.user_id===user.id)?.rank})
  }).catch(()=>{if(live)set(null)});
  return()=>{live=false}
 },[id,user.id]);
 if(!details)return null;
 return <span className="group-meta">
  {details.members.slice(0,3).map(m=>m.avatar?<img className="mini-avatar" key={m.id} alt="" referrerPolicy="no-referrer" src={m.avatar}/>:null)}
  {details.members.length} members {details.rank&&' · #'+details.rank+' this month'} {details.unread>0&&' · '+details.unread+' unread'}
  {details.next&&<small>Next · {new Date(details.next).toLocaleDateString()}</small>}
 </span>
}

export default function Groups({ user,initialGroup,open,sessions=[] }) {
  const [pending,setPending]=useState([]);
  const [mode,show]=useState('');
  const [selected,select]=useState(initialGroup);
  const [link,preview]=useState();
  const [groupName, setGroupName] =
    useState('');

  const [joinGroupId, setJoinGroupId] =
    useState('');

  const [groups, setGroups] =
    useState([]);

  const groupProfitMap=React.useMemo(()=>{
    const totals={};
    const cutoff=today();
    for(const row of sessions){
      if(row.group_id&&row.date<=cutoff)totals[row.group_id]=(totals[row.group_id]||0)+Number(row.pnl);
    }
    return totals
  },[sessions]);

  // LOAD GROUPS
  // =========================================

  const loadGroups = useCallback(async () => {
    if (!user?.id) return;

    const { data, error } = await supabase
      .from('group_members')
      .select(
        `
        group_id,
        role,
        groups (
          id,
          name,
          owner_id,
          member_invites,portrait,
          created_at
        )
        `
      )
      .eq('user_id', user.id);

    if (error) {
      console.error(
        'Load groups error:',
        error
      );

      return;
    }

    setGroups(data || []);
    try{setPending(await club('pending'))}catch(e){window.alert(e.message)}
  }, [user?.id]);


  useEffect(() => {
    loadGroups();
  }, [loadGroups]);


  // =========================================
  // CREATE GROUP
  // =========================================

  async function createGroup(){
    if(!groupName.trim())return;
    try{
      const {id}=await club('create',{name:groupName.trim()});
      await loadGroups();select(id);show('');setGroupName('');
    }catch(e){window.alert(e.message)}
  }
  function joinGroup(){
    if(joinGroupId.trim())preview({kind:'join',value:joinGroupId.trim()})
  }

  // ENTER KEY SUPPORT
  // =========================================

  function handleCreateKeyDown(e) {
    if (e.key === 'Enter') {
      createGroup();
    }
  }


  function handleJoinKeyDown(e) {
    if (e.key === 'Enter') {
      joinGroup();
    }
  }


  // =========================================
  // RENDER
  // =========================================

  const current=groups.find(m=>m.group_id===selected);
  if(link)return <Invitation link={link} done={async id=>{if(!id&&link.kind==='invite')try{await club('decline',{token:link.value})}catch(e){window.alert(e.message);return}preview(null);await loadGroups();if(id){select(id);show('')}}}/>;
  if(current)return <Club item={current} user={user} open={open} close={()=>{select(null);loadGroups()}}/>;
  return (
    <div className="page">
      {/* HEADER */}

      <div className="page-header">
        <div>
          <h1 className="page-title">
            Groups
          </h1>

          <p className="page-subtitle">
            Create a poker crew, invite friends,
            and compete together.
          </p>
        </div>
      </div>


      {/* =====================================
          CREATE / JOIN
      ===================================== */}

      <div className="segments">{['Create Group','Join Group','Pending invitations'].map(label=><button key={label} aria-pressed={mode===label} onClick={()=>show(mode===label?'':label)}>{label}</button>)}</div>
      <div>


        {mode==='Pending invitations'&&(pending.length?pending.map(p=><button key={p.token} className="social-pill" onClick={()=>preview({kind:'invite',value:p.token})}>{p.name}</button>):<p>No pending invitations.</p>)}
        {/* CREATE GROUP */}

        {mode==='Create Group'&&<div className="group-action-card">
          <div className="group-action-header">
            <span className="stat-label">
              Create Group
            </span>

            <i
              className="ti ti-users-plus"
              aria-hidden="true"
            />
          </div>

          <input
            className="form-input"
            type="text"
            placeholder="e.g. Hard Rock Crew"
            value={groupName}
            onChange={(e) =>
              setGroupName(
                e.target.value
              )
            }
            onKeyDown={
              handleCreateKeyDown
            }
          />

          <button
            className="submit-btn"
            onClick={createGroup}
            type="button"
          >
            Create Group
          </button>
        </div>}
        {mode==='Join Group'&&<div className="group-action-card">
          <div className="group-action-header">
            <span className="stat-label">
              Join Group
            </span>

            <i
              className="ti ti-login"
              aria-hidden="true"
            />
          </div>

          <input
            className="form-input"
            type="text"
            placeholder="Paste group code"
            value={joinGroupId}
            onChange={(e) =>
              setJoinGroupId(
                e.target.value
              )
            }
            onKeyDown={
              handleJoinKeyDown
            }
          />

          <button
            className="submit-btn"
            onClick={joinGroup}
            type="button"
          >
            Join Group
          </button>
        </div>}
      </div>


      {/* =====================================
          MY GROUPS
      ===================================== */}

      <div className="section-hdr">
        <span className="section-label">
          My Groups
        </span>

        <span className="group-count">
          {groups.length}
        </span>
      </div>


      {/* EMPTY */}

      {groups.length === 0 ? (
        <div className="empty-state">
          <i
            className="ti ti-users"
            aria-hidden="true"
          />

          <span>
            You are not in any groups yet.
          </span>
        </div>
      ) : (
        <div className="groups-list">
          {groups.map((item) => {
            const group =
              item.groups;

            const profit =
              groupProfitMap[
                item.group_id
              ] || 0;

            return (
              <div
                className="group-card"
                key={item.group_id}
              >
                <button type="button" className="group-card-main" onClick={()=>select(item.group_id)}>
                  {group?.portrait?<img alt="" className="group-icon" src={group.portrait} referrerPolicy="no-referrer"/>:<div className="group-icon">
                    <i
                      className="ti ti-users"
                      aria-hidden="true"
                    />
                  </div>}

                  <div className="group-card-info">
                    <span className="group-name">
                      {group?.name ||
                        'Unnamed Group'}
                    </span>

                    <span className="group-meta">
                      {item.role}</span><GroupPreview id={item.group_id} user={user}/>
                  </div>
                </button>
                {/* GROUP PROFIT */}

                <div className="group-card-right">
                  <span
                    className={`group-profit ${
                      profit > 0
                        ? 'positive'
                        : profit < 0
                        ? 'negative'
                        : ''
                    }`}
                  >
                    {fmt(profit)}
                  </span>

                  <span className="group-profit-label">
                    Your P&L
                  </span>
                </div>


                {/* INVITE */}

                {(item.role!=='member'||group?.member_invites)&&<button
                  className="group-copy-btn"
                  type="button"
                  onClick={() =>
                    invite(group)
                  }
                  title="Share invitation"
                >
                  <i
                    className="ti ti-link"
                    aria-hidden="true"
                  />

                  <span>
                    Invite
                  </span>
                </button>}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}