# Fix My Campus - Smart Campus Issue Reporting System

A responsive web app where students report campus problems and administrators review, assign and resolve them, with a transparent status timeline.
Plain HTML/CSS/JS (no build step) + Supabase (Auth, Postgres with RLS, Storage, Realtime).

## Run it in 30 seconds (demo mode)

Leave `config.js` as is and serve the folder:

```bash
python3 -m http.server 8000      # then open http://localhost:8000
```

Without Supabase keys the app runs in **demo mode** with sample data stored in your browser (localStorage):

| Role    | Email                    | Password   |
|---------|--------------------------|------------|
| Student | student@college.edu      | student123 |
| Admin   | admin@fixmycampus.edu    | admin123   |

Admin login is at `#/admin-login`. Open the app in two tabs (one student, one admin) to see status changes and notifications arrive live.

## Connect Supabase (production mode)

1. Create a project at supabase.com.
2. **SQL Editor** → paste and run all of `schema.sql` (tables, triggers, RLS policies, storage bucket, realtime, department seed data).
3. **Project Settings → API**: copy the Project URL and `anon` key into `config.js`.
4. **Authentication → URL Configuration**: add your site URL (e.g. `http://localhost:8000/` and your deployed URL) to *Site URL* / *Redirect URLs* so confirmation and password-reset links return to the app.
   For quick testing you can turn off *Authentication → Providers → Email → Confirm email*.
5. Register your account in the app, then make it an admin in the SQL editor:
   ```sql
   update public.profiles set role = 'admin' where email = 'you@college.edu';
   ```
   (Students can never promote themselves; a trigger blocks role changes unless made by an admin or from the SQL editor.)
6. Deploy the folder to any static host (Netlify, Vercel, GitHub Pages, Supabase Storage…).

## What's included

- **Landing page**: hero, live statistics (from a safe aggregate RPC), How It Works, features, testimonials, footer.
- **Student**: register / login / forgot + reset password / logout, dashboard with charts, report form (validation, photo upload with client-side compression, anonymous option, duplicate detection), My Issues (search, filter, sort), Track by Issue ID (stepper + full timeline), feedback & star rating once resolved, notifications.
- **Admin**: separate login, overview dashboard with charts, All Issues table (search, filter by category / priority / location / status, sort), photo viewing, change status, assign department, official remarks, delete, department management.
- **Automation (DB triggers)**: unique Issue ID (`FMC-1001…`), status history, notifications to the student on every status/department/remark change, notification to admins on new reports.
- **Security**: Row Level Security on every table. Students only see/create their own issues; only admins can update/delete issues, read all data, or manage departments. Admin pages and tools are never reachable by a student account (route guards in the UI plus RLS in the database).
- **Real-time**: subscribes to issues, history and notifications so dashboards and tracking pages refresh and toast when something changes.

## Files

| File         | Purpose                                                              |
|--------------|----------------------------------------------------------------------|
| `index.html` | App shell; loads Supabase JS, Lucide icons and Chart.js from CDNs     |
| `styles.css` | Design system (white / navy / soft purple), responsive layouts        |
| `app.js`     | Router, pages, forms, modals, charts, realtime                        |
| `data.js`    | Data layer: Supabase adapter and demo adapter with the same API       |
| `config.js`  | Your Supabase URL and anon key                                        |
| `schema.sql` | Complete database, RLS, triggers, storage and realtime setup          |

## Notes

- **Anonymous reports**: the admin UI hides the reporter's name, but the reporter is still stored (needed so the student can track their own report). Admins with direct database access can still see the link; if you need stricter anonymity, expose issues to admins through a view that omits `reporter_id`.
- **Issue photos** go in a public-read storage bucket (`issue-images`) with unguessable file names; uploads are limited to each user's own folder.
- **Demo mode** stores passwords in plain text in your browser purely for demonstration, so never use it for real data.
- Sample testimonials on the landing page are placeholder content.
