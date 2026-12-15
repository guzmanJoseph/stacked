# Stacked

Mobile-first poker bankroll tracking for the web and iOS. Log sessions, track profit and loss, organize private groups, calculate payouts, and compare performance. The social feature branch adds opt-in profiles, follows, photo posts and rankings.

## Quick start

Requirements: Node.js 22, npm and a Supabase project with the Stacked database schema. Use an isolated staging project while testing.

```bash
git clone https://github.com/guzmanJoseph/stacked.git
cd stacked
git checkout feature/stacked-social
npm install
```

Copy `.env.example` to `.env` (PowerShell: `Copy-Item .env.example .env`). Fill in the Supabase project URL and its publishable or legacy anon key. Never place a service-role or secret API key in a browser environment variable.

```bash
npm start
```

Open http://localhost:3000. Restart the development server after changing environment variables.

## Project structure

```text
stacked/
├── .github/workflows/   # Automated checks
├── .vscode/             # Shared Deno/editor configuration
├── docs/                # Setup and staging notes
├── ios/                 # Native Capacitor/Xcode project
├── public/              # Web assets and PWA manifest
├── src/
│   ├── components/      # Reusable UI and payout components
│   ├── hooks/           # Session and payout state
│   ├── pages/           # Application screens
│   ├── services/        # Supabase and social media
│   ├── utils/           # Calculation and storage utilities
│   ├── App.js
│   └── supabaseClient.js
├── supabase/
│   ├── functions/       # Edge functions
│   ├── migrations/      # Versioned database changes
│   └── tests/           # Database security checks
├── .env.example         # Safe configuration template
├── capacitor.config.ts
├── package.json
└── package-lock.json
```

`node_modules/`, `build/`, `.env` and Supabase CLI temporary files are local/generated and must not be committed. Keep `ios/` and `supabase/` in source control. The project needs only one checkout; if you accidentally clone another checkout inside it, move the nested folder elsewhere after checking for uncommitted work.

## Database and storage

See [social feature staging guide](docs/social.md) for the baseline schema assumptions, privacy controls, storage buckets, migrations and security tests. The social migrations extend an existing Stacked schema; they are not a full bootstrap of the original app.

Supabase CLI link state is local. Explicitly link to the intended staging project before running any database push. If you apply migrations manually in SQL Editor, reconcile migration history before using the CLI for subsequent migrations. Do not run these migrations against production until validated.

## Tests and builds

```bash
npm test -- --watchAll=false --runInBand
npm run build
```

Use `npm ci` when the dependency lockfile is synchronized. If it reports a lockfile mismatch, run `npm install`, review the lockfile diff, then run `npm ci` again before committing that fix.

## iOS

Build the web bundle, then sync Capacitor. Xcode and macOS are required for native builds.

```bash
npm run build
npx cap sync ios
npx cap open ios
```

## Deployment

The web app uses Create React App and Vercel (`build/` output). Set the browser-safe environment variables in the intended Vercel environment. Review staging and native regression tests before merging the social feature branch. Do not deploy production database changes separately from the coordinated client rollout.

This release removes AdMob. Run `npm install` and `npx cap sync ios` to remove the native advertising plugin from existing checkouts. Review App Store privacy disclosures against the final archived build.
