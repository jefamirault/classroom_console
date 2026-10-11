namespace :demo do
  desc 'Wipe the database and load a demo scenario (DEMO_MODE=true only). Scenarios: small_school, two_block'
  task :reset, [:scenario] => :environment do |_task, args|
    scenario = args[:scenario].presence || DemoMode::Scenario::DEFAULT
    DemoMode.reset!(scenario)
    puts "Loaded demo scenario: #{scenario}"
  end
end
