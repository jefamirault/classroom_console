module DemoMode
  # Simulated Canvas LMS REST API: the endpoints CanvasApiHelper callers use.
  # Object ids are DemoRecord ids.
  class FakeCanvas < FakeApi
    SYSTEM = 'canvas'
    PREFIX = '/api/v1'
    ACCOUNT_ID = 1
    ROLES = %w[StudentEnrollment TeacherEnrollment TaEnrollment DesignerEnrollment ObserverEnrollment AccountAdmin].freeze

    route 'GET',    %r{\A/accounts\z},                        :accounts
    route 'GET',    %r{\A/accounts/\d+/terms\z},              :terms
    route 'POST',   %r{\A/accounts/\d+/terms\z},              :create_term
    route 'GET',    %r{\A/accounts/\d+/courses\z},            :courses
    route 'POST',   %r{\A/accounts/\d+/courses\z},            :create_course
    route 'GET',    %r{\A/accounts/\d+/users\z},              :users
    route 'POST',   %r{\A/accounts/\d+/users\z},              :create_user
    route 'GET',    %r{\A/accounts/\d+/roles\z},              :roles
    route 'GET',    %r{\A/courses/(\d+)\z},                   :course
    route 'DELETE', %r{\A/courses/(\d+)\z},                   :delete_course
    route 'POST',   %r{\A/courses/(\d+)/sections\z},          :create_section
    route 'GET',    %r{\A/sections/sis_section_id:([^/]+)\z}, :section_by_sis_id
    route 'GET',    %r{\A/sections/(\d+)\z},                  :section
    route 'PUT',    %r{\A/sections/(\d+)\z},                  :update_section
    route 'GET',    %r{\A/sections/(\d+)/enrollments\z},      :enrollments
    route 'POST',   %r{\A/sections/(\d+)/enrollments\z},      :create_enrollment

    # Adds an object the way Canvas would, with its id set from the row.
    def self.insert(kind, data)
      record = DemoRecord.add(SYSTEM, kind, data)
      record.update!(data: record.data.merge('id' => record.id))
      record
    end

    private

    def accounts
      ok [{ 'id' => ACCOUNT_ID, 'name' => 'Demo School', 'workflow_state' => 'active' }]
    end

    def terms
      ok 'enrollment_terms' => records('term').map(&:data)
    end

    def create_term
      attrs = body['enrollment_term'] || {}
      ok insert('term', 'name' => attrs['name'], 'start_at' => attrs['start_at'], 'end_at' => attrs['end_at'],
                        'workflow_state' => 'active')
    end

    def courses
      ok records('course').map(&:data)
    end

    def create_course
      attrs = body['course'] || {}
      ok insert('course', 'name' => attrs['name'], 'course_code' => attrs['course_code'],
                          'enrollment_term_id' => attrs['term_id'], 'account_id' => ACCOUNT_ID,
                          'workflow_state' => 'unpublished')
    end

    def users
      paginate records('user').map(&:data)
    end

    def create_user
      sis_user_id = body.dig('pseudonym', 'sis_user_id')&.to_s
      if sis_user_id.present? && records('user').with_data('sis_user_id', sis_user_id).exists?
        return error 400, "SIS ID \"#{sis_user_id}\" is already in use"
      end

      ok insert('user', 'name' => body.dig('user', 'name'), 'sis_user_id' => sis_user_id,
                        'login_id' => body.dig('pseudonym', 'unique_id'))
    end

    def roles
      ok(ROLES.each_with_index.map { |role, i| { 'id' => i + 1, 'role' => role, 'label' => role.delete_suffix('Enrollment') } })
    end

    def course(id)
      record = records('course').find_by(id: id)
      record ? ok(record.data) : not_found
    end

    def delete_course(id)
      record = records('course').find_by(id: id) or return not_found
      sections = records('section').with_data('course_id', id)
      records('enrollment').where("data->>'course_section_id' IN (?)", sections.map { |s| s.id.to_s }).delete_all
      sections.delete_all
      record.destroy
      ok 'delete' => true
    end

    def create_section(course_id)
      records('course').exists?(id: course_id) or return not_found
      attrs = body['course_section'] || {}
      sis_section_id = attrs['sis_section_id'].presence&.to_s
      if sis_section_id && records('section').with_data('sis_section_id', sis_section_id).exists?
        return error 400, "sis_section_id \"#{sis_section_id}\" is already in use"
      end

      ok insert('section', 'name' => attrs['name'], 'course_id' => course_id.to_i, 'sis_section_id' => sis_section_id)
    end

    def section_by_sis_id(sis_section_id)
      record = records('section').with_data('sis_section_id', sis_section_id).first
      record ? ok(record.data) : not_found
    end

    def section(id)
      record = records('section').find_by(id: id)
      record ? ok(record.data) : not_found
    end

    def update_section(id)
      record = records('section').find_by(id: id) or return not_found
      attrs = body['course_section'] || {}
      data = record.data
      data['name'] = attrs['name'] if attrs.key?('name')
      data['sis_section_id'] = attrs['sis_section_id'].presence&.to_s if attrs.key?('sis_section_id')
      record.update!(data: data)
      ok data
    end

    def enrollments(section_id)
      section = records('section').find_by(id: section_id) or return not_found
      enrollments = records('enrollment').with_data('course_section_id', section_id)
      users = records('user').where(id: enrollments.map { |e| e.data['user_id'] }).index_by(&:id)
      paginate(enrollments.map do |enrollment|
        user = users[enrollment.data['user_id']]&.data || {}
        enrollment.data.merge('sis_section_id' => section.data['sis_section_id'],
                              'sis_user_id' => user['sis_user_id'],
                              'user' => { 'id' => user['id'], 'name' => user['name'] })
      end)
    end

    def create_enrollment(section_id)
      section = records('section').find_by(id: section_id) or return not_found
      attrs = body['enrollment'] || {}
      user = records('user').find_by(id: attrs['user_id']) or return not_found
      type = attrs['type'] || 'StudentEnrollment'

      existing = records('enrollment').with_data('course_section_id', section.id).with_data('user_id', user.id)
                                      .with_data('type', type).first
      return ok(existing.data) if existing

      ok insert('enrollment', 'user_id' => user.id, 'course_id' => section.data['course_id'],
                              'course_section_id' => section.id, 'type' => type,
                              'enrollment_state' => attrs['enrollment_state'] || 'active',
                              'grades' => { 'current_score' => type == 'StudentEnrollment' ? score(user, section) : nil })
    end

    def insert(kind, data)
      self.class.insert(kind, data).data
    end

    # Stable per student and section, so a reset gives the same gradebook.
    def score(user, section)
      Random.new(user.id * 7919 + section.id).rand(62.0..99.0).round(1)
    end

    # Canvas pages list endpoints and always sends a Link header;
    # CanvasApiHelper#next_page_url raises without one.
    def paginate(items)
      page = [@params['page'].to_i, 1].max
      per_page = (@params['per_page'].presence || 10).to_i.clamp(1, 100)
      last_page = [(items.size / per_page.to_f).ceil, 1].max
      link = ->(n, rel) { "<https://#{CANVAS_HOST}#{PREFIX}#{@path}?page=#{n}&per_page=#{per_page}>; rel=\"#{rel}\"" }
      links = [link[page, 'current']]
      links << link[page + 1, 'next'] if page < last_page
      links += [link[1, 'first'], link[last_page, 'last']]
      ok items.slice((page - 1) * per_page, per_page) || [], 'Link' => links.join(',')
    end
  end
end
