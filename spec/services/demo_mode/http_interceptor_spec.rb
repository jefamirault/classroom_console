require 'rails_helper'

RSpec.describe DemoHttpInterceptor do
  include OnApiHelper
  include OneRosterApiHelper

  before do
    # Prepending is permanent, but the interceptor passes through when demo mode is off.
    Net::HTTP.prepend DemoHttpInterceptor
    allow(DemoMode).to receive(:enabled?).and_return(true)
    AdminSetting.create!(on_api_path: "https://#{DemoMode::ON_API_HOST}/api",
                         oneroster_api_path: "https://#{DemoMode::ONEROSTER_HOST}/token")
  end

  it "blocks requests to any host that isn't a demo API" do
    expect { Net::HTTP.get(URI('https://example.com/')) }.to raise_error(DemoMode::OutboundRequestBlocked)
    expect { Net::HTTP.start('example.com', 443, use_ssl: true) { } }.to raise_error(DemoMode::OutboundRequestBlocked)
  end

  it "answers the ON API in process" do
    response = on_authenticate
    expect(response.code).to eq '200'
    expect(JSON.parse(response.body)['Token']).to start_with 'demo-'
  end

  it "answers the OneRoster token endpoint in process" do
    response = oneroster_authenticate
    expect(response.code).to eq '200'
    expect(JSON.parse(response.body)).to include('token_type' => 'Bearer', 'expires_in' => 3600)
  end

  it "returns 404 for routes the fake API doesn't know" do
    expect(on_api_get('nonexistent/route').code).to eq '404'
  end
end
