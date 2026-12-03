class User < ApplicationRecord
  has_many :user_identities, dependent: :destroy
  has_many :workspace_memberships, dependent: :destroy
  has_many :workspaces, through: :workspace_memberships

  normalizes :email, with: ->(value) { value.to_s.strip.downcase }

  validates :email, presence: true, uniqueness: { case_sensitive: false }
  validates :name, presence: true

  def self.from_omniauth(auth)
    provider = auth.provider.to_s
    uid = auth.uid.to_s
    raise ArgumentError, "Missing OAuth provider or UID." if provider.blank? || uid.blank?

    identity = UserIdentity.find_by(provider: provider, uid: uid)
    if identity
      user = identity.user
      ensure_workspace!(user)
      return user
    end

    info = auth.info || {}
    email = info.email.to_s.strip.downcase
    raise ArgumentError, "Verified email is required to sign in." if email.blank? || !email_verified?(auth, provider)

    name = info.name.presence || info.nickname.presence || email.split("@").first
    avatar_url = info.image.presence

    transaction do
      user = find_by("LOWER(email) = ?", email) || create!(email: email, name: name, avatar_url: avatar_url)
      user.update!(avatar_url: avatar_url) if avatar_url.present? && user.avatar_url.blank?
      user.user_identities.create!(provider: provider, uid: uid)
      ensure_workspace!(user)
      user
    end
  end

  def self.email_verified?(auth, provider)
    return true unless provider == "google_oauth2"

    raw = auth.extra&.raw_info
    verified = raw.respond_to?(:email_verified) ? raw.email_verified : raw&.dig("email_verified")
    verified.nil? || verified == true || verified == "true"
  end
  private_class_method :email_verified?

  def self.ensure_workspace!(user)
    return user.workspaces.first if user.workspaces.exists?

    workspace = Workspace.create!(name: "#{user.name}'s Workspace")
    workspace.workspace_memberships.create!(user: user, role: "owner")
    workspace
  end
  private_class_method :ensure_workspace!
end
