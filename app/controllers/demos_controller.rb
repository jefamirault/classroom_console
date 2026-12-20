class DemosController < ApplicationController
  # #start runs before the visitor has a copy of the database (DemoCopySwitcher
  # passes it through in the public schema), so there's no one to sign in yet.
  skip_before_action :sign_in_demo_admin, :authenticate_user!, only: :start
  before_action :require_demo_mode

  # Where DemoCopySwitcher sends visitors without a usable copy. The first
  # visit registers a copy and shows a wait page that comes straight back
  # here; that request builds the copy (a few seconds) and then continues
  # to the page the visitor asked for.
  def start
    copy = DemoCopy.for_cookie(cookies)
    if copy&.expired?
      copy.discard!
      copy = nil
    end
    return open_copy unless copy

    if copy.ready?
      redirect_to return_to
    elsif copy.claim_build!
      build copy
    else
      # Another request is building it.
      render_setup 'Setting up your demo…', 'Building your own copy of the demo school. This takes a few seconds.',
                   refresh: 2
    end
  end

  def reset
    scenario = params[:scenario].presence_in(DemoMode::Scenario::PRESETS.keys) || DemoMode::Scenario::DEFAULT
    # DemoCopySwitcher has pointed this request at the visitor's copy, so only that copy is reset.
    DemoMode.reset!(scenario)
    DemoCopy.for_cookie(cookies)&.update!(scenario: scenario, last_simulated_at: Time.current)
    # The reset removed the visitor's user; sign in the new demo admin.
    session.delete Masquerading::SESSION_KEY
    sign_in :user, DemoMode.admin_user
    flash[:demo] = "Loaded demo scenario: #{DemoMode::Scenario::PRESETS.dig(scenario, :label)}."
    redirect_to dashboard_path
  end

  private

  # The routes are only drawn in demo mode; this is a second line of defense.
  def require_demo_mode
    raise ActionController::RoutingError, 'Not Found' unless demo_mode?
  end

  def open_copy
    # The wait page sets `created`; arriving with it but no cookie means the browser refused the cookie.
    if params[:created]
      return render_setup 'Cookies are off', 'The demo keeps your copy of it with a cookie. Allow cookies for this site, then reload.',
                          status: :bad_request
    end

    copy = DemoCopy.open(scenario: DemoMode::Scenario::DEFAULT, ip: request.remote_ip)
    unless copy
      return render_setup 'The demo is busy', 'Lots of people started a demo just now. Please try again in a few minutes.',
                          status: :too_many_requests
    end

    # Session state (the signed-in user, masquerading) belonged to a previous copy.
    reset_session
    cookies.signed[DemoCopy::COOKIE] = { value: copy.token, httponly: true, same_site: :lax,
                                         secure: request.ssl?, expires: 1.day }
    render_setup 'Setting up your demo…', 'Building your own copy of the demo school. This takes a few seconds.',
                 refresh: 0, created: true
  end

  def build(copy)
    copy.build!
    redirect_to return_to
  rescue StandardError => e
    logger.error "Demo copy #{copy.schema_name} failed to build: #{e.class}: #{e.message}"
    render_setup 'Something went wrong', 'Your copy of the demo failed to build.',
                 status: :internal_server_error, try_again: true
  end

  def render_setup(title, message, status: :ok, refresh: nil, created: false, try_again: false)
    @title = title
    @message = message
    @refresh = refresh
    @next_url = demo_start_path(return_to: return_to, created: created || params[:created] ? 1 : nil)
    @retry_url = demo_start_path(return_to: return_to) if try_again
    render :setup, layout: false, status: status
  end

  # Only paths on this site.
  def return_to
    path = params[:return_to].to_s
    path.start_with?('/') && !path.start_with?('//') && !path.start_with?('/demo/') ? path : dashboard_path
  end
end
