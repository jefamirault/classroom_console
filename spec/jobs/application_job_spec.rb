require 'rails_helper'

RSpec.describe ApplicationJob, 'in Demo Mode' do
  include ActiveJob::TestHelper

  let(:ran_in) { [] }

  before do
    allow(DemoMode).to receive(:enabled?).and_return(true)
    log = ran_in
    stub_const('DemoProbeJob', Class.new(ApplicationJob) { define_method(:perform) { log << DemoMode::Schema.current } })
  end

  def demo_copy
    copy = DemoCopy.create!(token: SecureRandom.hex, schema_name: DemoMode::Schema.generate_name, scenario: 'two_block',
                            status: 'ready', schema_version: DemoMode::Schema.version, last_used_at: Time.current)
    DemoMode::Schema.create(copy.schema_name)
    copy
  end

  it "runs a job in the copy it was enqueued from" do
    copy = demo_copy
    DemoMode::Schema.switch(copy.schema_name) { DemoProbeJob.perform_later }

    expect(DemoMode::Schema.current).to be_nil
    perform_enqueued_jobs
    expect(ran_in).to eq [copy.schema_name]
    expect(DemoMode::Schema.current).to be_nil
  end

  it "drops a job whose copy is gone" do
    copy = demo_copy
    DemoMode::Schema.switch(copy.schema_name) { DemoProbeJob.perform_later }
    copy.discard!

    perform_enqueued_jobs
    expect(ran_in).to be_empty
  end

  it "runs a job enqueued outside a copy where it is" do
    DemoProbeJob.perform_later
    perform_enqueued_jobs
    expect(ran_in).to eq [nil]
  end
end
