module DemoMode
  # Hands an intercepted request to the fake API for its host.
  module Router
    def self.api_for(host)
      case host
      when CANVAS_HOST then FakeCanvas
      when ON_API_HOST then FakeOnCampus
      when ONEROSTER_HOST then FakeOneRoster
      end
    end

    def self.handles?(host)
      api_for(host).present?
    end

    def self.call(host, request)
      api = api_for(host) or raise OutboundRequestBlocked, "Demo mode blocks requests to #{host}"
      api.new(request).response
    end
  end
end
