import React, { useEffect, useState, useCallback, useRef } from 'react';
import { uploadAvatar, removeAvatar, validateAvatar } from '../services/avatar';
import { socialRead, socialWrite } from '../services/social';
import { fmt } from '../utils/calc';
import './Dashboard.css';
import './Friends.css';

const nameOf = p => p?.username || p?.display_name || 'Player';
const icon = (name) => <i className={'ti ti-' + name} aria-hidden="true" />;
const dateText = value => value ? new Date(value).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }) : '';
const events = { follow: 'followed you', request: 'requested to follow you', accepted: 'accepted your follow request', like: 'liked your session', comment: 'commented on your session' };

function Avatar({ person, large = false }) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [person?.avatar_url]);
  return <span className={'social-avatar' + (large ? ' large' : '')}>
    {person?.avatar_url && !failed ? <img src={person.avatar_url} alt="" referrerPolicy="no-referrer" onError={() => setFailed(true)} /> : nameOf(person).slice(0, 1).toUpperCase()}
  </span>;
}
function Money({ value }) {
  return value == null ? <span className="social-muted">Private</span> :
    <strong className={Number(value) < 0 ? 'social-negative' : 'social-positive'}>{fmt(value)}</strong>;
}
function PersonLink({ person, open }) {
  return <button type="button" className="social-person-link" onClick={() => open(person.id)}>
    <Avatar person={person} /><span><strong>{nameOf(person)}</strong>{person.display_name && person.display_name !== person.username && <small>{person.display_name}</small>}</span>
  </button>;
}
function FollowButton({ person, mutate, busy }) {
  const relationship = person.relationship;
  return <button type="button" className={'social-pill ' + (relationship === 'none' ? 'primary' : '')} disabled={busy} onClick={() => mutate(relationship === 'none' ? 'follow' : 'unfollow', { user_id: person.id })}>
    {relationship === 'accepted' ? 'Following' : relationship === 'pending' ? 'Requested' : 'Follow'}
  </button>;
}
function Post({ post, me, open, mutate, busy }) {
  const [expanded, setExpanded] = useState(false);
  const [comments, setComments] = useState([]);
  const [comment, setComment] = useState('');
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  const mine = post.author?.id === me;
  const refresh = useCallback(async () => {
    setLoading(true); setError('');
    try { setComments(await socialRead('comments', { post_id: post.id })); }
    catch (e) { setError(e.message); }
    finally { setLoading(false); }
  }, [post.id]);
  useEffect(() => { if (expanded) refresh(); }, [expanded, refresh, post.comments]);
  const send = async e => {
    e.preventDefault();
    if (!comment.trim()) return;
    if (await mutate('comment', { post_id: post.id, body: comment.trim() })) { setComment(''); refresh(); }
  };
  return <article className="social-card social-post">
    <header className="social-row">
      {post.author && <PersonLink person={post.author} open={open} />}
      <small className="social-muted">{dateText(post.created_at)}</small>
      <details className="social-menu"><summary aria-label="Post options">•••</summary><div>
        {mine ? <button type="button" disabled={busy} onClick={() => { if (window.confirm('Remove this shared post? Your session stays private in your tracker.')) mutate('delete', { post_id: post.id }); }}>Delete shared post</button> : <>
          <button type="button" disabled={busy} onClick={() => mutate('hide', { post_id: post.id })}>Hide post</button>
          <button type="button" disabled={busy} onClick={() => { const reason = window.prompt('Why are you reporting this post?'); if (reason?.trim()) mutate('report', { post_id: post.id, reason: reason.trim() }, 'Report submitted.'); }}>Report post</button>
        </>}
      </div></details>
    </header>
    <div className="social-session">
      <div className="social-grow"><strong>{post.session_type}</strong><small>{post.date || 'Session'} · {Number(post.hours || 0).toFixed(1)} hrs</small></div>{post.pnl != null && <Money value={post.pnl} />}
    </div>
    {post.caption && <p className="social-caption">{post.caption}</p>}
    <div className="social-actions">
      <button type="button" disabled={busy} aria-pressed={post.liked} className={post.liked ? 'social-positive' : ''} onClick={() => mutate(post.liked ? 'unlike' : 'like', { post_id: post.id })}>{icon(post.liked ? 'heart-filled' : 'heart')} {post.likes}</button>
      <button type="button" aria-expanded={expanded} onClick={() => setExpanded(v => !v)}>{icon('message-circle')} {post.comments}</button>
    </div>
    {expanded && <div className="social-comments">
      {loading && <small role="status">Loading comments…</small>}
      {error && <p role="alert" className="social-negative">{error}</p>}
      {comments.map(c => <div key={c.id} className="social-comment">
        {c.author && <button type="button" onClick={() => open(c.author.id)}><strong>{nameOf(c.author)}</strong></button>} <span>{c.body}</span>
        {(mine || c.author?.id === me) && <button className="social-muted" type="button" disabled={busy} aria-label="Delete comment" onClick={async () => { if (await mutate('delete_comment', { post_id: post.id, comment_id: c.id })) refresh(); }}>{icon('trash')}</button>}
      </div>)}
      <form className="social-row" onSubmit={send}><input className="form-input social-grow" aria-label="Write a comment" maxLength={1000} value={comment} onChange={e => setComment(e.target.value)} placeholder="Write a comment…" /><button type="submit" className="social-pill primary" disabled={busy || !comment.trim()}>Post</button></form>
    </div>}
  </article>;
}
function ProfileEditor({ me, user, mutate, busy, cancel }) {
  const [username, setUsername] = useState(me.profile?.username || me.username || '');
  const [display, setDisplay] = useState(me.profile?.display_name || '');
  const [bio, setBio] = useState(me.settings?.bio || '');
  const [avatar, setAvatar] = useState(me.settings?.avatar_url || '');
  const [file, setFile] = useState(null);
  const [preview, setPreview] = useState('');
  const [photoError, setPhotoError] = useState('');
  const [saving, setSaving] = useState(false);
  const [isPrivate, setPrivate] = useState(me.settings?.is_private ?? true);
  const [stats, setStats] = useState(me.settings?.share_stats ?? false);
  const picker = useRef(null);
  const uploaded = useRef(null);
  useEffect(() => {
    if (!file) { setPreview(''); return; }
    const url = URL.createObjectURL(file);
    setPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [file]);
  const choose = e => {
    const chosen = e.target.files?.[0];
    e.target.value = '';
    if (!chosen) return;
    try {
      validateAvatar(chosen);
      setFile(chosen);
      setPhotoError('');
      uploaded.current = null;
    } catch (err) { setPhotoError(err.message); }
  };
  const save = async e => {
    e.preventDefault();
    if (busy || saving) return;
    setSaving(true); setPhotoError('');
    try {
      let url = avatar;
      if (file) {
        if (!uploaded.current) uploaded.current = await uploadAvatar(user.id, file);
        url = uploaded.current;
      }
      if (await mutate('settings', { username, display_name: display, bio, avatar_url: url, is_private: isPrivate, share_stats: stats }, 'Profile saved.')) {
        const previous = me.settings?.avatar_url;
        if (previous && previous !== url) {
          try { await removeAvatar(user.id, previous); } catch (err) { console.warn('Old profile photo cleanup failed:', err); }
        }
        cancel();
      }
    } catch (err) { setPhotoError(err.message); }
    finally { setSaving(false); }
  };
  return <form className="social-form social-profile-editor" onSubmit={save}>
    <div className="social-editor-heading"><h2>{me.profile ? 'Edit profile' : 'Make it yours'}</h2><p className="social-muted">{me.profile ? 'Update your public profile.' : 'Set up your profile to connect with friends.'}</p></div>
    <div className="social-photo-picker">
      <button type="button" className="social-photo-button" disabled={saving || busy} aria-label="Choose profile photo" onClick={() => picker.current?.click()}>
        <Avatar person={{ username, avatar_url: preview || avatar }} large />
        <span className="social-camera">{icon('camera')}</span>
      </button>
      <input ref={picker} type="file" accept="image/jpeg,image/png,image/webp" hidden onChange={choose} />
      <button type="button" className="social-text-button" disabled={saving || busy} onClick={() => picker.current?.click()}>{preview || avatar ? 'Change photo' : 'Add profile photo'}</button>
      {(file || avatar) && <button type="button" className="social-muted" disabled={saving || busy} onClick={() => { setFile(null); setAvatar(''); uploaded.current = null; setPhotoError(''); }}>Remove photo</button>}
      <small>Profile photos are public, even for private accounts.</small>
      {photoError && <p role="alert" className="social-negative">{photoError}</p>}
    </div>
    <label>Username<input className="form-input" required minLength={3} maxLength={24} autoComplete="username" value={username} onChange={e => setUsername(e.target.value)} placeholder="Your username" /></label>
    <label>Name <small>Optional</small><input className="form-input" maxLength={80} value={display} onChange={e => setDisplay(e.target.value)} placeholder="Display name" /></label>
    <label>Bio <small>Optional</small><textarea className="form-input" maxLength={300} value={bio} onChange={e => setBio(e.target.value)} placeholder="A little about you…" /></label>
    <details className="social-privacy">
      <summary>{icon('lock')} Privacy settings <span className="social-muted">{isPrivate ? 'Private' : 'Public'}</span>{icon('chevron-down')}</summary>
      <div className="social-privacy-body">
        <label className="social-check"><input type="checkbox" checked={isPrivate} onChange={e => setPrivate(e.target.checked)} /><span>Private account<small>Only approved followers see your shared posts.</small></span></label>
        <label className="social-check"><input type="checkbox" checked={stats} onChange={e => setStats(e.target.checked)} /><span>Share results and rankings<small>Only explicitly shared financial results are included.</small></span></label>
      </div>
    </details>
    <button className="social-pill primary social-save" type="submit" disabled={busy || saving}>{saving ? 'Saving…' : me.profile ? 'Save changes' : 'Create profile'}</button>
    {me.profile && <button className="social-text-button" type="button" disabled={saving || busy} onClick={cancel}>Cancel</button>}
  </form>;
}
function ShareExisting({ sessions, mutate, busy, cancel }) {
  const [id, setId] = useState('');
  const [type, setType] = useState('Poker session');
  const [caption, setCaption] = useState('');
  const [profit, setProfit] = useState(false);
  return <form className="social-card social-form" onSubmit={async e => {
    e.preventDefault();
    if (id && await mutate('publish', { session_id: id, session_type: type, caption, share_profit: profit }, 'Session shared.')) cancel();
  }}>
    <h2>Share a session</h2><p className="social-muted">Only the session date, duration, chosen caption and optional result will be visible. Sharing again updates an existing post.</p>
    <label>Session<select className="form-input" required value={id} onChange={e => setId(e.target.value)}><option value="">Choose a session</option>{sessions.map(s => <option key={s.id} value={String(s.id)}>{s.date} · {s.opp || 'Poker session'} · {fmt(s.pnl)}</option>)}</select></label>
    <label>Session type<input className="form-input" maxLength={80} value={type} onChange={e => setType(e.target.value)} /></label>
    <label>Caption<textarea className="form-input" maxLength={1000} value={caption} onChange={e => setCaption(e.target.value)} /></label>
    <label className="social-check"><input type="checkbox" checked={profit} onChange={e => setProfit(e.target.checked)} /> Include net profit/loss</label>
    <button className="social-pill primary" disabled={busy || !id} type="submit">Share session</button><button className="social-pill" type="button" onClick={cancel}>Cancel</button>
  </form>;
}
function Performance({ stats }) {
  if (!stats) return <p className="social-private-note">{icon('lock')} Performance stats are private</p>;
  let total = 0;
  const values = [0, ...(stats.history || []).map(s => { total += Number(s.pnl || 0); return total; })];
  const min = values.reduce((a,b) => Math.min(a,b),0), max = values.reduce((a,b) => Math.max(a,b),0);
  const points = values.map((v, i) => (8 + i * 284 / Math.max(1, values.length - 1)) + ',' + (112 - (v - min) * 100 / (max - min || 1))).join(' ');
  return <section className="social-card">
    <div className="social-stat-grid">
      <div><small>Shared profit</small><Money value={stats.profit} /></div>
      <div><small>Hourly rate</small><Money value={Number(stats.hours) > 0 ? Number(stats.profit) / Number(stats.hours) : null} /></div>
      <div><small>Win rate</small><strong>{stats.win_rate}%</strong></div>
      <div><small>Sessions</small><strong>{stats.sessions}</strong></div>
    </div>
    <h3>Shared performance</h3>
    <svg className="social-chart" viewBox="0 0 300 120" role="img" aria-label={'Cumulative shared session profit: ' + fmt(stats.profit)}>
      <path d="M8 12H292 M8 62H292 M8 112H292" stroke="var(--border)" fill="none"/>
      <polyline points={points} stroke="var(--green)" strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" fill="none"/>
    </svg>
    <div className="social-row social-muted"><small>{stats.history?.[0]?.date || 'No shared results'}</small><small>{stats.history?.[stats.history.length - 1]?.date || ''}</small></div>
  </section>;
}

export default function Friends({ user, sessions = [], initialProfile }) {
  const [view, setView] = useState(initialProfile ? 'profile' : 'feed');
  const [target, setTarget] = useState(initialProfile || user.id);
  const [listTarget, setListTarget] = useState(user.id);
  const [me, setMe] = useState(null);
  const [payload, setPayload] = useState(null);
  const [loadedKey, setLoadedKey] = useState(null);
  const [query, setQuery] = useState('');
  const [revision, setRevision] = useState(0);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');
  const [offset, setOffset] = useState(0);
  const [more, setMore] = useState(false);
  const [following, setFollowing] = useState([]);
  const [requests, setRequests] = useState([]);
  const [editor, setEditor] = useState(null);
  const requestKey = JSON.stringify([user.id,view,target,listTarget,query,offset]);
  const open = id => { setTarget(id); setOffset(0); setEditor(null); setView('profile'); };
  const switchView = (v, id = user.id) => { setOffset(0); setEditor(null); setListTarget(id); setView(v); };
  useEffect(() => {
    let active = true;
    setLoading(true); setError('');
    const timer = setTimeout(async () => {
      try {
        const current = await socialRead('me');
        if (!active) return;
        setMe(current);
        if (!current.profile) { setPayload(null); setLoadedKey(requestKey); return; }
        const args = view === 'search' ? { query } : view === 'profile' ? { user_id: target, offset } : view === 'feed' ? { offset } : { user_id: listTarget };
        const [result, followed, pending] = await Promise.all([socialRead(view, args), view === 'feed' ? socialRead('following') : Promise.resolve([]), view === 'notifications' ? socialRead('requests') : Promise.resolve([])]);
        if (!active) return;
        setPayload(result); setLoadedKey(requestKey); setFollowing(followed); setRequests(pending);
        setMore((view === 'profile' ? result?.posts?.length : result?.length) === 50);
      } catch (e) { if (active) { setError(e.message); setPayload(null); setLoadedKey(requestKey); } }
      finally { if (active) setLoading(false); }
    }, view === 'search' ? 220 : 0);
    return () => { active = false; clearTimeout(timer); };
  }, [view, target, listTarget, query, revision, offset, requestKey]);
  const mutate = async (action, args = {}, success = '') => {
    if (busy) return false;
    setBusy(true); setError(''); setMessage('');
    try { await socialWrite(action, args); setRevision(v => v + 1); setMessage(success); return true; }
    catch (e) { setError(e.message); return false; }
    finally { setBusy(false); }
  };
  const renderPost = post => <Post key={post.id} post={post} me={user.id} open={open} mutate={mutate} busy={busy} />;
  const pager = (offset > 0 || more) && <div className="social-row">{offset > 0 && <button type="button" className="social-pill" onClick={() => setOffset(v => Math.max(0, v - 50))}>Previous</button>}{more && <button type="button" className="social-pill" onClick={() => setOffset(v => v + 50)}>Next</button>}</div>;
  const invite = async () => { const url = 'https://stacked-poker.vercel.app'; try { if (navigator.share) await navigator.share({ title: 'Stacked', url }); else { await navigator.clipboard.writeText(url); setMessage('Invite link copied.'); } } catch(e) { if (e.name !== 'AbortError') setError('Could not share the link. Visit ' + url); } };
  return <div className="page social-page">
    <header className="social-header">
      <div className="social-heading">
        {view !== 'feed' && <button type="button" className="social-icon social-back-icon" aria-label="Back to feed" onClick={() => switchView('feed')}>{icon('arrow-left')}</button>}
        <h1 className="page-title">{editor === 'profile' ? 'Edit profile' : editor === 'share' ? 'New post' : view === 'profile' ? (target === user.id ? 'My profile' : 'Profile') : view === 'search' ? 'Find friends' : view === 'notifications' ? 'Activity' : view === 'following' ? 'Following' : view === 'followers' ? 'Followers' : view === 'blocked' ? 'Blocked accounts' : 'Friends'}</h1>
      </div>
      {me?.profile && !editor && <div className="social-header-actions">
        {view !== 'search' && <button type="button" className="social-icon" aria-label="Find friends" onClick={() => switchView('search')}>{icon('search')}</button>}
        {view !== 'notifications' && <button type="button" className="social-icon" aria-label={'Notifications, ' + (me?.unread || 0) + ' unread'} onClick={() => switchView('notifications')}>{icon('bell')}{me?.unread > 0 && <span className="social-dot" />}</button>}
        {!(view === 'profile' && target === user.id) && <button type="button" className="social-icon social-my-avatar" aria-label="My profile" onClick={() => open(user.id)}><Avatar person={me.profile}/></button>}
      </div>}
    </header>
    {error && <div role="alert" className="social-card social-negative">{error} <button type="button" className="social-pill" onClick={() => setRevision(v => v + 1)}>Retry</button></div>}
    {message && <p role="status" className="social-positive">{message}</p>}
    {view === 'search' && me?.profile && <input className="form-input" aria-label="Search by username or display name" placeholder="Search by username or name" value={query} onChange={e => setQuery(e.target.value)} />}
    {((loadedKey !== requestKey) || (loading && !me)) && !editor && !error ? <div role="status" aria-label="Loading social data" className="social-skeletons"><div/><div/><div/></div> :
      me && (!me.profile || editor === 'profile') ? <ProfileEditor key={me.profile?.id || 'new'} me={me} user={user} mutate={mutate} busy={busy} cancel={() => setEditor(null)} /> :
      editor === 'share' ? <ShareExisting sessions={sessions} mutate={mutate} busy={busy} cancel={() => setEditor(null)} /> :
      me?.profile && <>
      {view === 'feed' && <>
        {following.length > 0 && <div className="social-stories" aria-label="People you follow">{following.map(p => <button type="button" key={p.id} onClick={() => open(p.id)}><Avatar person={p}/><small>{nameOf(p)}</small></button>)}</div>}
        <button className="social-compose" type="button" onClick={() => setEditor('share')}><Avatar person={me.profile}/><span>Share a session…</span>{icon('plus')}</button>
        {Array.isArray(payload) && payload.length ? <div className="social-feed">{payload.map(renderPost)}</div> : <div className="social-empty"><span className="social-empty-icon">{icon('users')}</span><h2>Your feed starts here</h2><p>Follow friends to see the sessions they share.</p><button className="social-pill primary" type="button" onClick={() => switchView('search')}>Find friends</button></div>}{pager}
      </>}
      {view === 'search' && <>
        <button className="social-card social-invite" type="button" onClick={invite}>{icon('users-plus')} Invite friends {icon('chevron-right')}</button>
        <h2>{query ? 'Search results' : 'Discover players'}</h2>
        {(Array.isArray(payload) ? payload : []).map(p => <div className="social-list-row social-row" key={p.id}><PersonLink person={p} open={open}/><FollowButton person={p} mutate={mutate} busy={busy}/></div>)}
        {Array.isArray(payload) && !payload.length && <p className="social-muted">No matching social profiles.</p>}
      </>}
      {(view === 'following' || view === 'followers') && <>
        <h2>{listTarget === user.id ? 'Your ' : 'Player '}{view}</h2>
        {(Array.isArray(payload) ? payload : []).map(p => <div className="social-list-row social-row" key={p.id}><PersonLink person={p} open={open}/>{p.id !== user.id && <FollowButton person={p} mutate={mutate} busy={busy}/>}
          {view === 'followers' && listTarget === user.id && <button className="social-pill" type="button" disabled={busy} onClick={() => mutate('remove_follower', { user_id: p.id })}>Remove</button>}</div>)}
        {Array.isArray(payload) && !payload.length && <p className="social-muted">No players to show.</p>}
      </>}
      {view === 'profile' && payload && (payload.profile ? <>
        <section className="social-card social-profile">
          <div className="social-row"><Avatar person={payload.profile} large/><div className="social-grow"><h2>{nameOf(payload.profile)}</h2>{payload.profile.display_name !== payload.profile.username && <p className="social-muted">{payload.profile.display_name}</p>}<div className="social-row social-counts"><button type="button" disabled={!payload.can_view} onClick={() => switchView('followers', target)}><strong>{payload.profile.followers ?? '—'}</strong><small>Followers</small></button><button type="button" disabled={!payload.can_view} onClick={() => switchView('following', target)}><strong>{payload.profile.following ?? '—'}</strong><small>Following</small></button></div></div></div>
          {payload.profile.bio && <p className="social-caption">{payload.profile.bio}</p>}
          <div className="social-profile-actions">{target === user.id ? <button type="button" className="social-pill" onClick={() => setEditor('profile')}>Edit profile</button> : <FollowButton person={payload.profile} mutate={mutate} busy={busy}/>}
          <details className="social-menu"><summary aria-label="Profile options">•••</summary><div>{target === user.id ? <button type="button" onClick={() => switchView('blocked')}>Blocked accounts</button> : <button type="button" disabled={busy} onClick={async () => { if (window.confirm('Block this player?') && await mutate('block', { user_id: target })) switchView('feed'); }}>Block player</button>}</div></details></div>
        </section>
        {payload.can_view ? <><Performance stats={payload.stats}/><div className="social-row"><h2 className="social-grow">Shared sessions</h2>{target === user.id && <button type="button" className="social-pill" onClick={() => setEditor('share')}>Share</button>}</div>{payload.posts.map(renderPost)}{!payload.posts.length && <p className="social-muted">No shared sessions yet.</p>}{pager}</> : <p className="social-card">This account is private. Follow to request access.</p>}
      </> : <p className="social-card">This profile is unavailable.</p>)}
      {view === 'notifications' && <>
        <div className="social-row"><h2 className="social-grow">Activity</h2><button className="social-pill" type="button" disabled={busy} onClick={() => mutate('read_notifications')}>Mark all read</button></div>
        {requests.length > 0 && <h3>Follow requests</h3>}
        {requests.map(p => <div className="social-list-row social-row" key={p.id}><PersonLink person={p} open={open}/><button type="button" className="social-pill primary" disabled={busy} onClick={() => mutate('accept', { user_id: p.id })}>Accept</button><button type="button" className="social-pill" disabled={busy} onClick={() => mutate('decline', { user_id: p.id })}>Decline</button></div>)}
        {(Array.isArray(payload) ? payload : []).map(n => <div className={'social-list-row social-row' + (!n.read_at ? ' unread' : '')} key={n.id}>{n.actor && <PersonLink person={n.actor} open={open}/>}<span className="social-grow">{events[n.kind]}<small className="social-muted social-block">{dateText(n.created_at)}</small></span></div>)}
        {!requests.length && Array.isArray(payload) && !payload.length && <p className="social-muted">No new activity.</p>}
      </>}
      {view === 'blocked' && <><h2>Blocked players</h2>{(Array.isArray(payload) ? payload : []).map(p => <div className="social-list-row social-row" key={p.id}><strong className="social-grow">{nameOf(p)}</strong><button type="button" className="social-pill" disabled={busy} onClick={() => mutate('unblock', { user_id: p.id })}>Unblock</button></div>)}{!payload?.length && <p className="social-muted">No blocked players.</p>}</>}
    </>}
  </div>;
}
