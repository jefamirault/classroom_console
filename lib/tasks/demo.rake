namespace :demo do
  desc 'Drop expired demo copies, and the least recently used past the cap (DEMO_MODE=true only)'
  task cleanup: :environment do
    abort 'demo:cleanup only runs with DEMO_MODE=true' unless DemoMode.enabled?
    DemoCopy.prune!
    puts "#{DemoCopy.count} demo copies remain"
  end

  desc "Drop every visitor's demo copy (DEMO_MODE=true only)"
  task clear: :environment do
    abort 'demo:clear only runs with DEMO_MODE=true' unless DemoMode.enabled?
    DemoCopy.clear!
    puts 'Dropped all demo copies'
  end
end
