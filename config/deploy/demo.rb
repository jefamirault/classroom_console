# Public demo droplet: real mode (DEMO_MODE=false), synced with a self-hosted
# Canvas and a OneRoster SIS. All its data is fake. Deploy with `cap demo deploy`.
#
# Server setup (nginx, Postgres, .rbenv-vars) lives outside this repo.
require 'dotenv/load'

demo_ip = ENV.fetch('DEMO_IP') { abort 'cap demo: set DEMO_IP in .env' }
if demo_ip == ENV['PRODUCTION_IP']
  abort 'cap demo: DEMO_IP is the same as PRODUCTION_IP; refusing to deploy the demo over production'
end

server demo_ip, user: ENV.fetch('DEMO_DEPLOY_USER', ENV['DEPLOY_USER']), roles: %w{app db web}

# The app reads no Rails credentials, and the demo server must never hold
# production's key: SECRET_KEY_BASE and the rest come from .rbenv-vars instead.
set :linked_files, []

# The stage is called demo, but the app runs RAILS_ENV=production. Without
# this, capistrano-sidekiq writes `sidekiq -e demo` into the systemd unit
# (it falls back to the stage name) and Sidekiq crash-loops on boot.
set :rails_env, 'production'
set :sidekiq_env, 'production'
