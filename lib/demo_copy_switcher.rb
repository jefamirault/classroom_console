# Rack middleware, added by config/initializers/demo_mode.rb. In Demo Mode
# each visitor works in their own copy of the database (see DemoCopy). This
# points the request's database connection at the copy named by the
# visitor's cookie, and sends visitors without a usable copy to
# DemosController#start, which builds one.
#
# Lives in lib so it isn't reloaded: the middleware stack keeps this class,
# and it looks up DemoMode and DemoCopy at call time.
class DemoCopySwitcher
  # Requests that run without a copy, in the public schema.
  PASSTHROUGH = %r{\A/(demo/start\z|assets/|favicon\.ico\z|robots\.txt\z|apple-touch-icon)}

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless DemoMode.enabled?

    request = ActionDispatch::Request.new(env)
    if PASSTHROUGH.match?(request.path)
      DemoMode::Schema.leave
      return @app.call(env)
    end

    copy = DemoCopy.for_cookie(request.cookie_jar)
    return start(request) unless copy&.usable?

    copy.visited!
    DemoMode::Schema.enter(copy.schema_name)
    begin
      status, headers, body = @app.call(env)
    rescue Exception # rubocop:disable Lint/RescueException
      DemoMode::Schema.leave
      raise
    end
    # The body may still render after this returns; switch back once it's done.
    [status, headers, Rack::BodyProxy.new(body) { DemoMode::Schema.leave }]
  end

  private

  def start(request)
    return_to = request.get? ? request.fullpath : '/dashboard'
    [302, { 'Location' => "/demo/start?#{{ return_to: return_to }.to_query}", 'Content-Type' => 'text/html' }, []]
  end
end
