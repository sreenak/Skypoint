class DqIssue < ApplicationRecord
  SEVERITIES = %w[ERROR WARN].freeze

  belongs_to :load_batch

  validates :severity, inclusion: { in: SEVERITIES }
  validates :rule_code, presence: true
end
