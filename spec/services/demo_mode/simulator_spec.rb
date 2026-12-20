require 'rails_helper'

RSpec.describe DemoMode::Simulator do
  before do
    Net::HTTP.prepend DemoHttpInterceptor
    allow(DemoMode).to receive(:enabled?).and_return(true)
    DemoMode.reset!('two_block')
  end

  let(:simulator) { described_class.new(random: Random.new(7)) }

  it "has teachers change Canvas grades, which sync pulls in" do
    expect { simulator.tick!(transfer: false, fault: false) }.to change(GradeChange, :count).by_at_least(2)
  end

  it "enrolls a transfer student, whom sync carries into Canvas" do
    result = simulator.tick!(transfer: true, fault: false)
    student = User.where.not(sis_id: nil).order(:sis_id).last

    expect(result[:transferred]).not_to be_empty
    expect(student.email).to end_with('@demo.example')
    expect(student.canvas_id).to be_present
    expect(student.enrollments.map(&:section)).to match_array(result[:transferred])
    expect(student.enrollments.map(&:enrolled_in_canvas)).to all(be true)
    expect(Event.where(label: 'Sync SIS Enrollments').last.description).to start_with('Detected')
  end

  it "fails one Canvas request, and sync quarantines that section" do
    section = simulator.tick!(transfer: false, fault: true)[:faulted].first

    expect(section.reload).to be_quarantined
    expect(Event.where('description LIKE ?', '%has been quarantined%')).to exist
    expect(DemoRecord.of('canvas', 'fault')).to be_empty
    # One quarantine at a time.
    expect(simulator.tick!(transfer: false, fault: true)[:faulted]).to be_empty
  end
end
