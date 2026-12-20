# Classroom Console

Classroom Console is a Rails-based administrative tool for syncing data and grades between **Blackbaud's OnCampus** (school's primary SIS/LMS) and **Canvas LMS** (supplementary LMS used by some teachers). Built over 6 years, it manages the complexity of keeping two separate learning systems in sync while maintaining grade passback capabilities.

## Project Status

- **Current migration**: Transitioning from OnCampus (ON) API to OneRoster + SKY APIs
- **Branch strategy**: Features on `oneroster` branch, main production code on `main`
- **Active deployment**: Digital Ocean Ubuntu 20.04 with Passenger/Nginx
- **Monitoring**: Sidekiq job scheduler in web UI

## Core Architecture

### Main Sync Flow

The bulk of synchronization happens in `models/course.rb:23` via `Course.full_sync`:

```ruby
SchoolYear.sync_sis_school_years
User.sync_sis_users
Course.refresh_sis_courses
Section.refresh_sis_sections
Term.sync_terms
Course.sync_all_sis_enrollments
User.sync_canvas_users
```

### Key Models

- **Course**: Represents OnCampus offerings; has many sections
- **Section**: Individual class instances; has many enrollments and syncs to Canvas
- **User**: Staff and students; syncs between Canvas and OnCampus
- **SchoolYear**: Container for terms and courses
- **Term**: Academic periods (semesters, quarters, etc.)
- **Enrollment**: Links users to sections with grades and role (teacher/student)
- **SyncProfile**: Configuration for which courses sync to which Canvas accounts
- **Subscription**: Links schools/organizations to Canvas instances
- **AdminSetting**: Stores API credentials and configuration

### Supporting Data

- **Event** / **Log**: Audit trail of sync actions
- **GradeChange**: Tracks grade modifications for passback
- **Quarantine**: Flags problematic enrollments to prevent sync
- **Assignment**: Minimal model (mostly unused in recent commits)

## API Integrations

### OnCampus (ON) API
- **Helper**: `app/helpers/on_api_helper.rb`
- **Controller**: `app/controllers/on_api_controller.rb`
- **Currently used for**: Syncing school years, users, courses, sections, assignments, grades
- **Auth**: `on_api_key` + `on_api_secret` (in `AdminSetting`) are exchanged for a 20-minute bearer session token at `/authentication/login`. The token is cached in `admin_settings.on_api_session_token` (with `on_api_session_token_expires_at`) and refreshed under a Postgres row-level lock (`with_lock`) so parallel Sidekiq workers single-flight refreshes. `on_api_token` is the public method that returns a valid token; `force_new_on_api_token` is a manual refresh override.
- **Status**: Core sync still relies on this; being phased out

### Canvas API
- **Helper**: `app/helpers/canvas_api_helper.rb`
- **Mostly handles**: User creation, section/course creation in Canvas
- **Auth**: Bearer token stored in `AdminSetting`
- **Used by**: Courses, sections, and users models

### OneRoster
- **Helper**: `app/helpers/one_roster_api_helper.rb`
- **Auth**: OAuth 2.0 client_credentials grant. POSTs to `oneroster_api_path` (e.g. `https://oauth2.sky.blackbaud.com/token` for Blackbaud SKY) with key/secret as HTTP Basic auth and `grant_type=client_credentials&scope=<oneroster_scope>` in the body.
- **AdminSetting columns**: `oneroster_api_path`, `oneroster_key`, `oneroster_secret`, `oneroster_scope`. All four are configured via the `/admin` form.
- **Status**: Authentication is wired up and testable from the admin page; not yet used for sync. Plan is to add OneRoster endpoints alongside ON API and migrate callers over.

### SKY APIs (Future Phase)
- Planned but not yet integrated

