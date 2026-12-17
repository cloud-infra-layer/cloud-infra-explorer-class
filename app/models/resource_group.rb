class ResourceGroup < ApplicationRecord
  belongs_to :environment
  has_many :resource_group_memberships, dependent: :destroy
  has_many :resources, through: :resource_group_memberships

  validates :name, presence: true, uniqueness: { scope: :environment_id }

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
