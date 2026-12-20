require 'rails_helper'

RSpec.describe DemoMode::FakeCanvas do
  include CanvasApiHelper

  before do
    Net::HTTP.prepend DemoHttpInterceptor
    allow(DemoMode).to receive(:enabled?).and_return(true)
    AdminSetting.create!(canvas_path: "https://#{DemoMode::CANVAS_HOST}", account_id: 1)
  end

  it "creates a course and section, then finds the section by SIS id" do
    expect(canvas_api_get('sections/sis_section_id:777').code).to eq '404'

    course = JSON.parse canvas_api_post_response('accounts/1/courses', { course: { name: 'Biology' } }.to_json).body
    section = canvas_api_post "courses/#{course['id']}/sections",
                              { course_section: { name: 'Biology (A)', sis_section_id: 777 } }.to_json

    response = canvas_api_get 'sections/sis_section_id:777'
    expect(response.code).to eq '200'
    expect(JSON.parse(response.body)).to include('id' => section['id'], 'course_id' => course['id'])
  end

  it "refuses a second section with the same SIS id" do
    course = canvas_api_post 'accounts/1/courses', { course: { name: 'Biology' } }.to_json
    body = { course_section: { name: 'Biology (A)', sis_section_id: 777 } }.to_json
    canvas_api_post "courses/#{course['id']}/sections", body
    expect(canvas_api_post("courses/#{course['id']}/sections", body)['errors']).to be_present
  end

  it "pages users with Link headers like Canvas" do
    15.times do |i|
      canvas_api_post 'accounts/1/users', { user: { name: "User #{i}" }, pseudonym: { sis_user_id: i + 1 } }.to_json, quiet: true
    end

    first_page = canvas_api_get 'accounts/1/users', '?page=1&per_page=10'
    expect(first_page['Link']).to include('rel="next"')
    expect(canvas_api_get_paginated('accounts/1/users').map { |u| u['sis_user_id'] }).to eq (1..15).map(&:to_s)
  end

  it "enrolls a user and reports their grade in the section's enrollments" do
    course = canvas_api_post 'accounts/1/courses', { course: { name: 'Biology' } }.to_json
    section = canvas_api_post "courses/#{course['id']}/sections", { course_section: { name: 'A', sis_section_id: 5 } }.to_json
    user = canvas_api_post 'accounts/1/users', { user: { name: 'Ava Chen' }, pseudonym: { sis_user_id: 42 } }.to_json

    body = { enrollment: { user_id: user['id'], type: 'StudentEnrollment', enrollment_state: 'active' } }.to_json
    expect(canvas_api_post_response("sections/#{section['id']}/enrollments", body).code).to eq '200'

    enrollment = canvas_api_get_paginated("sections/#{section['id']}/enrollments").sole
    expect(enrollment).to include('sis_user_id' => '42', 'sis_section_id' => '5')
    expect(enrollment.dig('grades', 'current_score')).to be_between(62, 99)
  end
end
