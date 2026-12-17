import React, { useState } from 'react';
import { filterSessions, performanceTotals } from '../utils/performance';
import { fmt } from '../utils/calc';
import PokerCard from '../components/EntryCard';
import { EmptyState } from './Dashboard';
import './Poker.css';

const results = { '1': 'Wins', '-1': 'Losses', '0': 'Even' };
const sorts = { Newest: 'Newest first', Oldest: 'Oldest first', Profit: 'Highest net' };

export default function Poker({ data, onDelete, onEdit }) {
  const [filters, setFilters] = useState({});
  const [expanded, setExpanded] = useState(false);
  const update = (key, value) => setFilters(prev => ({ ...prev, [key]: value }));
  const field = key => ({
    value: filters[key] || '',
    onChange: e => update(key, e.target.value),
  });
  const invalid = filters.from && filters.to && filters.from > filters.to;
  const sessions = filterSessions(data, filters);
  const { total } = performanceTotals(sessions);
  const venues = [...new Set(data.map(r => r.location).filter(Boolean))].sort((a,b) => a.localeCompare(b));
  const active = [
    ['from', filters.from && 'From ' + filters.from],
    ['to', filters.to && 'Through ' + filters.to],
    ['venue', filters.venue],
    ['mode', filters.mode],
  ].filter(([, value]) => value);
  const narrowed = active.length || filters.result || filters.q;
  const clear = () => setFilters({});

  return (
    <div className="page session-browser">
      <div className="page-header">
        <h2 className="page-title">Sessions</h2>
        {(narrowed || filters.sort) && <button className="session-reset" onClick={clear}>Reset all</button>}
      </div>
      <section aria-label="Session filters">
        <div className="session-search">
          <label>
            <i className="ti ti-search" aria-hidden="true"/>
            <input type="search" aria-label="Search sessions" placeholder="Notes, location or date" {...field('q')}/>
          </label>
          <button aria-expanded={expanded} aria-controls="session-options" onClick={() => setExpanded(!expanded)}>
            <i className="ti ti-adjustments-horizontal" aria-hidden="true"/> Filters {active.length || ''}
          </button>
        </div>
        <div className="segments" role="group" aria-label="Session result">
          {['', '1', '-1', '0'].map(key => (
            <button key={key} aria-pressed={(filters.result || '') === key}
              onClick={() => update('result', key)}>{results[key] || 'All'}</button>
          ))}
        </div>
        <div id="session-options" hidden={!expanded} className="session-options">
          <div className="session-dates">
            <label>From<input type="date" max={filters.to} {...field('from')}/></label>
            <label>Through<input type="date" min={filters.from} {...field('to')}/></label>
          </div>
          {invalid && <p role="alert">Choose an end date on or after the start date.</p>}
          <label>Location
            <select {...field('venue')}>
              <option value="">All locations</option>
              {venues.map(v => <option key={v}>{v}</option>)}
            </select>
          </label>
          <div className="segments" role="group" aria-label="Play type">
            {['', 'Live', 'Online'].map(mode => (
              <button key={mode} aria-pressed={(filters.mode || '') === mode}
                onClick={() => update('mode', mode)}>{mode || 'All types'}</button>
            ))}
          </div>
          <button className="session-apply" disabled={!!invalid} onClick={() => setExpanded(false)}>
            Show {sessions.length} {sessions.length === 1 ? 'session' : 'sessions'}
          </button>
        </div>
        {!expanded && active.length > 0 && <div className="session-tags">
          {active.map(([key, label]) => <button key={key} aria-label={'Remove ' + label} onClick={() => update(key, '')}>
            {label} ×
          </button>)}
        </div>}
      </section>
      <div className="session-summary">
        <div role="status">
          <small>{narrowed ? sessions.length + ' of ' : ''}{data.length} {data.length === 1 ? 'session' : 'sessions'}</small>
          {sessions.length > 0 && <strong className={total < 0 ? 'neg' : 'pos'}>{fmt(total)} net</strong>}
        </div>
        <select aria-label="Sort sessions" {...field('sort')}>
          {Object.entries(sorts).map(([key,title]) => <option key={key} value={key === 'Newest' ? '' : key}>{title}</option>)}
        </select>
      </div>
      {!invalid && !sessions.length && <>
        <EmptyState icon="ti-cards" text={data.length ? 'No matching sessions' : 'No sessions yet — tap + to add one'}/>
        {data.length > 0 && <button className="session-apply" onClick={clear}>Clear filters</button>}
      </>}
      {sessions.map(session => (
        <PokerCard key={session.id} session={session}
          onDelete={id => window.confirm('Delete this session and any linked post?') && onDelete(id)}
          onEdit={onEdit}/>
      ))}
    </div>
  );
}
