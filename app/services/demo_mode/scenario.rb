module DemoMode
  # A mock school, generated deterministically. #seed! writes what the fake
  # OnCampus API serves, plus a few objects that already exist in the fake
  # Canvas so the "detected existing" sync paths run too.
  class Scenario
    DEFAULT = 'small_school'

    # length: 1 = semester course taught in `semester` (1, 2, or :current), 2 = full year.
    # share: fraction of students enrolled. sync: Course#sync_course after load.
    PRESETS = {
      'small_school' => {
        label: 'Small school: 8 courses, 90 students',
        students: 90,
        courses: [
          { title: 'Algebra II', department: 'Mathematics', length: 2, sections: 4, teachers: 2, share: 1.0, sync: true },
          { title: 'Biology', department: 'Science', length: 2, sections: 4, teachers: 2, share: 1.0, sync: true },
          { title: 'English 10', department: 'English', length: 2, sections: 4, teachers: 2, share: 1.0, sync: true },
          { title: 'US History', department: 'History', length: 2, sections: 4, teachers: 2, share: 1.0, sync: false },
          { title: 'Spanish II', department: 'World Languages', length: 2, sections: 2, teachers: 1, share: 0.45, sync: true },
          { title: 'Computer Science', department: 'Mathematics', length: 1, semester: 1, sections: 2, teachers: 1, share: 0.4, sync: true },
          { title: 'Economics', department: 'History', length: 1, semester: 2, sections: 2, teachers: 1, share: 0.4, sync: false },
          { title: 'Studio Art', department: 'Arts', length: 1, semester: 2, sections: 1, teachers: 1, share: 0.2, sync: false },
          { title: 'Latin I', department: 'World Languages', length: 2, sections: 1, teachers: 1, share: 0.1, sync: false, inactive: true }
        ]
      },
      # Issue #4's 2-block school day.
      'two_block' => {
        label: '2-block day: 2 courses, 60 students',
        students: 60,
        courses: [
          { title: 'Geometry', department: 'Mathematics', length: 1, semester: :current, sections: 3, teachers: 2, share: 1.0, sync: true },
          { title: 'World Literature', department: 'English', length: 1, semester: :current, sections: 3, teachers: 2, share: 1.0, sync: true }
        ]
      }
    }.freeze

    FIRST_NAMES = %w[Ava Ben Chloe Diego Elena Felix Grace Hiro Isla Jamal Kira Liam Maya Noah Olivia Priya Quinn Rafael
                     Sofia Theo Uma Victor Wren Xavier Yara Zane Amara Bodhi Clara Dev Esme Finn Gia Hugo Ines Jonah].freeze
    LAST_NAMES = %w[Abbott Brooks Chen Dubois Ellis Fischer Garcia Haddad Ito Jensen Kowalski Lopez Mensah Nguyen Okafor
                    Patel Quinlan Rossi Santos Tanaka Underwood Varga Walsh Xu Yilmaz Zimmer].freeze
    BLOCKS = %w[A B C D E F G].freeze

    attr_reader :name

    def self.options
      PRESETS.map { |key, preset| [preset[:label], key] }
    end

    def initialize(name = DEFAULT, today: Date.current)
      @name = name.to_s
      @preset = PRESETS.fetch(@name) { raise ArgumentError, "Unknown demo scenario: #{name}" }
      @today = today
      @year = today.month >= 7 ? today.year : today.year - 1
      @rng = Random.new(42)
      @next_id = Hash.new { |h, kind| h[kind] = { user: 100_001, course: 2_001, section: 30_001, assignment: 50_001 }[kind] }
      @emails = Set.new
      build
    end

    def school_year_label
      "#{@year} - #{@year + 1}"
    end

    def synced_course_titles
      @preset[:courses].select { |c| c[:sync] }.map { |c| c[:title] }
    end

    def teacher_ids
      @teachers.map { |t| t['UserId'] }
    end

    # Gets a Sync Profile so that page has something to show.
    def profile_teacher_id
      @teachers.first['UserId']
    end

    def counts
      @on.transform_values(&:size)
    end

    def seed!
      @on.each { |kind, rows| rows.each { |data| DemoRecord.add(FakeOnCampus::SYSTEM, kind, data) } }
      @canvas.each { |kind, rows| rows.each { |data| FakeCanvas.insert(kind, data) } }
    end

    private

    def build
      @on = Hash.new { |h, k| h[k] = [] }
      @canvas = Hash.new { |h, k| h[k] = [] }
      @teachers = []
      build_calendar
      students = Array.new(@preset[:students]) { add_user('Student') }
      @preset[:courses].each { |spec| build_course(spec, students) }
      build_existing_canvas_objects(students)
    end

    def build_calendar
      @on['school_year'] << school_year(1, @year - 1)
      @on['school_year'] << school_year(2, @year)
      @durations = {
        1 => duration(101, '1st Semester', Date.new(@year, 9, 1), Date.new(@year + 1, 1, 15)),
        2 => duration(102, '2nd Semester', Date.new(@year + 1, 1, 19), Date.new(@year + 1, 6, 10)),
        # The real ON API reports full-year lead sections in the 1st semester.
        # Section.create_from_json gives the "Full Year" term that semester's id,
        # which collides with the 1st Semester term in Term.refresh_sis_terms.
        # A distinct duration keeps the demo's terms well-formed.
        full_year: duration(103, 'Full Year', Date.new(@year, 9, 1), Date.new(@year + 1, 6, 10))
      }
      @durations.each_value { |d| @on['term'] << d }
    end

    def school_year(id, first_year)
      { 'SchoolYearId' => id, 'SchoolYearLabel' => "#{first_year} - #{first_year + 1}",
        'BeginSchoolYear' => "#{first_year}-08-20", 'EndSchoolYear' => "#{first_year + 1}-06-30",
        'CurrentInd' => first_year == @year }
    end

    def duration(id, name, start_date, end_date)
      { 'DurationId' => id, 'DurationName' => name, 'SchoolYearLabel' => school_year_label,
        'BeginDate' => start_date.strftime('%m/%d/%Y 12:00 AM'), 'EndDate' => end_date.strftime('%m/%d/%Y 11:59 PM') }
    end

    def build_course(spec, students)
      offering_id = next_id(:course)
      @on['course'] << { 'OfferingId' => offering_id, 'CourseTitle' => spec[:title], 'CourseCode' => course_code(spec),
                         'Department' => spec[:department], 'IsActive' => !spec[:inactive], 'CourseLength' => spec[:length] }

      teachers = Array.new(spec[:teachers]) { add_user('Teacher') }
      enrolled = spec[:share] >= 1 ? students : students.sample((students.size * spec[:share]).round, random: @rng)
      lead_duration = spec[:length] == 2 ? @durations[:full_year] : @durations[semester(spec)]

      spec[:sections].times do |i|
        # Teachers split the sections in order, e.g. 3 sections, 2 teachers: A, A, B.
        teacher = teachers[i * teachers.size / spec[:sections]]
        lead = add_section(spec, offering_id, i, lead_duration)
        lead['LeadSectionId'] = lead['Id']
        section_ids = [lead['Id']]
        if spec[:length] == 2
          # ON lists a full-year class twice; sync ignores the non-lead copy.
          twin = add_section(spec, offering_id, i, @durations[2])
          twin['LeadSectionId'] = lead['Id']
          section_ids << twin['Id']
        end
        section_ids.each { |id| @on['teacher_section'] << { 'UserId' => teacher['UserId'], 'SectionId' => id } }

        enrolled.each_with_index do |student, n|
          next unless n % spec[:sections] == i
          @on['enrollment'] << { 'SectionId' => lead['Id'], 'UserId' => student['UserId'],
                                 'Name' => "#{student['FirstName']} #{student['LastName']}" }
        end
        add_assignments(lead, opt_in: spec[:sync] && i.even?)
      end
    end

    def add_section(spec, offering_id, index, duration)
      section = { 'Id' => next_id(:section), 'OfferingId' => offering_id, 'CourseTitle' => spec[:title],
                  'Name' => "#{spec[:title]} (#{BLOCKS[index]})", 'SectionIdentifier' => BLOCKS[index],
                  'CourseCode' => course_code(spec),
                  'Duration' => { 'Id' => duration['DurationId'], 'DurationId' => duration['DurationId'],
                                  'Name' => duration['DurationName'], 'SchoolYearLabel' => school_year_label } }
      @on['section'] << section
      section
    end

    # A "Canvas Grade" assignment opts a section in to grade passback (Section#sync_sis_assignments).
    def add_assignments(section, opt_in:)
      types = ['Homework']
      types << 'Canvas Grade' if opt_in
      types.each do |type|
        @on['assignment'] << { 'AssignmentId' => next_id(:assignment), 'LeadSectionId' => section['Id'],
                               'AssignmentType' => type, 'Description' => type == 'Canvas Grade' ? 'Canvas Grade' : 'Problem Set 1' }
      end
    end

    def add_user(role)
      first = FIRST_NAMES.sample(random: @rng)
      last = LAST_NAMES.sample(random: @rng)
      user = { 'UserId' => next_id(:user), 'FirstName' => first, 'LastName' => last,
               'Email' => unique_email(first, last), 'Role' => role }
      @on['user'] << user
      @teachers << user if role == 'Teacher'
      user
    end

    def unique_email(first, last)
      base = "#{first}.#{last}".downcase
      email = "#{base}@demo.example"
      n = 1
      email = "#{base}#{n += 1}@demo.example" while @emails.include?(email)
      @emails << email
      email
    end

    # Some objects already exist in Canvas before the first sync, so sync
    # detects them instead of creating them: the fall term and a few users.
    def build_existing_canvas_objects(students)
      @canvas['term'] << { 'name' => "#{school_year_label} 1st Semester", 'workflow_state' => 'active' }
      (students.each_slice(8).map(&:first) + [@teachers.first]).each do |user|
        @canvas['user'] << { 'name' => "#{user['FirstName']} #{user['LastName']}", 'sis_user_id' => user['UserId'].to_s,
                             'login_id' => user['Email'] }
      end
    end

    # Keeps a scenario's semester courses in progress whenever the demo is loaded.
    def semester(spec)
      return spec[:semester] unless spec[:semester] == :current
      @today <= Date.new(@year + 1, 1, 15) ? 1 : 2
    end

    def course_code(spec)
      spec[:title].upcase.gsub(/[^A-Z0-9]/, '')[0, 6]
    end

    def next_id(kind)
      id = @next_id[kind]
      @next_id[kind] += 1
      id
    end
  end
end
