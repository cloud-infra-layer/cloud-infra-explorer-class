class UserIdentity < ApplicationRecord
  PROVIDERS = %w[google_oauth2 github].freeze

  belongs_to :user

  validates :provider, presence: true, inclusion: { in: PROVIDERS }, uniqueness: { scope: :user_id }
  validates :uid, presence: true, uniqueness: { scope: :provider }
end
