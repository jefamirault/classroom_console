# Demo Mode turns an instance into a public, disposable demo. Canvas, OnCampus
# and OneRoster requests are answered in process by fake APIs (see
# DemoHttpInterceptor and DemoMode::Router), visitors are signed in as a demo
# admin, and DemoMode.reset! rebuilds the database from a mock Scenario.
#
# Enable with DEMO_MODE=true. Never enable it on an instance that holds real
# data: a reset truncates every table.
module DemoMode
  class Disabled < StandardError; end
  class OutboundRequestBlocked < StandardError; end

  # The .invalid TLD is reserved and never resolves, so these hosts can't reach
  # a real server even if the interceptor were bypassed.
  CANVAS_HOST = 'canvas.demo.invalid'
  ON_API_HOST = 'oncampus.demo.invalid'
  ONEROSTER_HOST = 'oneroster.demo.invalid'

  ADMIN_EMAIL = 'demo-admin@demo.example'

  def self.enabled?
    ENV['DEMO_MODE'] == 'true'
  end

  def self.admin_user
    User.find_by(email: ADMIN_EMAIL) ||
      User.create!(name: 'Demo Admin', email: ADMIN_EMAIL, login_enabled: true, password: SecureRandom.hex(32))
  end

  def self.reset!(scenario_name = Scenario::DEFAULT)
    raise Disabled, 'DemoMode.reset! wipes the database and only runs with DEMO_MODE=true' unless enabled?
    Loader.new(Scenario.new(scenario_name)).load!
  end
end
