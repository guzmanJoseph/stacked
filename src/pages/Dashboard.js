import HomeSocial from './HomeSocial';
import React, { useMemo, useState } from 'react';
import { Line } from 'react-chartjs-2';
import {
  Chart as ChartJS,
  CategoryScale,
  LinearScale,
  PointElement,
  LineElement,
  Tooltip,
  Filler,
} from 'chart.js';

import './Dashboard.css';
import {performanceTotals} from '../utils/performance';
import { fmt,fmtPlain,today as easternDay } from '../utils/calc';
import PokerCard from '../components/EntryCard';

ChartJS.register(
  CategoryScale,
  LinearScale,
  PointElement,
  LineElement,
  Tooltip,
  Filler
);

export default function Dashboard({ data,user }) {
  const [timeRange, setTimeRange] = useState('ALL');

  const cutoff = easternDay();
  const history = useMemo(() => (data.poker || []).filter(p => p.date && p.date <= cutoff), [data.poker, cutoff]);
  const currentMonth = cutoff.slice(0, 7);
  const poker = useMemo(() => {
    if (timeRange === 'ALL') return history;
    const end = new Date(cutoff + 'T00:00:00Z');
    const start = new Date(Date.UTC(end.getUTCFullYear(), end.getUTCMonth() - parseInt(timeRange, 10), 1));
    const last = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() + 1, 0)).getUTCDate();
    start.setUTCDate(Math.min(end.getUTCDate(), last));
    const since = start.toISOString().slice(0, 10);
    return history.filter(row => row.date >= since);
  }, [history, timeRange, cutoff]);

  const { total: totalPnl, hours: totalHours, winRate, hourly: hourlyRate } = performanceTotals(poker);
  const missingHours = poker.filter(row => !(Number(row.hours) > 0)).length;
  const period = timeRange === 'ALL' ? 'All time' : timeRange === '1M' ? 'Past month' : 'Past ' + parseInt(timeRange, 10) + ' months';

  const monthPnl = history
    .filter((p) => p.date?.startsWith(currentMonth))
    .reduce((sum, p) => sum + Number(p.pnl || 0), 0);

  const totalBuyins = poker.reduce(
    (sum, p) => sum + Number(p.buyin || 0),
    0
  );

  const roi = totalBuyins
    ? ((totalPnl / totalBuyins) * 100).toFixed(1)
    : '0.0';

  const avgSession = poker.length
    ? totalPnl / poker.length
    : 0;

  // -----------------------
  // BIGGEST WIN / LOSS
  // -----------------------

  const biggestWin = [...poker]
    .filter((p) => Number(p.pnl || 0) > 0)
    .sort(
      (a, b) =>
        Number(b.pnl || 0) - Number(a.pnl || 0)
    )[0];

  const biggestLoss = [...poker]
    .filter((p) => Number(p.pnl || 0) < 0)
    .sort(
      (a, b) =>
        Number(a.pnl || 0) - Number(b.pnl || 0)
    )[0];

  // -----------------------
  // PROFIT PROGRESS GRAPH
  // -----------------------

  const progressData = useMemo(() => {
    // Sort oldest -> newest
    const sorted = [...poker].sort(
      (a, b) =>
        new Date(a.date) - new Date(b.date)
    );

    let runningTotal = 0;

    const points = sorted.map((session) => {
      runningTotal += Number(session.pnl || 0);

      return {
        date: session.date,
        value: Math.round(runningTotal * 100) / 100,
      };
    });

    return points;
  }, [poker]);

  const chartLabels = [
    'Start',
    ...progressData.map((point) => {
      const date = new Date(
        `${point.date}T00:00:00`
      );

      return date.toLocaleDateString('en-US', {
        month: 'short',
        day: 'numeric',
      });
    }),
  ];

  const chartValues = [
    0,
    ...progressData.map((point) => point.value),
  ];

  const lineColor = '#00f59b';
  const fillColor = ({ chart }) => {
    if (!chart.chartArea) return 'transparent';
    const { top, bottom } = chart.chartArea;
    const gradient = chart.ctx.createLinearGradient(0, top, 0, bottom);
    gradient.addColorStop(0, 'rgba(0,245,155,.21)');
    gradient.addColorStop(1, 'rgba(0,245,155,.015)');
    return gradient;
  };

  const chartData = {
    labels: chartLabels,
    datasets: [
      {
        data: chartValues,
        borderColor: lineColor,
        backgroundColor: fillColor,
        fill: true,

        borderWidth: 2.25,
        cubicInterpolationMode: 'monotone',

        pointRadius: ctx => ctx.dataIndex === chartValues.length - 1 ? 3.5 : 0,
        pointHitRadius: 12,
        pointHoverRadius: 6,

        pointBackgroundColor: lineColor,
        pointBorderColor: lineColor,
      },
    ],
  };

  const chartOptions = {
    animation:window.matchMedia?.('(prefers-reduced-motion: reduce)').matches?false:{duration:280},
    responsive: true,
    maintainAspectRatio: false,

    interaction: {
      intersect: false,
      mode: 'index',
    },

    plugins: {
      legend: {
        display: false,
      },

      tooltip: {
        displayColors: false,

        callbacks: {
          title: (items) => {
            if (items[0]?.dataIndex === 0) {
              return 'Starting Point';
            }

            const point =
              progressData[items[0].dataIndex - 1];

            if (!point) return '';

            const date = new Date(
              `${point.date}T00:00:00`
            );

            return date.toLocaleDateString('en-US', {
              month: 'short',
              day: 'numeric',
              year: 'numeric',
            });
          },

          label: (ctx) => {
            const value = Number(ctx.raw);

            return `Total P&L: ${
              value >= 0 ? '+' : '-'
            }$${Math.abs(value).toFixed(2)}`;
          },
        },
      },
    },

    scales: {
      x: {
        grid: {
          display: false,
        },

        border: {
          display: false,
        },

        ticks: {
          color: '#9296a8',
          font: {
            size: 10,
          },

          maxTicksLimit: 4,
          maxRotation: 0,
        },
      },

      y: {
        beginAtZero:true,
        grid: {
          color: context=>context.tick.value===0?'rgba(255,255,255,.45)':'rgba(148, 163, 184, 0.08)',
        },

        border: {
          display: false,
        },

        ticks: {
          color: '#9296a8',
          maxTicksLimit: 5,
          font: {
            size: 10,
          },

          callback: (value) => {
            const number = Number(value);

            return `${
              number < 0 ? '-' : ''
            }$${Math.abs(number)}`;
          },
        },
      },
    },
  };

  // -----------------------
  // RECENT SESSIONS
  // -----------------------

  const recent = [...poker]
    .sort((a, b) =>
      (b.date || '').localeCompare(a.date || '')
    )
    .slice(0, 5);

  return (
    <div className="dashboard">
      <section className="performance-panel" aria-label="Poker performance">
        <div className="performance-heading">
          <div aria-live="polite">
            <h1>Net profit · {period}</h1>
            <strong className={totalPnl < 0 ? 'neg' : totalPnl > 0 ? 'pos' : ''}>
              {poker.length ? fmt(totalPnl) : '—'}
            </strong>
          </div>
          <div className="month-result">
            <span>This month</span>
            <b className={monthPnl < 0 ? 'neg' : monthPnl > 0 ? 'pos' : ''}>{fmt(monthPnl)}</b>
          </div>
        </div>
        <p>{poker.length} {poker.length === 1 ? 'session' : 'sessions'} · {totalHours.toFixed(1)} hours tracked</p>
        <div className="performance-plot">
          {poker.length ? (
            <Line data={chartData} options={chartOptions} role="img"
              aria-label={'Cumulative profit, ' + period + ', ending at ' + fmt(totalPnl)}/>
          ) : <div className="chart-empty">{history.length ? 'No sessions in this period. Try a longer range.' : 'Log your first session to see your progress.'}</div>}
        </div>
        <div className="performance-periods" role="group" aria-label="Performance period">
          {['1M','3M','6M','ALL'].map(range => (
            <button key={range} aria-pressed={timeRange === range} onClick={() => setTimeRange(range)}>
              {range === 'ALL' ? 'All' : range}
            </button>
          ))}
        </div>
      </section>

      <section aria-label="Performance statistics">
      <div className="stat-grid">

        <StatCard
          label="Sessions"
          value={poker.length}
        />

        <StatCard
          label="Win Rate"
          value={winRate==null?'—':winRate.toFixed(1)+'%'}
        />

        <StatCard
          label="Hourly"
          value={hourlyRate==null?'—':fmt(hourlyRate)}
          positive={hourlyRate == null ? undefined : hourlyRate >= 0}
        />

        <StatCard
          label="Avg Session"
          value={poker.length ? fmt(avgSession) : '—'}
          positive={poker.length ? avgSession >= 0 : undefined}
        />

        <StatCard
          label="Total Buy-ins"
          value={fmtPlain(totalBuyins)}
        />

        <StatCard
          label="ROI"
          value={totalBuyins ? roi + '%' : '—'}
          positive={totalBuyins ? Number(roi) >= 0 : undefined}
        />
      </div>

      {missingHours > 0 && <p className="hours-note">
        Hourly rate unavailable · {missingHours} {missingHours === 1 ? 'session needs' : 'sessions need'} a duration.
      </p>}
      </section>

      <div className="insight-grid">
        <InsightCard
          title="Biggest Win"
          value={
            biggestWin
              ? fmt(biggestWin.pnl)
              : '—'
          }
          subtitle={
            biggestWin
              ? biggestWin.opp
              : 'No winning sessions yet'
          }
          positive
        />

        <InsightCard
          title="Biggest Loss"
          value={
            biggestLoss
              ? fmt(biggestLoss.pnl)
              : '—'
          }
          subtitle={
            biggestLoss
              ? biggestLoss.opp
              : 'No losing sessions yet'
          }
          positive={false}
        />
      </div>

      <details open><summary>Recent sessions</summary>
      {recent.length === 0 ? (
        <EmptyState
          icon="ti-cards"
          text={history.length ? 'No sessions in this period' : 'No sessions yet — tap + to add one'}
        />
      ) : (
        recent.map((session) => (
          <PokerCard
            key={session.id}
            session={session}
            compact
          />
        ))
      )}
      </details>
      {user&&<HomeSocial user={user}/>}
    </div>
  );
}

function StatCard({
  label,
  value,
  positive,
}) {
  const cls =
    positive === undefined
      ? ''
      : positive
      ? 'pos'
      : 'neg';

  return (
    <div className="stat-card">
      <span className="stat-label">
        {label}
      </span>

      <span
        className={`stat-value ${cls}`}
      >
        {value}
      </span>
    </div>
  );
}

function InsightCard({
  title,
  value,
  subtitle,
  positive,
}) {
  return (
    <div className="insight-card">
      <span className="insight-title">
        {title}
      </span>

      <span
        className={`insight-value ${
          positive ? 'pos' : 'neg'
        }`}
      >
        {value}
      </span>

      <span className="insight-subtitle">
        {subtitle}
      </span>
    </div>
  );
}

export function EmptyState({
  icon,
  text,
}) {
  return (
    <div className="empty-state">
      <i
        className={`ti ${icon}`}
        aria-hidden="true"
      />

      <span>{text}</span>
    </div>
  );
}