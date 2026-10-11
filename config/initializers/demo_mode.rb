require Rails.root.join('lib', 'demo_http_interceptor').to_s

# Demo Mode answers Canvas, OnCampus and OneRoster requests in process and
# refuses every other outbound HTTP request. See DemoMode.
Rails.application.config.to_prepare do
  Net::HTTP.prepend DemoHttpInterceptor if DemoMode.enabled?
end
