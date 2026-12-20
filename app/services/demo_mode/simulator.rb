module DemoMode
  # Ongoing activity in a demo copy, so the demo behaves like a school in the
  # middle of a term instead of a snapshot. Each tick changes what the fake
  # APIs serve (teachers enter grades in Canvas, a student transfers in
  # through OnCampus, Canvas now and then fails a request), then runs the
  # real sync code on what changed, as the 10-minute heartbeat
  # (SyncCanvasEnrollmentsJob) would. The Events, GradeChanges and
  # Quarantines that follow come from real code paths.
  #
  # Drops aren't simulated: sync doesn't remove enrollments that disappear
  # from OnCampus, so a drop would never show up.
  class Simulator
    GRADE_CHANGES = 2..6
    TRANSFER_CHANCE = 0.3
    FAULT_CHANCE = 0.1
    # Courses a transfer student joins.
    TRANSFER_COURSES = 1..2

    def initialize(random: Random.new)
      @random = random
    end

    # Returns the sections each kind of activity touched.
    def tick!(transfer: chance?(TRANSFER_CHANCE), fault: chance?(FAULT_CHANCE))
      sections = live_sections
      return {} if sections.empty?

      result = {
        graded: change_grades(sections),
        transferred: transfer ? transfer_student(sections) : [],
        faulted: fault && !section_quarantined? ? [inject_fault(sections)] : []
      }
      sync(result)
      result
    end

    private

    def chance?(probability)
      @random.rand < probability
    end

    # Sections whose rosters and grades sync with Canvas right now.
    def live_sections
      Section.joins(:course).where(courses: { sync_course: true }).has_canvas_id.includes(:term, :quarantine)
             .reject { |section| section.quarantined? || section.term.ended? }
    end

    # Teachers grade: a few students' Canvas scores move, mostly up.
    def change_grades(sections)
      by_canvas_id = sections.index_by { |section| section.canvas_id.to_s }
      enrollments = DemoRecord.of(FakeCanvas::SYSTEM, 'enrollment').with_data('type', 'StudentEnrollment')
                              .where("data->>'course_section_id' IN (?)", by_canvas_id.keys).to_a
      enrollments.sample(@random.rand(GRADE_CHANGES), random: @random).map do |record|
        data = record.data.deep_dup
        score = data.dig('grades', 'current_score') || 80.0
        delta = @random.rand(1.0..6.0) * (chance?(0.6) ? 1 : -1)
        data['grades'] = { 'current_score' => (score + delta).clamp(40.0, 100.0).round(1) }
        record.update!(data: data)
        by_canvas_id[data['course_section_id'].to_s]
      end.uniq
    end

    # A new student appears in OnCampus, enrolled in a section of one or two courses.
    def transfer_student(sections)
      users = DemoRecord.of(FakeOnCampus::SYSTEM, 'user')
      user_id = users.maximum(Arel.sql("(data->>'UserId')::int")).to_i + 1
      first = Scenario::FIRST_NAMES.sample(random: @random)
      last = Scenario::LAST_NAMES.sample(random: @random)
      name = "#{first} #{last}"
      DemoRecord.add(FakeOnCampus::SYSTEM, 'user',
                     'UserId' => user_id, 'FirstName' => first, 'LastName' => last, 'Role' => 'Student',
                     'Email' => "#{first}.#{last}.#{user_id}@demo.example".downcase)

      courses = sections.group_by(&:course_id).values
      courses.sample(@random.rand(TRANSFER_COURSES), random: @random).map do |course_sections|
        section = course_sections.sample(random: @random)
        DemoRecord.add(FakeOnCampus::SYSTEM, 'enrollment', 'SectionId' => section.sis_id, 'UserId' => user_id, 'Name' => name)
        section
      end
    end

    # Canvas fails the next roster request for one section. Sync quarantines
    # the section, which stays out of sync until someone lifts the quarantine.
    # One quarantine at a time, so the demo doesn't wear down.
    def inject_fault(sections)
      section = sections.sample(random: @random)
      DemoRecord.add(FakeCanvas::SYSTEM, 'fault', 'method' => 'GET', 'path' => "/sections/#{section.canvas_id}/enrollments")
      section
    end

    def section_quarantined?
      Quarantine.where(quarantinable_type: 'Section')
                .merge(Quarantine.where(end: nil).or(Quarantine.where('quarantines.end > ?', Time.current))).exists?
    end

    def sync(result)
      if result[:transferred].any?
        User.sync_sis_users
        result[:transferred].map(&:course).uniq.each(&:sync_sis_enrollments)
        User.sync_canvas_users
      end
      result.values.flatten.uniq.each do |section|
        # Pulls grades (and posts opted-in ones to OnCampus) and adds new students to Canvas.
        section.enroll_users_in_canvas
      rescue StandardError => e
        # Expected for a faulted section: sync has already logged an Event and quarantined it.
        Rails.logger.info "Demo activity: #{section} failed to sync: #{e.message}"
      end
    end
  end
end
