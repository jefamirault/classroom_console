module DemoMode
  # Base for the in-process fake APIs. Subclasses set SYSTEM (their
  # DemoRecord namespace) and PREFIX (the path prefix of the real API), then
  # declare routes whose actions return #ok or #error responses.
  class FakeApi
    class_attribute :routes, default: []

    def self.route(verb, pattern, action)
      self.routes += [[verb, pattern, action]]
    end

    def initialize(request)
      @request = request
      path, query = request.path.split('?', 2)
      # The helpers build URLs with doubled and trailing slashes; real servers ignore them.
      @path = path.squeeze('/').delete_prefix(self.class::PREFIX).chomp('/')
      @params = Rack::Utils.parse_query(query.to_s)
    end

    def response
      return fault_response if fault
      routes.each do |verb, pattern, action|
        next unless verb == @request.method
        match = pattern.match(@path)
        return send(action, *match.captures) if match
      end
      error 404, "No demo route for #{@request.method} #{@path}"
    end

    private

    def body
      @body ||= @request.body.present? ? JSON.parse(@request.body) : {}
    rescue JSON::ParserError
      @body = {}
    end

    # A failure DemoMode::Simulator injected for the next request to this path.
    def fault
      @fault ||= records('fault').with_data('method', @request.method).with_data('path', @path).first
    end

    def fault_response
      fault.destroy!
      not_found
    end

    def records(kind)
      DemoRecord.of(self.class::SYSTEM, kind)
    end

    def ok(payload, headers = {})
      FakeResponse.build(200, payload, headers)
    end

    def error(status, message)
      FakeResponse.build(status, { errors: [{ message: message }] })
    end

    def not_found
      error 404, 'The specified resource does not exist.'
    end
  end
end
