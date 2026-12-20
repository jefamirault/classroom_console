require 'rails_helper'

RSpec.describe "Demo reset", type: :request do
  it "is not routable when demo mode is off" do
    expect { Rails.application.routes.recognize_path('/demo/reset', method: :post) }
      .to raise_error(ActionController::RoutingError)
    expect { Rails.application.routes.recognize_path('/demo/start') }
      .to raise_error(ActionController::RoutingError)
  end
end

RSpec.describe "Demo mode", type: :request do
  context "when on" do
    before do
      Net::HTTP.prepend DemoHttpInterceptor
      allow(DemoMode).to receive(:enabled?).and_return(true)
      stub_const('DemoMode::Scenario::DEFAULT', 'two_block')
      Rails.application.reload_routes!
    end

    after do
      allow(DemoMode).to receive(:enabled?).and_call_original
      Rails.application.reload_routes!
    end

    # What a browser does on a first visit: get sent to /demo/start, which
    # registers a copy and shows a wait page that refreshes to build it.
    def start_demo(session = self)
      session.get dashboard_path
      session.follow_redirect!
      session.get demo_start_path(return_to: dashboard_path, created: 1)
      session.follow_redirect!
      DemoCopy.order(:id).last
    end

    it "builds the visitor their own copy, then shows the page they asked for" do
      get dashboard_path
      expect(response).to redirect_to('/demo/start?return_to=%2Fdashboard')

      follow_redirect!
      expect(response.body).to include('Setting up your demo')
      expect(response.body).to include('http-equiv="refresh"')
      copy = DemoCopy.last
      expect(copy).to be_pending

      get demo_start_path(return_to: dashboard_path, created: 1)
      expect(response).to redirect_to(dashboard_path)
      expect(copy.reload).to be_ready

      follow_redirect!
      expect(response).to have_http_status(:success)
      expect(response.body).to include('<title>Classroom Console (Demo)</title>')
      expect(response.body).to include('id="demoBadge"')
      expect(response.body).to include("You're using a demo.")
      expect(response.body).to include('Reset demo')
      # The connection goes back to the public schema after each request.
      expect(DemoMode::Schema.current).to be_nil
    end

    it "keeps each visitor's copy separate" do
      alice = open_session
      bob = open_session
      alice_copy = start_demo(alice)
      bob_copy = start_demo(bob)
      expect(alice_copy).not_to eq bob_copy

      DemoMode::Schema.switch(alice_copy.schema_name) { Course.find_by!(name: 'Geometry').update!(name: 'Topology') }

      alice.get courses_path
      expect(alice.response.body).to include('Topology')
      bob.get courses_path
      expect(bob.response.body).to include('Geometry')
      expect(bob.response.body).not_to include('Topology')
    end

    it "resets only the visitor's copy" do
      alice = open_session
      bob = open_session
      alice_copy = start_demo(alice)
      bob_copy = start_demo(bob)
      [alice_copy, bob_copy].each do |copy|
        DemoMode::Schema.switch(copy.schema_name) { Course.create!(name: 'Added', sis_id: 9) }
      end

      alice.post demo_reset_path, params: { scenario: 'two_block' }
      expect(alice.response.location).to eq dashboard_url
      DemoMode::Schema.switch(alice_copy.schema_name) { expect(Course.where(name: 'Added')).not_to exist }
      DemoMode::Schema.switch(bob_copy.schema_name) { expect(Course.where(name: 'Added')).to exist }
    end

    it "replaces a copy left idle too long" do
      copy = start_demo
      copy.update_columns(last_used_at: 3.hours.ago)

      get courses_path
      expect(response).to redirect_to('/demo/start?return_to=%2Fcourses')
      follow_redirect!
      expect(response.body).to include('Setting up your demo')
      expect(DemoCopy.exists?(copy.id)).to be false
      expect(DemoMode::Schema.all).not_to include(copy.schema_name)
    end

    it "turns visitors away when too many copies were started recently" do
      stub_const('DemoCopy::RATE_LIMITS', { per_ip: [1, 1.hour], overall: [30, 10.minutes] })
      open_session.get demo_start_path

      get demo_start_path
      expect(response).to have_http_status(:too_many_requests)
      expect(response.body).to include('The demo is busy')
    end

    it "explains when the browser won't keep the cookie" do
      get demo_start_path(created: 1)
      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include('Cookies are off')
    end

    it "only returns visitors to paths on this site" do
      start_demo
      get demo_start_path(return_to: '//evil.example/')
      expect(response).to redirect_to(dashboard_path)
    end
  end

  context "when off" do
    it "requires login and shows no demo markers" do
      get dashboard_path
      expect(response).to redirect_to(new_user_session_path)

      sign_in FactoryBot.create(:user, login_enabled: true, password: 'password123')
      get dashboard_path
      expect(response.body).not_to include('demoBadge')
      expect(response.body).not_to include("You're using a demo.")
    end
  end

  include Devise::Test::IntegrationHelpers
end
