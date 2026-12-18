# the-study-night

## Online accounts and wallet (optional)

Sign-in, a server-side wallet and progress sync run on Supabase.
Setup steps (Thai): [supabase/SETUP-TH.md](supabase/SETUP-TH.md). Database schema: [supabase/schema.sql](supabase/schema.sql).
With no keys filled in, the site runs in device-only demo mode, as it does inside claude.ai.

## Content files

- `assets/content/exam.js` holds the 14 days of exam passages (social studies in Thai, English with Thai notes), 6 O-NET / A-Level style questions each. Day 0 is today, day 1 yesterday, and so on.
- `assets/content/missions.js` holds extra Survive the Night events (each game draws 10 at random) and Anomaly House nights 8 to 14.
- If either file is missing, the page falls back to the smaller built-in set.
