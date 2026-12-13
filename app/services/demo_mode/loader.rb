module DemoMode
  # Wipes the database and rebuilds it from a Scenario by running the real
  # sync code against the fake APIs, so the demo starts with the Events, Logs
  # and grade history a school would have after its first sync.
  class Loader
    # demo_copies is DemoCopy's bookkeeping, in the public schema.
    KEEP_TABLES = %w[schema_migrations ar_internal_metadata demo_copies].freeze

    def initialize(scenario)
      @scenario = scenario
    end

    def load!
      # One transaction, so a failed load leaves the previous demo intact.
      ActiveRecord::Base.transaction do
        truncate_tables
        configure_settings
        @scenario.seed!
        DemoMode.admin_user
        sync
      end
    end

    private

    def truncate_tables
      connection = ActiveRecord::Base.connection
      connection.truncate_tables(*(connection.tables - KEEP_TABLES))
    end

    def configure_settings
      AdminSetting.create!(
        canvas_path: "https://#{CANVAS_HOST}", canvas_access_token: 'demo-canvas-token',
        on_api_path: "https://#{ON_API_HOST}/api", on_api_username: 'demo',
        on_api_key: 'demo-key', on_api_secret: 'demo-secret',
        oneroster_api_path: "https://#{ONEROSTER_HOST}/token", oneroster_key: 'demo-key',
        oneroster_secret: 'demo-secret', oneroster_scope: 'roster-core.readonly',
        account_id: FakeCanvas::ACCOUNT_ID, sis_level_num: 1,
        # Interpolated into ON API query strings unescaped, so store it encoded.
        sis_school_year: ERB::Util.url_encode(@scenario.school_year_label),
        allow_on_api_read: true, allow_on_api_write: true,
        allow_canvas_api_read: true, allow_canvas_api_write: true
      )
    end

    def sync
      Course.full_sync
      Course.where(name: @scenario.synced_course_titles).update_all(sync_course: true)
      synced_sections.each(&:sync_sis_assignments)
      User.where(sis_id: @scenario.teacher_ids).each do |teacher|
        SyncTeacherEnrollmentsJob.perform_now(user_id: teacher.id)
      end
      Course.sync_canvas_courses
      Course.where(sync_course: true).each(&:enroll_users_in_canvas)
      # Pull Canvas grades: records GradeChanges and posts opted-in grades to ON.
      synced_sections.has_canvas_id.each(&:sync_canvas_enrollments)
      create_sync_profile
    end

    def synced_sections
      Section.joins(:course).where(courses: { sync_course: true })
    end

    def create_sync_profile
      teacher = User.find_by!(sis_id: @scenario.profile_teacher_id)
      school_year = SchoolYear.find_by!(name: @scenario.school_year_label)
      profile = SyncProfile.create!(user: teacher, school_year: school_year)
      profile.generate_subscriptions.each(&:enable_all!)
    end
  end
end
