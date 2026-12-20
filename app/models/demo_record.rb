# State behind Demo Mode's fake APIs: one row per object a fake Canvas or
# OnCampus server would hold. `data` is the JSON that API serves.
class DemoRecord < ApplicationRecord
  scope :of, ->(system, kind) { where(system: system, kind: kind).order(:id) }
  scope :with_data, ->(key, value) { where('data->>? = ?', key, value.to_s) }

  def self.add(system, kind, data)
    create!(system: system, kind: kind, data: data.deep_stringify_keys)
  end
end
