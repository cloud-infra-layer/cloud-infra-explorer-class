class ResourceGroup < ApplicationRecord
  GROUP_TYPES = %w[application pipeline blueprint].freeze

  GROUP_TYPE_LABELS = {
    "application" => "Application",
    "pipeline" => "Service Pipeline",
    "blueprint" => "Reference Architecture"
  }.freeze

  belongs_to :environment
  has_many :resource_group_memberships, -> { order(:position, :id) }, dependent: :destroy
  has_many :resources, through: :resource_group_memberships

  validates :name, presence: true, uniqueness: { scope: :environment_id }
  validates :group_type, inclusion: { in: GROUP_TYPES }

  def type_label
    GROUP_TYPE_LABELS.fetch(group_type) { group_type.to_s.capitalize }
  end

  def self.member_cost_summary(member_resources)
    total = BigDecimal("0")
    estimated_count = 0
    unestimated_count = 0

    Array(member_resources).each do |resource|
      raw = resource.metadata.to_h["estimated_monthly_cost_usd"].to_s.strip
      if raw.match?(/\A\d+(?:\.\d+)?\z/)
        total += BigDecimal(raw)
        estimated_count += 1
      else
        unestimated_count += 1
      end
    end

    {
      total_usd: total,
      estimated_count: estimated_count,
      unestimated_count: unestimated_count
    }
  end
end
