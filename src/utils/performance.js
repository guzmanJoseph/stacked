export function performanceTotals(rows) {
  const total = rows.reduce((a, r) => a + Number(r.pnl), 0);
  const hours = rows.reduce((a, r) => a + Number(r.hours || 0), 0);
  const wins = rows.filter(r => Number(r.pnl) > 0).length;
  return {
    total,
    hours,
    hourly: rows.length && rows.every(r => Number(r.hours) > 0) ? total / hours : null,
    winRate: rows.length ? 100 * wins / rows.length : null,
    biggest: rows.reduce((a, r) => Math.max(a, Number(r.pnl)), 0)
  };
}
export function filterSessions(rows, {
  q = '',
  from,
  to,
  venue,
  mode,
  result,
  sort
}) {
  return rows.filter(r => (!q || [r.opp, r.notes, r.location, r.date].join(' ').toLowerCase().includes(q.toLowerCase())) && (!from || r.date >= from) && (!to || r.date <= to) && (!venue || r.location === venue) && (!mode || r.play_mode === mode) && (!result || Math.sign(Number(r.pnl)) === Number(result))).sort((a, b) => sort === 'Profit' ? b.pnl - a.pnl : sort === 'Oldest' ? a.date.localeCompare(b.date) : b.date.localeCompare(a.date));
}
