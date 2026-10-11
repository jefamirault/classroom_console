module DemoMode
  # Simulated OneRoster OAuth 2.0 token endpoint (OneRosterApiHelper#oneroster_authenticate).
  class FakeOneRoster < FakeApi
    SYSTEM = 'oneroster'
    PREFIX = ''

    route 'POST', %r{\A/token\z}, :token

    private

    def token
      params = Rack::Utils.parse_query(@request.body.to_s)
      return error 400, 'unsupported_grant_type' unless params['grant_type'] == 'client_credentials'

      ok 'access_token' => "demo-#{SecureRandom.hex(16)}", 'token_type' => 'Bearer', 'expires_in' => 3600,
         'scope' => params['scope'].to_s
    end
  end
end
