import { uploadAvatar } from '../services/avatar';
import React, { useState, useEffect, useCallback } from 'react';
import { crowns, board, club, community, socialWrite } from '../services/social';
import { origin, share, native, ios } from '../services/links';
import { fmt } from '../utils/calc';
export function Invitation({
  link,
  done
}) {
  const [info, set] = useState(),
    [error, fail] = useState(''),
    [busy, wait] = useState(false);
  const args = link.kind === 'invite' ? {
    token: link.value
  } : {
    group: link.value
  };
  useEffect(() => {
    let live = true;
    club('preview', link.kind === 'invite' ? {
      token: link.value
    } : {
      group: link.value
    }).then(d => {
      if (live) set(d);
    }).catch(e => {
      if (live) fail(e.message);
    });
    return () => {
      live = false;
    };
  }, [link]);
  async function join() {
    wait(true);
    try {
      done((await club('join', args)).id);
    } catch (e) {
      fail(e.message);
      wait(false);
    }
  }
  return <div className="page club social-card">
  <small>Group invitation</small>
  {info ? <>{info.portrait && <img alt="" src={info.portrait} referrerPolicy="no-referrer" />}
   <h2>{info.name}</h2><p>From {info.inviter || 'the host'} · {info.count} members</p><p>{info.description}</p>
   <button disabled={busy} className="submit-btn" onClick={join}>{info.member ? 'Open group' : 'Join Group'}</button></> : !error && 'Loading preview…'}
  {error && <p role="alert">{error}</p>}
  <button disabled={busy} onClick={() => done(null)}>Decline</button>
 </div>;
}
export async function invite(group) {
  try {
    const {
      token
    } = await club('link', {
      group: group.id
    });
    await share("You're invited to join " + group.name + " on Stacked! Open this invitation to preview the group and choose whether to join. Track poker sessions, compare results and stay connected with the group:", origin + '/invite/' + token);
  } catch (e) {
    if (e.name !== 'AbortError') window.alert(e.message);
  }
}
export function EventCard({
  event: e,
  run,
  edit,
  members = [],
  user
}) {
  const start = Date.parse(e.starts),
    end = e.ends ? Date.parse(e.ends) : start + 3600000;
  const going = e.attendance?.filter(a => a.response === 'Going') || [];
  return <article className="social-card">
  <small>Upcoming · in {Math.ceil((start - Date.now()) / 3600000)}h</small>
  <h3>{e.title}</h3><p>{new Date(start).toLocaleString()} {e.ends && '– ' + new Date(end).toLocaleTimeString()}</p>
  <p>{e.place}</p><p>{e.details}</p>
  {members.length > 0 && <small>Host · {members.find(m => m.id === e.organizer)?.name || 'Member'}</small>}
  <p>{e.going} going {e.capacity && ' · ' + (e.capacity - e.going) + ' spaces left'}</p>
  <small>{going.map(a => a.name || 'Player').join(', ')}</small>
  {run && <div className="segments">{['Going', 'Maybe', 'Not going', 'Clear'].map(r => <button key={r} aria-pressed={e.attendance?.some(a => a.id === user.id && a.response === r) || false} onClick={() => run('rsvp', {
        event: e.id,
        response: r === 'Clear' ? null : r
      })}>{r}</button>)}</div>}
  {edit && <><button onClick={() => edit(e)}>Edit</button><button onClick={() => window.confirm('Cancel this event?') && run('cancel', {
        event: e.id
      })}>Cancel event</button></>}
  {ios && <button onClick={() => native.calendar({
      title: e.title,
      start: start / 1000,
      end: end / 1000
    }).catch(e => window.alert(e.message))}>Add to Calendar</button>}
 </article>;
}
function localTime(value) {
  if (!value) return '';
  const date = new Date(value);
  return new Date(+date - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
}
function EventForm({
  event,
  run
}) {
  return <form className="social-form" onSubmit={async ev => {
    ev.preventDefault();
    const args = Object.fromEntries(new FormData(ev.currentTarget));
    args.starts = new Date(args.starts).toISOString();
    args.ends = args.ends ? new Date(args.ends).toISOString() : null;
    args.capacity = args.capacity || null;
    await run('schedule', {
      ...args,
      event: event.id
    });
  }}>
  {Object.entries({
      title: 'Title',
      starts: 'Starts',
      ends: 'Ends',
      place: 'Location',
      details: 'Description, format and notes',
      capacity: 'Maximum attendees'
    }).map(([key, label]) => <label key={key}>{label}<input className="form-input" name={key} required={['title', 'starts'].includes(key)} type={['starts', 'ends'].includes(key) ? 'datetime-local' : key === 'capacity' ? 'number' : 'text'} defaultValue={['starts', 'ends'].includes(key) ? localTime(event[key]) : event[key]} /></label>)}
  <button className="submit-btn">Save poker night</button>
 </form>;
}
function Overview({
  group,
  open
}) {
  const [summary, set] = useState([]);
  useEffect(() => {
    let live = true;
    Promise.all([board('groups', group, 'week', 'total_profit'), board('groups', group, 'month', 'total_profit'), club('messages', {
      group
    }), crowns(group)]).then(data => {
      if (live) set(data);
    }).catch(() => {
      if (live) set([]);
    });
    return () => {
      live = false;
    };
  }, [group]);
  return <>
  {summary[3]?.length > 0 && <p className="award"><i className="ti ti-crown" /> Last month's champions · {summary[3].join(', ')}</p>}
  {['This week', 'This month'].map((title, i) => <section key={title} className="social-card">
   <h3>{title}</h3>{summary[i]?.slice(0, 3).map(row => <button className="rank-row" key={row.user_id} onClick={() => open(row.user_id)}>#{row.rank} {row.username || 'Player'} · {fmt(row.total_profit)}</button>)}
   {!summary[i]?.length && <p>No standings yet</p>}
  </section>)}
  {summary[2]?.length > 0 && <section className="social-card"><h3>Recent activity</h3>{summary[2].slice(-2).map(m => <p key={m.id}>{m.username || 'Member'} · {m.body}</p>)}</section>}
 </>;
}
export default function Club({
  item,
  user,
  close,
  open
}) {
  const group = item.group_id,
    admin = ['owner', 'admin'].includes(item.role);
  const [tab, select] = useState('Overview'),
    [info, set] = useState(),
    [items, list] = useState([]),
    [error, fail] = useState('');
  const [revision, refresh] = useState(0),
    [busy, wait] = useState(false),
    [before, page] = useState(),
    [reply, respond] = useState(),
    [editor, edit] = useState();
  const [period, change] = useState('month');
  const load = useCallback(async () => {
    const info = await club('info', {
      group
    });
    const rows = tab === 'Chat' ? await club('messages', {
      group,
      before
    }) : tab === 'Leaderboard' ? await board('groups', group, period, 'total_profit') : ['Overview', 'Events'].includes(tab) ? await club('events', {
      group
    }) : [];
    return {
      info,
      rows
    };
  }, [group, tab, before, period]);
  useEffect(() => {
    let live = true,
      timer;
    async function fetchRows() {
      try {
        const {
          info,
          rows
        } = await load();
        if (live) {
          set(info);
          list(rows);
          fail('');
        }
      } catch (e) {
        if (live) {
          set(null);
          list([]);
          fail(e.message);
        }
      }
      if (live && tab === 'Chat' && !before) timer = setTimeout(fetchRows, 6000);
    }
    fetchRows();
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [load, revision, tab, before]);
  async function run(action, args = {}) {
    if (busy) return;
    wait(true);
    fail('');
    try {
      await club(action, {
        group,
        ...args
      });
      if (action === 'leave' || action === 'archive') {
        close();
        return;
      }
      if (action === 'transfer') {
        close();
        return;
      }
      if (action === 'revoke') window.alert('All links revoked. Share a new invitation to generate another.');
      respond();
      edit();
      page();
      refresh(n => n + 1);
      return true;
    } catch (e) {
      fail(e.message);
    } finally {
      wait(false);
    }
  }
  async function moderate(m, block) {
    try {
      if (block) {
        if (!window.confirm('Block this sender?')) return;
        await socialWrite('block', {
          user_id: m.author
        });
      } else {
        const reason = window.prompt('Report this message');
        if (!reason) return;
        await community('report', {
          id: m.author,
          reason: 'Message ' + m.id + ' ' + reason
        });
        window.alert('Reported');
      }
      refresh(n => n + 1);
    } catch (e) {
      fail(e.message);
    }
  }
  return <div className="club">
  <button className="club-back" onClick={close}><i className="ti ti-chevron-left" aria-hidden="true" />My groups</button>
  <header className="club-hero">
   <div className="club-identity">
    <span className="club-emblem">{info?.portrait ? <img alt="" src={info.portrait} referrerPolicy="no-referrer" /> : <i className="ti ti-users" aria-hidden="true" />}</span>
    <div><h1>{item.groups.name}</h1><p>{info ? `${info.members.length} members · ${item.role}` : 'Group'}</p></div>
   </div>
   {(admin || info?.member_invites) && <button className="club-invite" onClick={() => invite(item.groups)}><i className="ti ti-link" aria-hidden="true" />Invite</button>}
  </header>
  <nav className="club-tabs" aria-label="Group sections">{['Overview', 'Leaderboard', 'Chat', 'Events', 'Members', 'Settings'].map(t => <button key={t} aria-pressed={tab === t} onClick={() => {
        list([]);
        page();
        edit();
        select(t);
      }}>{t}</button>)}</nav>
  {error && <p role="alert">{error}</p>}
  {info && <fieldset disabled={busy}>
   {tab === 'Overview' && <>
    {info.description && <p className="club-description">{info.description}</p>}
    <section className="club-member-preview"><div className="club-section-heading"><h2>Members</h2><span>{info.members.length}</span></div>
    <div className="club-member-strip">{info.members.slice(0, 6).map(m => <button key={m.id} onClick={() => open(m.id)}><span className="club-member-avatar">{m.avatar_url ? <img alt="" src={m.avatar_url} referrerPolicy="no-referrer" /> : (m.name || 'M').slice(0,1).toUpperCase()}</span><small>{m.name || 'Member'}</small></button>)}</div></section>
    <Overview group={group} open={open} />
    <section className="club-upcoming"><div className="club-section-heading"><h2>Next poker night</h2><button onClick={() => select('Events')}>See events <i className="ti ti-chevron-right" /></button></div>
    {items[0] ? <EventCard event={items[0]} members={info.members} /> : <p className="club-empty">No upcoming nights scheduled.</p>}</section>
   </>}
   {tab === 'Leaderboard' && <>
    <div className="segments">{['week', 'month', 'year', 'all'].map(p => <button key={p} aria-pressed={period === p} onClick={() => change(p)}>{p}</button>)}</div>
    {items.map(r => <button className="rank-row" key={r.user_id} onClick={() => open(r.user_id)}>#{r.rank} {r.username || 'Player'} · {fmt(r.total_profit)}</button>)}
   </>}
   {tab === 'Chat' && <>
    <a href="https://stacked-poker.vercel.app/support" target="_blank" rel="noreferrer">Group safety and support</a>
    {before && <button onClick={() => page()}>Latest</button>}
    {items.length === 40 && <button onClick={() => page(items[0].id)}>Older messages</button>}
    {items.map(m => <article key={m.id} className="social-card">
     {m.avatar_url && <img alt="" src={m.avatar_url} referrerPolicy="no-referrer" />}
     <strong>{m.username || 'Player'}</strong> <small>#{m.id} · {new Date(m.sent).toLocaleString()}</small>
     {m.reply && <p>Reply to #{m.reply}</p>}<p>{m.body}</p>
     <button onClick={() => respond(m.id)}>Reply</button>
     {(admin || m.author === user.id) && <button onClick={() => run('delete_message', {
            id: m.id
          })}>Delete</button>}
     {m.author !== user.id && <><button onClick={() => moderate(m, false)}>Report</button><button onClick={() => moderate(m, true)}>Block</button></>}
    </article>)}
    {reply && <button onClick={() => respond()}>Reply to #{reply} ×</button>}
    <form onSubmit={async e => {
          e.preventDefault();
          const form = e.currentTarget;
          if (await run('message', {
            body: form.body.value,
            reply
          })) form.reset();
        }}>
     <input aria-label="Message" className="form-input" name="body" placeholder="Message the group" required maxLength={2000} />
     <button className="submit-btn">Send</button>
    </form>
   </>}
   {tab === 'Events' && <>
    {admin && <button onClick={() => edit(editor ? null : {})}>{editor ? 'Close' : 'Schedule poker night'}</button>}
    {editor && <EventForm key={editor.id || 'new'} event={editor} run={run} />}
    {items.map(e => <EventCard key={e.id} event={e} {...{
          user,
          run
        }} members={info.members} edit={admin ? edit : null} />)}
   </>}
   {tab === 'Members' && info.members.map(m => <div key={m.id} className="social-card">
    <button onClick={() => open(m.id)}>{m.name} · {m.role}</button>
    {item.role === 'owner' && m.id !== user.id && [m.role === 'admin' ? 'demote' : 'promote', 'transfer', 'remove'].map(a => <button key={a} onClick={() => window.confirm(a + ' ' + m.name + '?') && run(a, {
          target: m.id
        })}>{a === 'transfer' ? 'Transfer ownership' : a}</button>)}
   </div>)}
   {tab === 'Settings' && <>
    <button onClick={() => run('mute', {
          enabled: !info.muted
        })}>{info.muted ? 'Unmute' : 'Mute'} group</button>
    {admin && <><form onSubmit={async e => {
            e.preventDefault();
            const f = e.currentTarget;
            const photo = f.portrait.files[0];
            const settings = {
              description: f.description.value,
              invite_description: f.invite_description.value,
              member_invites: f.invites.checked
            };
            try {
              settings.portrait = photo ? await uploadAvatar(user.id, photo) : info.portrait;
              await run('settings', settings);
            } catch (error) {
              fail(error.message);
            }
          }}>
     <label>Member description<input className="form-input" name="description" defaultValue={info.description || ''} /></label>
     <label>Public invitation description<input className="form-input" name="invite_description" maxLength={500} defaultValue={info.invite_description || ''} /></label>
     <label>Public group picture<input className="form-input" name="portrait" type="file" accept="image/jpeg,image/png,image/webp" /></label>
     <label><input name="invites" type="checkbox" defaultChecked={info.member_invites} /> Members may share links</label>
     <button>Save</button>
    </form><button onClick={() => window.confirm('Revoke all links?') && run('revoke')}>Revoke invitation links</button></>}
    {item.role === 'owner' && <><p>Manual group code · {group}</p>
     <small>Anyone with this legacy code can join unless removed or blocked. Revoking links leaves the code active.</small>
     <button onClick={() => window.confirm('Delete this group for everyone? Memberships will end. Personal session history stays intact.') && run('archive')}>Delete group</button></>}
    {item.role !== 'owner' && <button onClick={() => window.confirm('Leave this group?') && run('leave')}>Leave group</button>}
   </>}
  </fieldset>}
 </div>;
}