### Demo Mode (issue #8)
- **Enable**: `DEMO_MODE=true`, in the web server and Sidekiq environments both. Only on a disposable instance.
- **Fake APIs**: `lib/demo_http_interceptor.rb` is prepended to `Net::HTTP` (`config/initializers/demo_mode.rb`). Requests to `canvas.demo.invalid`, `oncampus.demo.invalid` and `oneroster.demo.invalid` are answered in process by `DemoMode::FakeCanvas`, `FakeOnCampus` and `FakeOneRoster` (`app/services/demo_mode/`). Every other host raises `DemoMode::OutboundRequestBlocked`. Fake API state lives in the `demo_records` table.
- **Mock data**: `DemoMode::Scenario` presets (`small_school`, `two_block`). `DemoMode::Loader` wipes the current schema's tables, seeds the fake APIs, then runs the real sync code, so Events, Logs and GradeChanges come from real code paths.
- **Per-visitor copies**: each visitor gets their own Postgres schema (`demo_<hex>`) holding every table, `demo_records` included, built from `db/schema.rb` plus the default scenario. `DemoCopy` (table `public.demo_copies`, always in the public schema) tracks them, keyed by a signed `demo_copy` cookie. `lib/demo_copy_switcher.rb` (middleware) sets each request's `search_path` to the visitor's copy and sends visitors without one to `GET /demo/start` (`DemosController#start`), which builds it behind a wait page. Models and sync code are unchanged.
  - Copies expire after 2 hours idle, a build stuck for 5 minutes, or a `db/schema.rb` version change (so deploying a migration retires old copies). At most 50 exist; the least recently used goes first. Pruning happens whenever a copy is created; `rails demo:cleanup` does it on demand and `rails demo:clear` drops all copies.
  - Creation is rate-limited per IP (5/hour) and overall (30/10 minutes) in `DemoCopy::RATE_LIMITS`.
  - Jobs: `ApplicationJob` records the copy a job was enqueued from (`demo_schema` in the job data) and runs it there, or drops it if the copy is gone.
- **Simulated activity**: while a visitor browses, `DemoCopy#visited!` enqueues `DemoActivityJob` at most every 3 minutes. `DemoMode::Simulator` changes a few Canvas grades, sometimes adds a transfer student in OnCampus, and sometimes makes Canvas fail one roster request (a one-shot `fault` DemoRecord, which sync turns into a quarantine; one at a time), then runs the real sync code on the affected sections. Needs Sidekiq running. Drops aren't simulated: sync ignores enrollments removed from OnCampus.
- **Reset**: the "Reset demo" button in the demo banner (`POST /demo/reset`) reloads only that visitor's copy. Demo routes are only drawn in demo mode.
- **Auth**: every visitor is signed in as their copy's demo admin (`DemoMode.admin_user`). `/admin` settings are read-only.
- **Testing**: stub `DemoMode.enabled?`, call `Rails.application.reload_routes!`, and `Net::HTTP.prepend DemoHttpInterceptor` (see `spec/requests/demos_spec.rb`).

## Background Jobs

Managed via **Sidekiq** (Redis-backed):

- `SyncCanvasEnrollmentsJob`: Runs every 10 minutes (the heartbeat of the system)
- `SyncAllTeacherEnrollmentsJob`: Teacher enrollment syncs
- `SyncTeacherEnrollmentsJob`: Individual teacher enrollment
- `SyncSubscriptionsJob`: Syncs subscription configurations
- `SyncSisCoursesJob`: Refreshes OnCampus courses
- `SyncSisSectionsJob`: Refreshes OnCampus sections
- `RequestCanvasDataJob`, `RequestSisDataJob`: Fetch data from APIs
- `RequestSisAssignmentsJob`: Fetch assignment data
- `GenerateSampleDataJob`: Dev/testing utility

## Web Interface

**Authentication**: Devise (email + password). There is **no self sign-up**: `config/routes.rb` skips Devise's registration routes and draws back only `users/edit` + `PUT/PATCH users` ("My Account"). Admins create accounts in `rails console`. `User` keeps `:registerable` only because Devise's edit/update actions need its helpers; never re-add the sign-up or delete routes (sign-up signs the new user straight in, and `login_enabled` only decides whether a password is required, so an open sign-up exposes every student record). `spec/requests/registrations_spec.rb` guards this.

### Key Pages

- `/courses`: Browse/sync courses with Canvas
  - `GET /full_sync`: Trigger complete sync flow
  - `GET /sync_all_sis_enrollments`: Enroll all users
  - `GET /sync_with_canvas`: Sync specific course
- `/sections`: Manage individual sections
  - `GET /sync`: Sync section to Canvas
  - `GET /create_canvas_course`: Create Canvas course
  - `GET /sync_sis_assignments`: Fetch assignments
- `/users`: View users, trigger syncs
- `/school_years`: Manage academic years
- `/terms`: Manage terms
- `/admin`: Configuration (API credentials, settings)
- `/on_api`: Debug view for ON API responses (GET endpoints only)
- `/public` (also the root page): Public verification endpoint (`VerifyController`)
- Sidekiq dashboard: Monitor background jobs

## Typical Year Setup

