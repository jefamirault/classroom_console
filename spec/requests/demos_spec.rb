require 'rails_helper'

RSpec.describe "Demo reset", type: :request do
  it "is not routable when demo mode is off" do
    expect { Rails.application.routes.recognize_path('/demo/reset', method: :post) }
      .to raise_error(ActionController::RoutingError)
  end
end

RSpec.describe "Demo mode", type: :request do
  context "when on" do
    before do
      allow(DemoMode).to receive(:enabled?).and_return(true)
      Rails.application.reload_routes!
    end

    after do
      allow(DemoMode).to receive(:enabled?).and_call_original
      Rails.application.reload_routes!
    end

    it "signs the visitor in and makes it obvious the app is a demo" do
      get dashboard_path

      expect(response).to have_http_status(:success)
      expect(response.body).to include('<title>Classroom Console (Demo)</title>')
      expect(response.body).to include('id="demoBadge"')
      expect(response.body).to include("You're using a demo.")
      expect(response.body).to include('Reset demo')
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
