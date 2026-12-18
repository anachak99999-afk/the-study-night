# the-study-night

## Online accounts and wallet (optional)

Sign-in, a server-side wallet and progress sync run on Supabase.
Setup steps (Thai): [supabase/SETUP-TH.md](supabase/SETUP-TH.md). Database schema: [supabase/schema.sql](supabase/schema.sql).
With no keys filled in, the site runs in device-only demo mode, as it does inside claude.ai.

## Content files

- `assets/content/exam.js` holds the 14 days of exam passages (social studies in Thai, English with Thai notes), 6 O-NET / A-Level style questions each. Day 0 is today, day 1 yesterday, and so on.
- `assets/content/missions.js` holds extra Survive the Night events (each game draws 10 at random) and Anomaly House nights 8 to 14.
- If either file is missing, the page falls back to the smaller built-in set.
- `assets/content/legal.js` holds the privacy policy and the terms and refund policy (Thai and English), shown under Account › Data and policies. It is a starting draft: have it checked against Thai law (PDPA, consumer protection) before relying on it, and change `updated` whenever you edit it.

## Type

- Headings, buttons and labels: Anuphan. Longer reading text (passages, questions, policies, form fields): Sarabun, the modern Google Fonts cut of TH Sarabun. Both are self-hosted in `assets/` and `assets/fonts`.
- Thai text uses no negative letter-spacing, at most 0.02em positive, and line-height of at least 1.3 for headings and 1.75 for body so stacked vowels and tone marks never clip.
- Correct answers and rewards throw confetti; it and the other animations switch off when the device asks for reduced motion.

## Hosting files

- `manifest.webmanifest` and `assets/icons/` let phones add the site to the home screen. `sw.js` keeps a copy for offline use; it only registers on a real host.
- `404.html` sends lost visitors home, and `robots.txt` keeps setup folders out of search. Add a `sitemap.xml` once the site has its own domain.
