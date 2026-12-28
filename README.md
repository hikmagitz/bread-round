# Bread round

A web app for bread delivery drivers: load the van, record sales and plastic boxes, see the day. It installs on phones and keeps working with no signal.

- `index.html`, `sw.js`, `manifest.webmanifest`: the app, served by GitHub Pages with no build step
- `lang.js`: every word in the app, in English, French, German and Arabic
- `config.js`: the Supabase project URL and publishable key (never put a secret key here)
- `db/001_bread.sql`: tables and access rules. Each driver reaches only their own rounds; office accounts see all
- `db/002_customers.sql`: customers, payments and what each customer owes. Run it after `001_bread.sql`
- `db/003_accountants.sql`: the accountant role, which sees everything and changes nothing. Run it after `002_customers.sql`
- `functions/bread-admin`: Supabase Edge Function that creates and manages accounts

The first office account needs a one-time code whose SHA-256 hash is stored in `bread.setup`.
