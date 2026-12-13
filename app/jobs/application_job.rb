class ApplicationJob < ActiveJob::Base
  # Automatically retry jobs that encountered a deadlock
  # retry_on ActiveRecord::Deadlocked

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError

  # Demo Mode: a job runs in the visitor's copy of the database it was
  # enqueued from (see DemoCopy), and is dropped if that copy is gone.
  attr_accessor :demo_schema

  around_perform :in_demo_copy, if: :demo_schema

  def serialize
    self.demo_schema ||= DemoMode::Schema.current if DemoMode.enabled?
    demo_schema ? super.merge('demo_schema' => demo_schema) : super
  end

  def deserialize(job_data)
    super
    self.demo_schema = job_data['demo_schema']
  end

  private

  def in_demo_copy(&block)
    unless DemoCopy.where(schema_name: demo_schema).where.not(status: 'failed').exists?
      logger.info "Skipping #{self.class.name}: demo copy #{demo_schema} no longer exists"
      return
    end
    DemoMode::Schema.switch(demo_schema, &block)
  end
end
