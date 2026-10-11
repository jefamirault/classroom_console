class ApplicationController < ActionController::Base
  include Masquerading

  # Demo Mode is public: every visitor is signed in as the demo admin.
  prepend_before_action :sign_in_demo_admin, if: :demo_mode?
  before_action :authenticate_user!

  helper_method :demo_mode?

  private

  def demo_mode?
    DemoMode.enabled?
  end

  def sign_in_demo_admin
    sign_in :user, DemoMode.admin_user unless user_signed_in?
  end
end
