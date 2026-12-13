require Rails.root.join('lib', 'demo_http_interceptor').to_s
require Rails.root.join('lib', 'demo_copy_switcher').to_s

# Demo Mode answers Canvas, OnCampus and OneRoster requests in process and
# refuses every other outbound HTTP request. See DemoMode.
Rails.application.config.to_prepare do
  Net::HTTP.prepend DemoHttpInterceptor if DemoMode.enabled?
end

# Gives each visitor their own copy of the database. A no-op unless Demo Mode
# is on; it checks per request so specs can turn Demo Mode on.
Rails.application.config.middleware.use DemoCopySwitcher
