# In Demo Mode every visitor works in their own throwaway copy of the
# database: a Postgres schema (DemoMode::Schema) loaded with a demo Scenario.
# This is the bookkeeping for those copies. It lives in the public schema, so
# it's reachable whichever copy a connection is switched to.
#
# A signed cookie holds the visitor's token. DemoCopySwitcher points each
# request at the visitor's copy, and DemosController#start builds one for
# visitors who don't have a usable copy.
class DemoCopy < ApplicationRecord
  self.table_name = 'public.demo_copies'

  COOKIE = :demo_copy
  IDLE_LIMIT = 2.hours
  MAX_COPIES = 50
  # A build that hasn't finished by now has died with its process.
  BUILD_TIMEOUT = 5.minutes
  # last_used_at is written at most this often, not on every request.
  TOUCH_INTERVAL = 1.minute
  SIMULATE_EVERY = 3.minutes
  # New copies per IP address, and overall.
  RATE_LIMITS = { per_ip: [5, 1.hour], overall: [30, 10.minutes] }.freeze
  # Serializes creating and pruning copies across processes.
  LOCK_KEY = 0x64656d6f # "demo"

  enum :status, { pending: 'pending', building: 'building', ready: 'ready', failed: 'failed' }

  scope :expired, lambda {
    where(status: 'ready').where('last_used_at < ?', IDLE_LIMIT.ago)
      .or(where(status: %w[pending building]).where('created_at < ?', BUILD_TIMEOUT.ago))
      .or(where(status: 'failed'))
      .or(where.not(schema_version: DemoMode::Schema.version))
  }

  def self.for_cookie(cookie_jar)
    token = cookie_jar.signed[COOKIE]
    find_by(token: token) if token.present?
  end

  # Registers a new copy for a visitor; #build! fills it. Returns nil when the
  # visitor (or everyone) has started too many copies recently.
  def self.open(scenario:, ip:)
    ip_digest = OpenSSL::HMAC.hexdigest('SHA256', Rails.application.secret_key_base, ip.to_s)
    transaction do
      connection.execute("SELECT pg_advisory_xact_lock(#{LOCK_KEY})")
      prune!(room_for: 1)
      unless rate_limited?(ip_digest)
        create!(token: SecureRandom.urlsafe_base64(32), schema_name: DemoMode::Schema.generate_name,
                scenario: scenario, ip_digest: ip_digest, schema_version: DemoMode::Schema.version,
                last_used_at: Time.current)
      end
    end
  end

  # Drops expired copies, then the least recently used until there's room
  # for `room_for` more under MAX_COPIES.
  def self.prune!(room_for: 0)
    expired.find_each(&:discard!)
    excess = count + room_for - MAX_COPIES
    order(:last_used_at).limit(excess).each(&:discard!) if excess.positive?
  end

  # Drops every copy schema, including any orphaned by a crash.
  def self.clear!
    DemoMode::Schema.all.each { |name| DemoMode::Schema.drop(name) }
    delete_all
  end

  def self.rate_limited?(ip_digest)
    per_ip, overall = RATE_LIMITS.values_at(:per_ip, :overall)
    where(ip_digest: ip_digest).where('created_at > ?', per_ip[1].ago).count >= per_ip[0] ||
      where('created_at > ?', overall[1].ago).count >= overall[0]
  end

  # Same rules as the expired scope, without a query.
  def expired?
    return true if failed? || schema_version != DemoMode::Schema.version
    ready? ? last_used_at < IDLE_LIMIT.ago : created_at < BUILD_TIMEOUT.ago
  end

  def usable?
    ready? && !expired?
  end

  # Only one request builds a copy; the rest wait for it.
  def claim_build!
    self.class.where(id: id, status: 'pending').update_all(status: 'building', updated_at: Time.current) == 1
  end

  def build!
    DemoMode::Schema.create(schema_name)
    DemoMode::Schema.switch(schema_name) { DemoMode.reset!(scenario) }
    now = Time.current
    update!(status: 'ready', built_at: now, last_used_at: now, last_simulated_at: now)
  rescue StandardError
    update_columns(status: 'failed')
    DemoMode::Schema.drop(schema_name)
    raise
  end

  # Called on each request the copy serves. Keeps it from expiring and, now
  # and then, simulates a little school activity in it (DemoActivityJob).
  def visited!
    now = Time.current
    update_columns(last_used_at: now) if last_used_at < TOUCH_INTERVAL.ago
    simulate! if last_simulated_at.nil? || last_simulated_at < SIMULATE_EVERY.ago
  end

  def discard!
    DemoMode::Schema.drop(schema_name)
    destroy!
  end

  private

  def simulate!
    claimed = self.class.where(id: id).where('last_simulated_at IS NULL OR last_simulated_at < ?', SIMULATE_EVERY.ago)
                        .update_all(last_simulated_at: Time.current) == 1
    return unless claimed

    DemoMode::Schema.switch(schema_name) { DemoActivityJob.perform_later }
  rescue StandardError => e
    # A demo page shouldn't fail because the job queue is down.
    Rails.logger.warn "Demo activity not enqueued for #{schema_name}: #{e.class}: #{e.message}"
  end
end
