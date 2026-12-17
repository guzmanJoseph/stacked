import { ios, native } from '../services/links';
import React, { useEffect, useState } from 'react';
import { privacy, categories, device } from '../services/social';
export const disclosure = 'Rankings show your username, photo, net results, win rate, hourly earnings, session count and hours across all logged sessions to signed-in players, including friends. Group members also see group totals. Posts stay separate. With a single session, totals can reveal that result. Turn rankings off in Settings → Privacy.';
export default function PrivacyControls() {
  const [push, pushed] = useState(!!localStorage.getItem('stacked.device'));
  async function notifications() {
    saving(true);
    fail('');
    try {
      const token = push ? localStorage.getItem('stacked.device') : (await native.notifications()).token;
      await device(token, !push);
      if (push) localStorage.removeItem('stacked.device');else localStorage.setItem('stacked.device', token);
      pushed(!push);
    } catch (e) {
      fail(e.message);
    } finally {
      saving(false);
    }
  }
  const [muted, mute] = useState(null);
  useEffect(() => {
    categories().then(mute).catch(e => fail(e.message));
  }, []);
  const [prefs, set] = useState(null),
    [busy, saving] = useState(false),
    [error, fail] = useState('');
  useEffect(() => {
    privacy().then(set).catch(e => fail(e.message));
  }, []);
  async function change(key) {
    saving(true);
    fail('');
    try {
      set(await privacy({
        [key]: !prefs[key]
      }));
    } catch (e) {
      fail(e.message);
    } finally {
      saving(false);
    }
  }
  return <section className="social-card settings-privacy">
  <div className="settings-privacy-heading"><span className="settings-privacy-icon"><i className="ti ti-shield-lock" aria-hidden="true" /></span><div><h2>Privacy</h2><p>Your profile and performance visibility</p></div></div>
  <p className="settings-privacy-disclosure">{disclosure}</p>
  {prefs?.restricted && <p className="settings-privacy-note">Your previous private ranking preference limits visibility to friends and groups.</p>}
  {prefs && Object.entries({
      enabled: 'Show me on leaderboards',
      stats: 'Share all-session statistics and trend with friends',
      contacts: 'Let contacts find me by verified email'
    }).map(([key, label]) => <label className="social-check" key={key}><input type="checkbox" checked={!!prefs[key]} disabled={busy} onChange={() => change(key)} />{label}</label>)}
  <details><summary>Notification preferences</summary>
  {ios && process.env.REACT_APP_SANDBOX_PUSH === 'enabled' && <button className="social-pill" disabled={busy} onClick={notifications}>{push ? 'Disable' : 'Enable'} sandbox push</button>}
  {muted && ['Friends', 'Feed', 'Groups', 'Chat', 'Events', 'Achievements'].map(label => <label className="social-check" key={label}><input type="checkbox" checked={!muted.includes(label)} disabled={busy} onChange={async () => {
          saving(true);
          try {
            mute(await categories(muted.includes(label) ? muted.filter(x => x !== label) : [...muted, label]));
          } catch (e) {
            fail(e.message);
          } finally {
            saving(false);
          }
        }} />{label}</label>)}</details>
  {error && <p role="alert">{error}</p>}
 </section>;
}
