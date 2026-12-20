require 'net/http'

# Prepended to Net::HTTP when Demo Mode is on (config/initializers/demo_mode.rb).
# Requests to the demo hosts are answered in process by DemoMode::Router; any
# other host raises, so a demo instance never reaches a real Canvas or
# Blackbaud server.
#
# Lives in lib so it isn't reloaded: Net::HTTP keeps whatever module was
# prepended, and this one looks up DemoMode at call time.
module DemoHttpInterceptor
  def connect
    return super unless DemoMode.enabled?
    # Never open a socket. Reached via Net::HTTP.start before #request.
    raise DemoMode::OutboundRequestBlocked, "Demo mode blocks requests to #{address}" unless DemoMode::Router.handles?(address)
  end

  def request(req, body = nil, &block)
    return super unless DemoMode.enabled?
    req.body = body if body
    DemoMode::Router.call(address, req)
  end

  private :connect
end
