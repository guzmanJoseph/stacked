# Stacked
React 18 CRA in src, Capacitor 8 with SwiftPM in ios/App. App.js owns Supabase email auth state and navigation. useData owns session CRUD, usePayoutGame owns settlements. Date keys use America/New_York. Use index.css tokens, Dashboard and Friends components. Social access goes through services/social.js and versioned Supabase RPCs. Keep directed follows and explicit post/result sharing separate from friendship and ranking visibility. See docs/social.md for historical migration assumptions and storage limitations. See PROGRESS.md for current status.

## Community update
- The new sign-up form sends ranking_notice v1. The insert trigger on auth.users seeds public aggregate participation for these accounts only. Keep social post visibility, full friend statistics, contact matching and leaderboard sharing independent.
- Leaderboard.js calls stacked_standings. Only authorized rows enter the SQL rank calculation. Personal and Dashboard share utils/performance. Private session rows and settlements never belong in social responses.
- Friends.js preserves private follows, publication controls, reporting and existing media paths. Connections.js handles contact lookup, requests and comparisons. Group screens use stacked_club. New application SQL starts at 20261217000100.
- SceneDelegate.swift contains a manually registered Capacitor plugin. The iPhone contact picker selects one email, QR capture uses Vision, and Calendar uses the system editor. App.js persists a pending deep link until authentication and explicit invitation review.
- docs/community.md is the deployment and test runbook. Use synthetic data and isolated staging only. Keep existing .env, cached builds and linked Supabase references untrusted until verified.
