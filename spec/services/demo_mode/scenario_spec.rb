require 'rails_helper'

RSpec.describe DemoMode::Scenario do
  let(:today) { Date.new(2026, 10, 11) }

  it "builds issue #4's 2-block school day" do
    scenario = described_class.new('two_block', today: today)
    scenario.seed!
    on = ->(kind) { DemoRecord.of('on', kind).map(&:data) }

    expect(on['course'].size).to eq 2
    expect(on['section'].size).to eq 6
    expect(on['user'].count { |u| u['Role'] == 'Student' }).to eq 60
    expect(on['user'].count { |u| u['Role'] == 'Teacher' }).to eq 4

    # Every student is in one section of each course, 20 to a section.
    enrollments = on['enrollment']
    expect(enrollments.size).to eq 120
    expect(enrollments.group_by { |e| e['SectionId'] }.values.map(&:size)).to all(eq 20)

    # Each course has one teacher with 2 sections and one with 1.
    sections_by_course = on['section'].group_by { |s| s['OfferingId'] }.transform_values { |s| s.map { |x| x['Id'] } }
    sections_by_course.each_value do |ids|
      per_teacher = on['teacher_section'].select { |t| ids.include?(t['SectionId']) }.group_by { |t| t['UserId'] }
      expect(per_teacher.values.map(&:size).sort).to eq [1, 2]
    end
  end

  it "is deterministic" do
    a = described_class.new('small_school', today: today)
    b = described_class.new('small_school', today: today)
    expect(a.counts).to eq b.counts
    expect(a.teacher_ids).to eq b.teacher_ids
    expect(a.school_year_label).to eq '2026 - 2027'
  end

  it "rejects unknown scenarios" do
    expect { described_class.new('nope') }.to raise_error(ArgumentError)
  end
end
