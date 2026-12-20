# One tick of simulated school activity in a visitor's demo copy. Enqueued
# by DemoCopy#visited! while the visitor is using the demo.
class DemoActivityJob < ApplicationJob
  queue_as :default

  def perform
    # Only ever runs in a visitor's copy, never against the public schema.
    return unless DemoMode.enabled? && DemoMode::Schema.current

    DemoMode::Simulator.new.tick!
  end
end
