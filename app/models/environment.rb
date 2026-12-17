class Environment < ApplicationRecord
  AWS_REGION_FORMAT = /\A[a-z]{2}(?:-[a-z]+)+-\d+\z/
  ROLE_ARN_FORMAT = /\Aarn:aws(-[a-z]+)?:iam::\d{12}:role\/[\w+=,.@\/-]+\z/
  CONNECTION_STATUSES = %w[unverified connected error].freeze
  POPULAR_AWS_REGIONS = %w[
    us-east-1
    us-east-2
    us-west-1
    us-west-2
    eu-west-1
    eu-central-1
    ap-northeast-1
    ap-southeast-1
  ].freeze

  belongs_to :workspace, optional: true
  has_many :resources, dependent: :restrict_with_error
  has_many :resource_groups, dependent: :restrict_with_error
  has_many :scans, dependent: :restrict_with_error
  has_many :cost_snapshots, dependent: :restrict_with_error

  scope :demo, -> { where(demo: true) }
  scope :live, -> { where(demo: false) }

  before_validation :normalize_connection_attributes

  validates :name, :provider, :region, presence: true
  validates :provider, inclusion: { in: %w[aws] }
  validates :workspace, presence: true, if: -> { !demo? && connected_role? }
  validates :connection_status, inclusion: { in: CONNECTION_STATUSES }
  validates :role_arn, format: { with: ROLE_ARN_FORMAT, message: "must be a valid AWS IAM role ARN" }, allow_blank: true
  validates :aws_account_id, format: { with: /\A\d{12}\z/, message: "must be a 12-digit AWS account ID" }, allow_blank: true
  validates :aws_account_id, uniqueness: {
    scope: :workspace_id,
    conditions: -> { where(demo: false).where.not(aws_account_id: nil) }
  }, allow_blank: true
  validate :enabled_regions_are_valid
  validate :demo_cannot_have_workspace

  def scan_regions
    regions = Array(enabled_regions).filter_map { |value| value.to_s.strip.presence }.uniq
    regions.presence || [ region ].compact
  end

  def connected_role?
    role_arn.present? && external_id.present?
  end

  def regenerate_external_id!
    self.external_id = SecureRandom.uuid
  end

  private

  def normalize_connection_attributes
    self.role_arn = role_arn.to_s.strip.presence
    self.aws_account_id = aws_account_id.to_s.strip.presence
    self.aws_account_id ||= role_arn&.slice(/arn:aws(?:-[a-z]+)?:iam::(\d{12}):role\//, 1)

    normalized_regions = Array(enabled_regions).filter_map { |value| value.to_s.strip.presence }.uniq
    if normalized_regions.empty? && region.present?
      normalized_regions = [ region.to_s.strip ]
    end
    self.enabled_regions = normalized_regions
    self.region = normalized_regions.first if region.nil? && normalized_regions.any?
    self.external_id ||= workspace&.external_id || SecureRandom.uuid unless demo?
  end

  def enabled_regions_are_valid
    unless enabled_regions.is_a?(Array) && enabled_regions.any? &&
        enabled_regions.all? { |value| value.is_a?(String) && value.match?(AWS_REGION_FORMAT) }
      errors.add(:enabled_regions, "must contain valid AWS region codes")
    end
  end

  def demo_cannot_have_workspace
    errors.add(:workspace, "must be blank for demo environments") if demo? && workspace_id.present?
  end
end
