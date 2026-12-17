import React, { useEffect, useState } from 'react';
import './AddModal.css';
import { today } from '../utils/calc';
import { supabase } from '../supabaseClient';

export default function AddModal({ user, onSubmit, onClose, initialBet }) {
  const [venue,setVenue]=useState(initialBet?.location||'');
  const [mode,setMode]=useState(initialBet?.play_mode||'');
  const [opp, setOpp] = useState(initialBet?.opp || '');
  const [buyin, setBuyin] = useState(initialBet?.buyin || '');
  const [cashout, setCashout] = useState(initialBet?.cashout || '');
  const [hours, setHours] = useState(initialBet?.hours || '');
  const [date, setDate] = useState(initialBet?.date || today());
  const [groupId, setGroupId] = useState(initialBet?.group_id || '');
  const [groups, setGroups] = useState([]);
  const [share, setShare] = useState(false);
  const [shareProfit, setShareProfit] = useState(false);
  const [sessionType, setSessionType] = useState('Poker session');
  const [caption, setCaption] = useState('');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    async function loadGroups() {
      const { data, error } = await supabase
        .from('group_members')
        .select('group_id, groups(id, name)')
        .eq('user_id', user.id);

      if (!error) setGroups(data || []);
    }

    if (user?.id) loadGroups();
  }, [user]);

  const handleSubmit = async () => {
    if (saving || buyin === '' || cashout === '' || !Number.isFinite(Number(buyin)) || !Number.isFinite(Number(cashout))) return;
    setSaving(true);
    try {
      await onSubmit({
      type: 'poker',
      location: venue.trim() || null,
      ...(mode || initialBet?.play_mode ? { play_mode: mode || null } : {}),
      opp: opp.trim() || 'Poker session',
      buyin: Number(buyin),
      cashout: Number(cashout),
      hours: hours ? Number(hours) : null,
      date,
      group_id: groupId || null,
      social: { share: !initialBet && share, share_profit: shareProfit, session_type: sessionType, caption },
      });
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="overlay" onClick={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div className="modal" role="dialog" aria-modal="true" aria-label="Add poker session">
        <div className="modal-handle" />
        <h2 className="modal-title">Add poker session</h2>

        <Field label="Private location"><input className="form-input" maxLength={120} value={venue} onChange={e=>setVenue(e.target.value)}/></Field>
        <Field label="Play"><select className="form-input" value={mode} onChange={e=>setMode(e.target.value)}><option value="">Unspecified</option><option>Live</option><option>Online</option></select></Field>
        <Field label="Notes / opponent">
          <input
            className="form-input"
            type="text"
            placeholder="e.g. Friday night with the guys"
            value={opp}
            onChange={(e) => setOpp(e.target.value)}
          />
        </Field>

        <Field label="Group">
          <select
            className="form-input group-select"
            value={groupId}
            onChange={(e) => setGroupId(e.target.value)}
          >
            <option value="">Personal session</option>
            {groups.map((item) => (
              <option key={item.group_id} value={item.group_id}>
                {item.groups?.name || 'Unnamed group'}
              </option>
            ))}
          </select>
        </Field>

        <div className="row-fields">
          <Field label="Buy-in ($)">
            <input className="form-input" type="number" step="0.01" value={buyin} onChange={(e) => setBuyin(e.target.value)} />
          </Field>

          <Field label="Cash-out ($)">
            <input className="form-input" type="number" step="0.01" value={cashout} onChange={(e) => setCashout(e.target.value)} />
          </Field>
        </div>

        <Field label="Hours played">
          <input className="form-input" type="number" step="0.1" value={hours} onChange={(e) => setHours(e.target.value)} />
        </Field>

        <Field label="Date">
          <input className="form-input" type="date" value={date} onChange={(e) => setDate(e.target.value)} />
        </Field>

        {!initialBet && <div className="form-group">
          <label className="form-label" style={{display:'flex',alignItems:'center',gap:8}}>
            <input type="checkbox" checked={share} onChange={e => setShare(e.target.checked)} /> Share this session on Friends
          </label>
          {share && <>
            <p className="form-label">Your social profile's privacy settings apply. Buy-in, cash-out and private notes are never included. Create a social profile in Friends first.</p>
            <Field label="Public session type"><input className="form-input" maxLength={80} value={sessionType} onChange={e => setSessionType(e.target.value)} /></Field>
            <Field label="Public caption"><textarea className="form-input" maxLength={1000} value={caption} onChange={e => setCaption(e.target.value)} /></Field>
            <label className="form-label" style={{display:'flex',alignItems:'center',gap:8}}><input type="checkbox" checked={shareProfit} onChange={e => setShareProfit(e.target.checked)} /> Include net profit/loss</label>
          </>}
        </div>}
        <button className="submit-btn" disabled={saving} onClick={handleSubmit}>{saving ? 'Saving…' : 'Save session'}</button>
        <button className="cancel-btn" disabled={saving} onClick={onClose}>Cancel</button>
      </div>
    </div>
  );
}

function Field({ label, children }) {
  return (
    <div className="form-group">
      <label className="form-label">{label}</label>
      {children}
    </div>
  );
}