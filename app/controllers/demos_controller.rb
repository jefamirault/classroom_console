class DemosController < ApplicationController
  before_action :require_demo_mode

  def reset
    scenario = params[:scenario].presence_in(DemoMode::Scenario::PRESETS.keys) || DemoMode::Scenario::DEFAULT
    DemoMode.reset!(scenario)
    # The reset removed the visitor's user; sign in the new demo admin.
    session.delete Masquerading::SESSION_KEY
    sign_in :user, DemoMode.admin_user
    flash[:demo] = "Loaded demo scenario: #{DemoMode::Scenario::PRESETS.dig(scenario, :label)}."
    redirect_to dashboard_path
  end

  private

  # The route is only drawn in demo mode; this is a second line of defense.
  def require_demo_mode
    raise ActionController::RoutingError, 'Not Found' unless demo_mode?
  end
end
