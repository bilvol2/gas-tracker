# Gas Tracker
Phone-friendly fill-up log. Static page (GitHub Pages) + Supabase (login, database, change log).
- `index.html` the whole app; `config.js` project URL + publishable key (public by design, tables are locked by row-level security)
- `schema.sql` tables, change-log trigger and access policies
