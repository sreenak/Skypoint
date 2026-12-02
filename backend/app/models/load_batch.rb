class LoadBatch < ApplicationRecord
  FEED_TYPES = %w[MEMBER_PROFILE REDEMPTION].freeze
  STATUSES = %w[RECEIVED LOADED FAILED].freeze

  has_many :raw_member_profiles, dependent: :delete_all
  has_many :staged_members, dependent: :delete_all
  has_many :dq_issues, dependent: :delete_all
  has_many :raw_redemption_feeds, dependent: :delete_all

  validates :feed_type, inclusion: { in: FEED_TYPES }
  validates :status, inclusion: { in: STATUSES }
  validates :file_name, :checksum, :as_of_date, presence: true

  scope :recent_first, -> { order(id: :desc) }

  def issue_summary
    dq_issues.group(:severity, :rule_code).order(:severity, :rule_code).count
             .map { |(severity, rule_code), count| { severity: severity, rule_code: rule_code, count: count } }
  end
end
