require 'rails_helper'

RSpec.describe DemoCopy do
  before do
    Net::HTTP.prepend DemoHttpInterceptor
    allow(DemoMode).to receive(:enabled?).and_return(true)
  end

  def open_copy(ip: '203.0.113.1')
    DemoCopy.open(scenario: 'two_block', ip: ip)
  end

  def build_copy(ip: '203.0.113.1')
    copy = open_copy(ip: ip)
    copy.claim_build!
    copy.build!
    copy
  end

  def bookkeeping_row(**attrs)
    DemoCopy.create!({ token: SecureRandom.hex, schema_name: DemoMode::Schema.generate_name, scenario: 'two_block',
                       status: 'ready', schema_version: DemoMode::Schema.version, last_used_at: Time.current }.merge(attrs))
  end

  it "gives each visitor a separate copy of the database" do
    Course.create!(name: 'Public course', sis_id: 1)
    first = build_copy
    second = build_copy(ip: '203.0.113.2')

    expect(first.reload).to be_ready
    DemoMode::Schema.switch(first.schema_name) do
      expect(Course.pluck(:name)).to contain_exactly('Geometry', 'World Literature')
      Course.create!(name: 'Only in the first copy', sis_id: 2)
    end
    DemoMode::Schema.switch(second.schema_name) do
      expect(Course.pluck(:name)).to contain_exactly('Geometry', 'World Literature')
      expect(DemoRecord.of('on', 'course').count).to eq 2
    end
    expect(Course.pluck(:name)).to eq ['Public course']
    expect(DemoMode::Schema.current).to be_nil
  end

  it "lets only one request build a copy" do
    copy = open_copy
    expect(copy.claim_build!).to be true
    expect(copy.claim_build!).to be false
    expect(copy.reload).to be_building
  end

  it "drops the schema of a copy that fails to build" do
    copy = open_copy
    copy.claim_build!
    allow(DemoMode).to receive(:reset!).and_raise('boom')

    expect { copy.build! }.to raise_error('boom')
    expect(copy.reload).to be_failed
    expect(DemoMode::Schema.all).not_to include(copy.schema_name)
  end

  it "drops expired copies, then the least recently used past the cap" do
    stub_const('DemoCopy::MAX_COPIES', 3)
    bookkeeping_row(last_used_at: 3.hours.ago)
    bookkeeping_row(status: 'building', created_at: 10.minutes.ago)
    bookkeeping_row(schema_version: 1)
    bookkeeping_row(status: 'failed')
    bookkeeping_row(last_used_at: 1.hour.ago)
    recent = bookkeeping_row(last_used_at: 1.minute.ago)
    building = bookkeeping_row(status: 'building')

    DemoCopy.prune!(room_for: 1)
    expect(DemoCopy.all).to contain_exactly(recent, building)
  end

  it "matches the expired scope when checking one copy" do
    copies = [bookkeeping_row(last_used_at: 3.hours.ago), bookkeeping_row(status: 'pending', created_at: 10.minutes.ago),
              bookkeeping_row(schema_version: 1), bookkeeping_row(status: 'failed'), bookkeeping_row,
              bookkeeping_row(status: 'pending')]
    expect(copies.select(&:expired?)).to match_array(DemoCopy.expired.to_a)
    expect(DemoCopy.expired.count).to eq 4
  end

  it "limits how fast copies are started" do
    stub_const('DemoCopy::RATE_LIMITS', { per_ip: [2, 1.hour], overall: [3, 10.minutes] })
    2.times { expect(open_copy).to be_present }
    expect(open_copy).to be_nil
    expect(open_copy(ip: '203.0.113.2')).to be_present
    expect(open_copy(ip: '203.0.113.3')).to be_nil
  end

  it "drops the schema when a copy is discarded, and clears orphaned schemas" do
    copy = bookkeeping_row
    DemoMode::Schema.create(copy.schema_name)
    orphan = DemoMode::Schema.generate_name
    DemoMode::Schema.create(orphan)

    copy.discard!
    expect(DemoMode::Schema.all).to eq [orphan]
    DemoCopy.clear!
    expect(DemoMode::Schema.all).to be_empty
  end

  it "refuses schema names that aren't demo copies" do
    expect { DemoMode::Schema.drop('public') }.to raise_error(ArgumentError)
    expect { DemoMode::Schema.switch('public') {} }.to raise_error(ArgumentError)
  end
end
