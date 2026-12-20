module DemoMode
  # Builds a real Net::HTTPResponse, since callers read .code, .body and
  # headers like 'Link' and 'Status' from it.
  module FakeResponse
    MESSAGES = {
      200 => 'OK', 400 => 'Bad Request', 401 => 'Unauthorized',
      404 => 'Not Found', 500 => 'Internal Server Error'
    }.freeze

    def self.build(status, payload, headers = {})
      message = MESSAGES.fetch(status)
      response = Net::HTTPResponse::CODE_TO_OBJ[status.to_s].new('1.1', status.to_s, message)
      response.instance_variable_set(:@body, payload.is_a?(String) ? payload : payload.to_json)
      response.instance_variable_set(:@read, true)
      response['Content-Type'] = 'application/json'
      response['Status'] = "#{status} #{message}"
      headers.each { |name, value| response[name] = value }
      response
    end
  end
end
