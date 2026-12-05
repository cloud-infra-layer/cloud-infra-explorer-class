class Workspace < ApplicationRecord
  has_many :workspace_memberships, dependent: :destroy
  has_many :users, through: :workspace_memberships
  has_many :environments, dependent: :restrict_with_error

  before_validation :ensure_external_id

  validates :name, presence: true
  validates :external_id, presence: true, uniqueness: true

  private

  def ensure_external_id
    self.external_id ||= SecureRandom.uuid
  end
end