1. **Fall (August)**: 
   - Admin enters new school year in OnCampus
   - Run `/full_sync` to pull users, courses, terms
   - Manually select which courses to sync via `sync_course` checkbox
   - Teachers create Canvas courses or use detected ones

2. **Ongoing**:
   - `SyncCanvasEnrollmentsJob` runs every 10 minutes
   - Grade changes sync back via `GradeChange` tracking
   - Manual fixes via web UI as needed (quarantine, re-sync sections, etc.)

3. **During Year**:
   - New courses added to OnCampus picked up automatically
   - New enrollments synced on schedule
   - Teachers can view/fix sync issues in `/courses` or `/sections`

## Development Environment

- **Ruby**: 3.4.13 (mise locally, rbenv on the server; pinned in `.ruby-version`, `mise.toml`, `Gemfile` and `Capfile`)
- **Rails**: 8.1 (still on `config.load_defaults 6.0`)
- **Database**: PostgreSQL (configurable)
- **Frontend**: Importmap-Rails, Turbolinks, Sass
- **Testing**: RSpec with FactoryBot
- **Deploy**: Capistrano (config in `config/deploy/production.rb`)
- **Secrets**: Rails encrypted credentials + `.rbenv-vars` on production

### Setup

```bash
git clone https://github.com/jefamirault/classroom_console.git
cd classroom_console
bundle
cp .env.example .env     # DATABASE_USER/PASSWORD; empty = peer auth
bin/rails db:create db:schema:load
bin/rails s              # localhost:3000; /dev/login signs in without a password
# API credentials: enter them on /admin
```

### Environment Variables

**Canvas, OnCampus and OneRoster credentials are not environment variables.** They're entered on `/admin` and stored in `admin_settings` (`AdminSetting`), so nothing in the code reads `CANVAS_*`, `ON_API_*` or `ONEROSTER_*` from ENV. Don't add such variables to `.env.example`.

The variables the app does read (development: `.env` via dotenv; production: `.rbenv-vars` on the server):

- **DATABASE_USER** / **DATABASE_PASSWORD**: PostgreSQL credentials (plus `PGHOST=localhost` in production, for password auth over TCP)
- **SECRET_KEY_BASE**, **DOMAIN** (mailer links), **SMTP_USER** / **SMTP_PASSWORD** / **SMTP_DOMAIN**: production
- **DEMO_MODE**: demo mode, see above
- **REDIS_URL** (Action Cable, optional), **RAILS_MAX_THREADS** (DB pool, optional)
- Capistrano, local `.env` only: **DEPLOY_USER**, **PRODUCTION_IP**, **STAGING_IP**, **DEMO_IP**, **DEMO_DEPLOY_USER**

See `.env.example` and the README's Production section.

## Key Files Map

| File | Purpose |
|------|---------|
| `models/course.rb` | Main sync orchestration |
| `models/section.rb` | Canvas section creation + enrollment |
| `models/user.rb` | User sync between OnCampus and Canvas |
| `models/enrollment.rb` | Grade passback tracking |
| `helpers/on_api_helper.rb` | OnCampus API wrapper + DB-backed session-token cache |
| `helpers/one_roster_api_helper.rb` | OneRoster OAuth 2.0 client wrapper |
| `helpers/canvas_api_helper.rb` | Canvas API wrapper |
| `app/controllers/courses_controller.rb` | Course sync UI |
| `app/jobs/sync_canvas_enrollments_job.rb` | Main background sync |
| `config/deploy.rb` | Capistrano deployment |
| `db/schema.rb` | Data model definition |

## FERPA Compliance & Security

**Critical**: This system stores student education records protected under FERPA (Family Educational Rights and Privacy Act). Compliance is mandatory.

### Current State
- ✅ Audit logging via Events/Logs system
- ✅ User authentication via Devise
- ✅ Quarantine feature for isolating problematic records
- ⚠️ **No automated data retention/deletion process**
- ⚠️ **No encryption at rest for sensitive data**
- ⚠️ **No explicit data minimization controls**
- ⚠️ **Limited role-based access control (all admins see all data)**

### Required Capabilities (Not Yet Implemented)

1. **Right to be Forgotten**: Ability to permanently delete a student's records from the system upon request
   - Need: Method to remove user records and cascade delete related enrollments, grades, logs
   - Challenge: Maintains audit trail (Events/Logs) to comply with retention requirements
   
2. **Data Security**:
   - Encrypt PII at rest (names, emails, SSNs if stored)
   - Secure API credential storage (currently plaintext in admin_settings table)
   - TLS/SSL for all data in transit (should already be enforced)

