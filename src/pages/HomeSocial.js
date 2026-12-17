import React, { useState, useEffect } from 'react';
import { community, inbox, club } from '../services/social';
import { supabase } from '../supabaseClient';
export default function HomeSocial({
  user
}) {
  const storageKey = 'stacked.home.' + user.id;
  const [hidden, configure] = useState(() => JSON.parse(localStorage.getItem(storageKey) || '[]'));
  const [content, set] = useState({});
  useEffect(() => {
    let live = true;
    async function load() {
      const [awards, activity, memberships] = await Promise.all([hidden.includes('Achievements') ? [] : community('badges', {
        id: user.id
      }), hidden.includes('Friend activity') ? [] : inbox(), hidden.includes('Poker nights') ? {
        data: []
      } : supabase.from('group_members').select('group_id').eq('user_id', user.id)]);
      const nights = await Promise.all((memberships.data || []).map(m => club('events', {
        group: m.group_id
      })));
      if (live) set({
        'Achievements': awards.slice(0, 3).map(b => '★ ' + b),
        'Friend activity': activity.filter(n => n.actor && ['comment', 'like', 'connected'].includes(n.kind)).slice(0, 3).map(n => (n.actor.username || 'Player') + ' ' + {
          like: 'liked your post',
          connected: 'accepted your request',
          comment: 'commented on your post'
        }[n.kind]),
        'Poker nights': nights.flat().sort((a, b) => a.starts.localeCompare(b.starts)).slice(0, 2).map(e => e.title + ' · ' + new Date(e.starts).toLocaleString())
      });
    }
    load().catch(() => {
      if (live) set({});
    });
    return () => {
      live = false;
    };
  }, [hidden, user.id]);
  return <>
  <div className="home-social-stack">
  {Object.entries(content).map(([title, lines]) => !hidden.includes(title) && lines.length > 0 && <section key={title} className="home-social-card">
   <div className="home-social-heading"><span className="home-social-icon" aria-hidden="true">{{'Achievements':'✦','Friend activity':'↗','Poker nights':'♧'}[title]}</span><h3>{title}</h3></div>
   {lines.map((text, i) => <div className="home-social-item" key={i}><span className="home-social-dot" aria-hidden="true" />{text}</div>)}
  </section>)}
  </div>
  <details className="home-customize"><summary><strong>Customize Home</strong><span className="home-customize-caption">Choose what appears</span></summary>
   <div className="home-customize-options">
   {['Achievements', 'Friend activity', 'Poker nights'].map(title => <label className="social-check" key={title}><input type="checkbox" checked={!hidden.includes(title)} onChange={() => {
          const next = hidden.includes(title) ? hidden.filter(t => t !== title) : [...hidden, title];
          configure(next);
          localStorage.setItem(storageKey, JSON.stringify(next));
        }} /><span>{title}</span></label>)}
   </div>
  </details>
 </>;
}
