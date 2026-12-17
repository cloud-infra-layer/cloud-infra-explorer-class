class ResourceGroupMembership < ApplicationRecord
  belongs_to :resource_group
  belongs_to :resource

  validates :role_label, presence: true
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :resource_id, uniqueness: { scope: :resource_group_id }
  validate :resource_matches_group_environment

  private

  def resource_matches_group_environment
    return if resource_group.blank? || resource.blank?
    return if resource_group.environment_id == resource.environment_id

    errors.add(:resource, "must belong to the same environment as the group")
  end
end
