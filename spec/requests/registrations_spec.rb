require 'rails_helper'

# There is no self sign-up: accounts are created by an admin. Signed-in users
# can still edit their own email and password ("My Account").
RSpec.describe 'Registrations', type: :request do
  include Devise::Test::IntegrationHelpers

  describe 'sign-up' do
    it 'draws no Devise sign-up, create or delete routes' do
      routes = Rails.application.routes.routes.map { |r| r.defaults.values_at(:controller, :action).join('#') }
      expect(routes).not_to include('devise/registrations#new', 'devise/registrations#create',
                                    'devise/registrations#destroy', 'devise/registrations#cancel')
    end

    it 'sends a signed-out visitor at /users/sign_up to sign-in' do
      get '/users/sign_up'
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'cannot create an account while signed out' do
      expect {
        post '/users', params: { user: { email: 'stranger@example.com', password: 'password123',
                                         password_confirmation: 'password123' } }
      }.not_to change(User, :count)
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'cannot delete its own account' do
      sign_in FactoryBot.create(:user, login_enabled: true, password: 'password123')
      expect { delete '/users' }.to raise_error(ActionController::RoutingError)
    end
  end

  describe 'My Account' do
    let(:user) { FactoryBot.create(:user, login_enabled: true, password: 'password123') }

    it 'requires sign-in' do
      get '/users/edit'
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'shows the edit page' do
      sign_in user
      get '/users/edit'
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('Cancel my account')
    end

    it 'changes the password with the current one' do
      sign_in user
      put '/users', params: { user: { email: user.email, password: 'newpassword456',
                                      password_confirmation: 'newpassword456',
                                      current_password: 'password123' } }
      expect(user.reload.valid_password?('newpassword456')).to be true
    end

    it 'refuses a change without the current password' do
      sign_in user
      put '/users', params: { user: { email: user.email, password: 'newpassword456',
                                      password_confirmation: 'newpassword456', current_password: 'wrong' } }
      expect(user.reload.valid_password?('password123')).to be true
    end
  end
end
