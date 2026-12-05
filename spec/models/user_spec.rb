require "rails_helper"

RSpec.describe User, type: :model do
  def build_auth(provider:, uid:, email:, name: "OAuth User", email_verified: true)
    OmniAuth::AuthHash.new(
      provider: provider,
      uid: uid,
      info: { email: email, name: name, image: "https://example.com/avatar.png" },
      extra: { raw_info: { email_verified: email_verified } }
    )
  end

  it "creates a user, identity, and default owner workspace on first OAuth sign-in" do
    auth = build_auth(provider: "google_oauth2", uid: "g-spec-1", email: "OAuthSpec@Example.com", name: "OAuth Spec")

    user = nil
    expect { user = described_class.from_omniauth(auth) }.to change(described_class, :count).by(1)
      .and change(UserIdentity, :count).by(1)
      .and change(Workspace, :count).by(1)

    expect(user.email).to eq("oauthspec@example.com")
    expect(user.workspaces.sole.workspace_memberships.sole.role).to eq("owner")
  end

  it "links a second OAuth provider with the same verified email to the existing user and workspace" do
    first = described_class.from_omniauth(build_auth(provider: "google_oauth2", uid: "g-spec-2", email: "linked-spec@example.com", name: "Linked Spec"))
    second = nil

    expect {
      second = described_class.from_omniauth(build_auth(provider: "github", uid: "gh-spec-9", email: "linked-spec@example.com", name: "Linked Spec"))
    }.to change(described_class, :count).by(0)
      .and change(UserIdentity, :count).by(1)
      .and change(Workspace, :count).by(0)

    expect(second).to eq(first)
    expect(first.user_identities.pluck(:provider)).to contain_exactly("google_oauth2", "github")
  end

  it "rejects Google accounts with unverified emails" do
    auth = build_auth(provider: "google_oauth2", uid: "g-unverified", email: "bad@example.com", email_verified: false)

    expect { described_class.from_omniauth(auth) }.to raise_error(ArgumentError, /Verified email/)
  end
end
