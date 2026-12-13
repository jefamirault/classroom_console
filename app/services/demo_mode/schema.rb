module DemoMode
  # Each demo visitor gets a Postgres schema holding their own copy of every
  # table (see DemoCopy). Pointing a connection's search_path at that schema
  # is all it takes to run the unchanged models and sync code against it.
  module Schema
    NAME = /\Ademo_[0-9a-f]{16}\z/
    DEFAULT_PATH = 'public'

    def self.generate_name
      "demo_#{SecureRandom.hex(8)}"
    end

    # The copy this connection is working in, or nil outside one.
    def self.current
      path = connection.schema_search_path
      path if NAME.match?(path)
    end

    def self.switch(name)
      previous = connection.schema_search_path
      enter(name)
      yield
    ensure
      connection.schema_search_path = previous if previous
    end

    def self.enter(name)
      connection.schema_search_path = validate!(name)
    end

    def self.leave
      connection.schema_search_path = DEFAULT_PATH
    end

    # Creates the schema and loads db/schema.rb into it, empty.
    def self.create(name)
      connection.create_schema(validate!(name))
      switch(name) do
        # schema.rb's create_table force: :cascade drops existing tables, so
        # make sure it can only reach the new schema.
        raise "Refusing to load the schema into #{connection.current_schema}" unless connection.current_schema == name
        verbose_was, ActiveRecord::Migration.verbose = ActiveRecord::Migration.verbose, false
        begin
          load Rails.root.join('db', 'schema.rb').to_s
        ensure
          ActiveRecord::Migration.verbose = verbose_was
        end
      end
    end

    def self.drop(name)
      connection.drop_schema(validate!(name), if_exists: true)
    end

    # Every copy schema in the database, including any without a DemoCopy row.
    def self.all
      connection.select_values("SELECT nspname FROM pg_namespace WHERE nspname LIKE 'demo\\_%'").grep(NAME)
    end

    # The version in db/schema.rb. A copy built from an older schema is
    # expired, so a deploy with a migration doesn't leave copies missing columns.
    def self.version
      @version ||= File.read(Rails.root.join('db', 'schema.rb'))[/define\(version: ([\d_]+)\)/, 1].delete('_').to_i
    end

    def self.validate!(name)
      raise ArgumentError, "Not a demo copy schema: #{name.inspect}" unless NAME.match?(name.to_s)
      name
    end

    def self.connection
      ActiveRecord::Base.connection
    end
  end
end