3. **Access Control**:
   - Role-based permissions (currently all admins have full access)
   - Limit teacher access to their own section grades
   - Audit who accessed what data and when

4. **Data Retention Policy**:
   - Define how long records are kept after graduation/withdrawal
   - Automate deletion of records outside retention window
   - Retain audit logs separately from personal data

### Recommended Next Steps

- [ ] Add FERPA compliance checklist to deployment docs
- [ ] Implement encrypted fields for SSN/sensitive identifiers
- [ ] Create user deletion workflow with cascade delete
- [ ] Add role-based access control
- [ ] Implement data retention policy with automated cleanup
- [ ] Regular FERPA audit (annually recommended)
- [ ] Data breach response plan

See `config/deploy.rb` and `admin_settings` table for credential handling improvements.

## Known Quirks & Limitations

1. **Incomplete migration to OneRoster**: Authentication helper exists and `/admin` can verify credentials, but no sync code calls OneRoster yet — ON API is still the source of truth.
2. **API design**: Helper methods mix HTTP concerns with business logic (consider separating to service layer)
3. **Grade passback**: Only works one-way (Canvas → OnCampus); limited to supported assignment types
4. **Quarantine feature**: Used to pause problematic enrollments, but cleanup is manual
5. **Test coverage**: Limited—mostly helpers and controllers tested
6. **Admin page**: Basic config interface; lacks validation/error handling
7. **Multi-tenancy**: System is single-tenant per deployment (one school per instance)
8. **FERPA compliance**: No automated data deletion/retention process (see above)

## Common Tasks

### Debug a sync failure
1. Check Sidekiq dashboard for job errors
2. Review `/events` audit log for what failed
3. Check `/admin` settings for expired credentials
4. Use `/on_api` endpoint to test API connectivity

### Fix a specific student enrollment
1. Find section in `/sections`
2. Check Canvas enrollment status
3. Use quarantine if needed to pause sync
4. Run `/sync` on section to re-attempt

### Add a new school year
1. Create in OnCampus
2. Go to `/school_years` → Sync
3. Set `sync_course` = true on desired courses
4. Monitor `/full_sync` or run manually

### Deploy changes
```bash
cap production deploy   # production (PRODUCTION_IP)
cap demo deploy         # public demo droplet (DEMO_IP), real mode with fake data
```
The `demo` stage (`config/deploy/demo.rb`) refuses to run if `DEMO_IP` equals `PRODUCTION_IP`, and links no credentials key: the demo gets its secrets from `.rbenv-vars`. Server setup for the demo droplet (nginx, Postgres, `.rbenv-vars`) lives outside this repo.

## Migration Roadmap

1. **Phase 1** (in progress): Add OneRoster endpoints alongside ON API
2. **Phase 2**: Hotfixes on current version as needed
3. **Phase 3**: Duplicate ON endpoint usage with OneRoster alternatives
4. **Phase 4**: Migrate to SKY APIs for remaining operations

## Open Source & Multi-Tenant Safety

This codebase is open source and designed to be reusable by other institutions. To maintain security and portability:

### For Contributors & Forks

1. **Never hard-code institution-specific values**
   - No IP addresses, domain names, Canvas URLs, or OnCampus endpoints
   - No usernames, API keys, or tokens
   - Deploy and server settings come from environment variables (`.env` locally, `.rbenv-vars` on the server); API credentials are entered on `/admin`

2. **Update deploy configuration when forking**
   - Edit `config/deploy.rb` line 7 to point to your fork: `set :repo_url, "https://github.com/YOUR_ORG/classroom_console.git"`
   - Ensure `.rbenv-vars` is created on your production server with real credentials (never commit this)

3. **Environment variables are your responsibility**
   - Copy `.env.example` to `.env` and fill in the database and deploy values
   - `.env` is in `.gitignore` — it's safe to use for development but never commit it
   - Production credentials go in `.rbenv-vars` on the server

4. **Secrets management**
   - Rails encrypted credentials are in `config/credentials.yml.enc` (encrypted, safe to commit)
   - Database credentials: use environment variables only
   - API tokens: entered on `/admin` and stored in the database (see below), never in code or git

### Sensitive Data Handling

**Note**: The current `AdminSetting` model stores Canvas tokens and OnCampus secrets in plaintext in the database. For enhanced security, consider encrypting these fields using Rails `encrypted` attribute or a similar mechanism before production use.

---

**Last updated**: December 2026 | **Current branch**: main
