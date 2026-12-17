import { supabase } from '../supabaseClient';
import React, { useEffect, useState } from 'react';
import { Line } from 'react-chartjs-2';
import { periods, formatMetric } from './Leaderboard';
import { community, club } from '../services/social';
import { native, ios, origin, route, share } from '../services/links';
const actions = {
  incoming: {
    accept: 'Accept',
    decline: 'Decline'
  },
  outgoing: {
    cancel: 'Cancel request'
  },
  friends: {
    remove: 'Remove friend'
  },
  none: {
    send: 'Add friend'
  }
};
export function Friendship({
  person,
  pairs,
  refresh
}) {
  const [busy, set] = useState(false);
  const state = pairs.find(x => x.id === person.id)?.state || 'none';
  async function update(action) {
    if (action === 'remove' && !window.confirm('Remove this friend?')) return;
    set(true);
    try {
      await community(action, {
        id: person.id
      });
      await refresh();
    } catch (e) {
      window.alert(e.message);
    } finally {
      set(false);
    }
  }
  return <div className="social-row">{Object.entries(actions[state]).map(([key, label]) => <button key={key} className="social-pill" disabled={busy} onClick={() => update(key)}>{busy ? '…' : label}</button>)}</div>;
}
export function Discover({
  user,
  open,
  pairs,
  refresh,
  Person
}) {
  const link = origin + '/player/' + user.id;
  const [match, setMatch] = useState(),
    [qr, setQr] = useState(''),
    [error, fail] = useState('');
  async function run(task) {
    fail('');
    try {
      await task();
    } catch (e) {
      if (e.name !== 'AbortError') fail(e.message);
    }
  }
  async function lookup() {
    setMatch(undefined);
    if (!window.confirm('Select one email to check for a discoverable Stacked account. Only that email goes to Stacked.')) return;
    const {
      email
    } = await native.contact();
    if (email) setMatch(await community('contact', {
      email
    }));
  }
  async function scan() {
    const {
      url
    } = await native.scan();
    if (!url) return;
    const result = route(url);
    if (result?.kind !== 'player') throw new Error('Choose a Stacked profile code.');
    open(result.value);
  }
  const row = p => <div className="social-list-row social-row" key={p.id}><Person person={p} open={open} /><Friendship {...{
      person: p,
      pairs,
      refresh
    }} /></div>;
  return <section className="social-card">
  <div className="segments"><button onClick={() => run(() => share('Add me as a friend on Stacked! Check out my profile and send me a friend request:', link))}>Share My Profile</button>
  {ios && <><button onClick={() => run(lookup)}>Find from Contacts</button><button onClick={() => run(scan)}>Scan QR Code</button>
   <button onClick={() => run(async () => setQr(qr ? '' : (await native.qr({
          url: link
        })).image))}>My QR</button></>}</div>
  {qr && <img style={{
      width: '70%',
      margin: '0 15%',
      border: '12px solid white'
    }} alt="My profile QR code" src={qr} />}
  {error && <p role="alert">{error}</p>}
  {match && <><h3>Already on Stacked</h3>{row(match)}</>}
  {match === null && <p>No discoverable match.</p>}<h3>Invite to Stacked</h3><button className="social-pill" onClick={() => run(() => share('Join me on Stacked, the poker session tracker. Add me as a friend to follow my updates and compare our results:', link))}>Review invitation</button>
  {Object.entries({
      incoming: 'Incoming requests',
      friends: 'My friends',
      outgoing: 'Sent requests'
    }).map(([state, label]) => {
      const people = pairs.filter(x => x.state === state);
      return people.length ? <section key={state}><h3>{label}</h3>{people.map(row)}</section> : null;
    })}
 </section>;
}
export function InviteFriend({
  user,
  friend
}) {
  const [groups, set] = useState(null);
  const [message, status] = useState('');
  async function load() {
    if (groups) {
      set(null);
      return;
    }
    const {
      data,
      error
    } = await supabase.from('group_members').select('group_id,role,groups(name,member_invites)').eq('user_id', user.id);
    if (error) {
      status(error.message);
      return;
    }
    set(data.filter(m => m.groups && (m.role !== 'member' || m.groups.member_invites)));
  }
  async function send(m) {
    if (!window.confirm('Send an in-app invitation to ' + friend.username + ' for ' + m.groups.name + '?')) return;
    try {
      await club('invite', {
        group: m.group_id,
        target: friend.id
      });
      status('Invitation sent');
      set(null);
    } catch (e) {
      status(e.message);
    }
  }
  return <div><button className="social-pill" onClick={load}>Invite to Group</button>
  {groups?.map(m => <button className="social-pill" key={m.group_id} onClick={() => send(m)}>{m.groups.name}</button>)}
  {groups?.length === 0 && <p>No groups available to invite from.</p>}
  <p role="status">{message}</p></div>;
}
export function Compare({
  me,
  friend,
  Avatar
}) {
  const [mutual, show] = useState(null);
  useEffect(() => {
    let live = true;
    community('mutual', {
      id: friend.id
    }).then(d => {
      if (live) show(d);
    }).catch(() => {});
    return () => {
      live = false;
    };
  }, [friend.id]);
  const [period, change] = useState('all'),
    [vs, toggle] = useState(false),
    [data, set] = useState(),
    [error, fail] = useState('');
  useEffect(() => {
    let live = true;
    set(undefined);
    fail('');
    community(vs ? 'compare' : 'profile', {
      id: friend.id,
      period
    }).then(d => {
      if (live) set(d);
    }).catch(e => {
      if (live) fail(e.message);
    });
    return () => {
      live = false;
    };
  }, [friend.id, period, vs]);
  const players = vs ? [data?.self, data?.friend] : [data?.friend];
  const labels = [...new Set(players.flatMap(p => Object.keys(p?.trend || {})))].sort();
  const datasets = players.map((p, i) => {
    let sum = 0;
    return {
      label: vs && !i ? 'You' : friend.username,
      borderColor: vs && !i ? '#00f59b' : '#9b7dff',
      data: labels.map(k => sum += Number(p?.trend?.[k] || 0))
    };
  });
  return <section className="social-card">
  <div className="social-row"><h2 className="social-grow">{vs ? 'Head-to-Head' : 'Performance'}</h2><button className="social-pill" onClick={() => toggle(!vs)}>{vs ? 'Close' : 'Compare'}</button></div>
  {mutual && <p className="social-muted">{mutual.friends} mutual friends · {mutual.groups} shared groups</p>}
  {vs && <><div className="segments rivals"><span><Avatar person={me} />{me.username}</span> VS <span><Avatar person={friend} />{friend.username}</span></div><p className="social-muted">Overall results, including games played separately.</p></>}
  <div className="segments">{periods.map(([id, title]) => <button key={id} aria-pressed={period === id} onClick={() => change(id)}>{title}</button>)}</div>
  {error || (data === undefined ? 'Loading…' : !data ? 'Friend statistics must be shared in Privacy. Comparisons require both players.' : players.some(p => !p) ? 'No sessions for this period.' : <>
   {Object.entries({
        total_profit: 'Net profit',
        win_rate: 'Win rate',
        hourly: 'Hourly',
        sessions: 'Sessions'
      }).map(([key, title]) => <div key={key} className="social-list-row social-row comparison-row"><small className="social-grow">{title}</small>{players.map((p, i) => <strong key={i} className={vs && key !== 'sessions' && players.every(x => x[key] != null) && p[key] > players[1 - i][key] ? 'social-positive' : ''}>{key === 'sessions' ? p[key] : formatMetric(p, key)}</strong>)}</div>)}
   <Line data={{
        labels,
        datasets
      }} options={{
        animation: false,
        interaction: {
          mode: 'index',
          intersect: false
        }
      }} />
  </>)}
 </section>;
}
