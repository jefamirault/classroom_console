require 'rails_helper'

RSpec.describe DemoMode, '.reset!' do
  it "refuses to wipe the database unless demo mode is on" do
    allow(DemoMode).to receive(:enabled?).and_return(false)
    Course.create!(name: 'Real course', sis_id: 1)
    expect { DemoMode.reset! }.to raise_error(DemoMode::Disabled)
    expect(Course.count).to eq 1
  end

  context "with demo mode on" do
    before do
      Net::HTTP.prepend DemoHttpInterceptor
      allow(DemoMode).to receive(:enabled?).and_return(true)
    end

    it "replaces the database with a synced copy of the scenario" do
      Course.create!(name: 'Leftover', sis_id: 1)
      DemoMode.reset!('two_block')

      expect(Course.pluck(:name)).to contain_exactly('Geometry', 'World Literature')
      expect(Section.count).to eq 6
      expect(Section.has_canvas_id.count).to eq 6
      expect(Enrollment.student.count).to eq 120
      expect(Enrollment.teacher.count).to eq 6
      expect(Enrollment.where(enrolled_in_canvas: true).count).to eq 126
      expect(Enrollment.student.where.not(grade: nil).count).to eq 120
      expect(Event.count).to be > 0
      expect(SyncProfile.count).to eq 1
      expect(User.find_by(email: DemoMode::ADMIN_EMAIL)).to be_login_enabled

      # Opted-in sections post their grades back to the fake ON API.
      expect(DemoRecord.of('on', 'assignment_grade')).to exist
    end
  end
end
