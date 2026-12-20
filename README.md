# Classroom Console

Classroom Console is an administrative tool that helps schools manage their digital learning environments. It syncs
rosters and grades between [Canvas LMS](https://www.instructure.com/canvas) by Instructure and Blackbaud's
OnCampus (the school's SIS/LMS):

- pulls school years, terms, users, courses, sections and enrollments from OnCampus
- creates Canvas courses, sections and users, and keeps enrollments in step with recurring background jobs
- passes grades back from Canvas to OnCampus
- keeps an audit trail (events and logs), and can quarantine problem enrollments so they stop syncing

A migration from the OnCampus API to OneRoster and the Blackbaud SKY APIs is in progress: OneRoster authentication
works from the admin page, but sync still uses the OnCampus API.

## Stack

- Ruby 3.4.13, Rails 8.1
- PostgreSQL
- Redis + Sidekiq for background sync jobs
- Devise for sign-in; importmap, Sass and Turbolinks on the front end
- RSpec + FactoryBot for tests
- Capistrano, nginx + Passenger for deployment

## Development

You need Ruby 3.4.13 (pinned in `.ruby-version` and `mise.toml`, so [mise](https://mise.jdx.dev) or rbenv pick it
up), PostgreSQL and Redis.

```bash
git clone https://github.com/jefamirault/classroom_console.git
cd classroom_console
bundle install
cp .env.example .env     # set DATABASE_USER / DATABASE_PASSWORD (leave both empty for peer auth)
bin/rails db:create db:schema:load
bin/rails server         # http://localhost:3000
bundle exec sidekiq      # in another terminal: runs the sync jobs
```

In development, `/dev/login` signs you in as any existing user without a password. Create the first user in
`bin/rails console`:

```ruby
User.create!(email: "you@example.org", password: "a-long-password")
```

Canvas, OnCampus and OneRoster credentials are not environment variables: enter them on the `/admin` page, which
stores them in the database (`AdminSetting`).

### Demo mode

Set `DEMO_MODE=true` (for the web server and Sidekiq both) to run against simulated Canvas, OnCampus and OneRoster
APIs with generated data. Each visitor gets a private copy of the database, signed in as a demo admin. Use it only
on a disposable instance: it never talks to real APIs, and it wipes data in the schemas it builds.

### Tests

```bash
bundle exec rspec --exclude-pattern spec/jobs/request_sis_data_job_spec.rb
```

Some generated scaffold specs fail and one spec file doesn't load; that cleanup is tracked in
[#16](https://github.com/jefamirault/classroom_console/issues/16).

## Production

The app runs on an Ubuntu 24.04 server with nginx + Passenger, PostgreSQL, Redis and rbenv, and deploys with
Capistrano from your machine. There are two stages:

| Stage | Server | Use |
|---|---|---|
| `production` | `PRODUCTION_IP` | your school's instance |
| `demo` | `DEMO_IP` | a public demo with fake data (`DEMO_MODE=false`, real APIs pointed at demo services) |

Both deploy to `/home/<deploy user>/classroom_console` and ask which branch to deploy.

### Server

1. **A deploy user** with your SSH key and sudo, e.g. `deploy` or `devops`. Set `DEPLOY_USER` in your local `.env`.
2. **Ruby 3.4.13 via rbenv**, with the [rbenv-vars](https://github.com/rbenv/rbenv-vars) plugin, installed as the
   deploy user.
3. **PostgreSQL**: a role and a `classroom_console_production` database owned by it.
4. **Redis**, on the default port. Sidekiq uses db 0 and Action Cable db 1 (override with `REDIS_URL`).
5. **nginx + Passenger** ([Passenger's install guide](https://www.phusionpassenger.com/docs/advanced_guides/install_and_upgrade/nginx/install/oss/noble.html)).
   Point a server block at `/home/<deploy user>/classroom_console/current/public`, with
   `passenger_app_env production` and `passenger_ruby /home/<deploy user>/.rbenv/shims/ruby`. Use the rbenv
   **shim**: it is what loads `.rbenv-vars`. Then get a TLS certificate with certbot.

### App settings: `.rbenv-vars`

Create `/home/<deploy user>/classroom_console/.rbenv-vars` (mode 600) on the server. Passenger and Sidekiq both
load it through rbenv, and Capistrano never touches it.

```
RAILS_ENV=production
PGHOST=localhost                 # connect over TCP with a password, not the peer-auth socket
DATABASE_USER=<postgres role>
DATABASE_PASSWORD=<its password>
SECRET_KEY_BASE=<openssl rand -hex 64>
DOMAIN=yourschool.example.org    # used in mailer links

# Optional: password reset email (sent through Mailgun's SMTP)
SMTP_USER=postmaster@mail.example.org
SMTP_PASSWORD=<password>
SMTP_DOMAIN=mail.example.org
```

The `production` stage also links `config/credentials/production.key`: copy it to
`shared/config/credentials/production.key` on the server before the first deploy. The `demo` stage links no key.

### Deploy

In your local `.env`, set `PRODUCTION_IP` (or `DEMO_IP`) and `DEPLOY_USER`, then:

```bash
ssh -t <deploy user>@<server> 'sudo loginctl enable-linger <deploy user>'   # once: Sidekiq is a systemd user service
cap production sidekiq:install    # once, before the first deploy
cap production deploy
```

Capistrano doesn't run migrations. On the first deploy, load the schema on the server, then restart Sidekiq:

```bash
ssh <deploy user>@<server> 'cd classroom_console/current && ~/.rbenv/bin/rbenv exec bundle exec rails db:schema:load'
cap production sidekiq:restart
```

After that, run pending migrations the same way (`rails db:migrate`) when a deploy includes them. Create the first
user in `rails console` on the server, sign in, and enter the API credentials on `/admin`.

### Yearly setup

1. Add the new school year in OnCampus.
2. Run a full sync from `/courses` to pull users, courses and terms.
3. Tick **sync course** on the courses that should sync to Canvas.

After that, the scheduled jobs keep enrollments and grades in step; the Sidekiq dashboard is at `/sidekiq`.

## Privacy

The app stores student education records, which FERPA protects in the US. Run it on a server you control, restrict
who has accounts, and keep the database and its backups private.
