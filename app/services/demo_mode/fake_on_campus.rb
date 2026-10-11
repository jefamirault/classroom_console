module DemoMode
  # Simulated Blackbaud OnCampus (ON) API: the endpoints OnApiHelper callers
  # use. Records are seeded by DemoMode::Scenario.
  class FakeOnCampus < FakeApi
    SYSTEM = 'on'
    PREFIX = '/api'
    ROLES = [{ 'RoleId' => 29906, 'RoleName' => 'Student' }, { 'RoleId' => 29907, 'RoleName' => 'Teacher' }].freeze

    route 'POST', %r{\A/authentication/login\z},             :login
    route 'GET',  %r{\A/schoolinfo/allschoolyears\z},        :school_years
    route 'GET',  %r{\A/schoolinfo/term\z},                  :terms
    route 'GET',  %r{\A/academics/course\z},                 :courses
    route 'GET',  %r{\A/academics/section\z},                :sections
    route 'GET',  %r{\A/academics/enrollment\z},             :enrollments
    route 'GET',  %r{\A/academics/teachersection\z}i,        :teacher_sections
    route 'GET',  %r{\A/academics/assignment\z},             :assignments
    route 'GET',  %r{\A/academics/assignmentgrade\z}i,       :assignment_grades
    route 'POST', %r{\A/academics/assignmentgrade\z}i,       :post_assignment_grade
    route 'GET',  %r{\A/academics/department\z},             :departments
    route 'GET',  %r{\A/role/listall\z}i,                    :roles
    route 'GET',  %r{\A/user/all\z},                         :users
    route 'GET',  %r{\A/user/relationshipsettings/(\d+)\z},  :relationships
    route 'GET',  %r{\A/user/(\d+)\z},                       :user

    private

    def login
      ok 'Token' => "demo-#{SecureRandom.hex(16)}"
    end

    def school_years
      ok records('school_year').map(&:data)
    end

    def terms
      ok records('term').with_data('SchoolYearLabel', @params['schoolYear']).map(&:data)
    end

    def courses
      ok records('course').map(&:data)
    end

    def sections
      ok records('section').where("data->'Duration'->>'SchoolYearLabel' = ?", @params['schoolYear'].to_s).map(&:data)
    end

    def enrollments
      ok records('enrollment').with_data('SectionId', @params['sectionID']).map(&:data)
    end

    def teacher_sections
      section_ids = records('teacher_section').with_data('UserId', @params['userID']).map { |r| r.data['SectionId'].to_s }
      ok records('section').where("data->>'Id' IN (?)", section_ids)
                           .where("data->'Duration'->>'SchoolYearLabel' = ?", @params['schoolYear'].to_s)
                           .map(&:data)
    end

    def assignments
      ok records('assignment').with_data('LeadSectionId', @params['leadSectionId']).map(&:data)
    end

    def assignment_grades
      ok records('assignment_grade').with_data('AssignmentId', @params['assignmentId'])
                                    .with_data('SectionId', @params['sectionId']).map(&:data)
    end

    # Enrollment#post_grade lands here; the latest grade per student wins.
    def post_assignment_grade
      grade = body.slice('GradebookGrade', 'StudentUserId', 'AssignmentId', 'SectionId')
      existing = records('assignment_grade').with_data('AssignmentId', grade['AssignmentId'])
                                            .with_data('SectionId', grade['SectionId'])
                                            .with_data('StudentUserId', grade['StudentUserId']).first
      existing ? existing.update!(data: grade) : DemoRecord.add(SYSTEM, 'assignment_grade', grade)
      ok grade
    end

    def departments
      ok records('course').map { |c| c.data['Department'] }.uniq.compact.each_with_index.map { |name, i|
        { 'DepartmentId' => i + 1, 'DepartmentName' => name }
      }
    end

    def roles
      ok ROLES
    end

    def users
      start_row = [@params['startrow'].to_i, 1].max
      end_row = [@params['endrow'].to_i, start_row].max
      ok records('user').offset(start_row - 1).limit(end_row - start_row + 1).map(&:data)
    end

    def relationships(_user_id)
      ok []
    end

    def user(id)
      record = records('user').with_data('UserId', id).first
      record ? ok(record.data) : not_found
    end
  end
end
