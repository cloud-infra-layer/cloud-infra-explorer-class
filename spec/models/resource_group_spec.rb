require "rails_helper"

RSpec.describe ResourceGroup, type: :model do
  let(:workspace) { Workspace.create!(name: "Stack Model Spec") }
  let(:environment) { workspace.environments.create!(name: "Prod", provider: "aws", region: "us-east-1") }

  it "validates names, group types, and prevents cross-environment memberships" do
    group = environment.resource_groups.create!(name: "Web Tier", group_type: "application")
    duplicate = environment.resource_groups.build(name: "Web Tier", group_type: "blueprint")
    expect(duplicate).not_to be_valid

    bad_type = environment.resource_groups.build(name: "Bad", group_type: "invalid")
    expect(bad_type).not_to be_valid

    other_env = workspace.environments.create!(name: "Other", provider: "aws", region: "us-west-2")
    other_resource = other_env.resources.create!(provider: "aws", service: "ec2", resource_id: "i-other-env", name: "Other", region: "us-west-2", metadata: {})
    bad_membership = group.resource_group_memberships.build(resource: other_resource, role_label: "App", position: 0)
    expect(bad_membership).not_to be_valid
    expect(bad_membership.errors[:resource]).to include("must belong to the same environment as the group")
  end

  it "computes member cost estimates including Bedrock and counts unestimated members" do
    nova = environment.resources.create!(provider: "aws", service: "bedrock", resource_id: "nova", name: "Nova", region: "us-east-1",
      metadata: { "estimated_monthly_cost_usd" => "25.00" })
    haiku = environment.resources.create!(provider: "aws", service: "bedrock", resource_id: "haiku", name: "Haiku", region: "us-east-1",
      metadata: { "estimated_monthly_cost_usd" => "40.00" })
    bucket = environment.resources.create!(provider: "aws", service: "s3", resource_id: "b-1", name: "Assets", region: "us-east-1", metadata: {})

    summary = described_class.member_cost_summary([ nova, haiku, bucket ])
    expect(summary[:total_usd]).to eq(BigDecimal("65.00"))
    expect(summary[:estimated_count]).to eq(2)
    expect(summary[:unestimated_count]).to eq(1)
  end

  it "cascades membership deletes when ResourceSync reconciles missing resources via delete_all" do
    ec2 = environment.resources.create!(provider: "aws", service: "ec2", resource_id: "i-stale-stack", name: "Stale Box", region: "us-east-1", metadata: {})
    group = environment.resource_groups.create!(name: "Web", group_type: "pipeline")
    membership = group.resource_group_memberships.create!(resource: ec2, role_label: "Web Tier", position: 0)

    expect {
      ResourceSync.new(environment: environment).call(resources: [], reconcile_services: %w[ec2], reconcile_regions: { "ec2" => %w[us-east-1] })
    }.not_to raise_error

    expect(Resource.exists?(ec2.id)).to be(false)
    expect(ResourceGroupMembership.exists?(membership.id)).to be(false)
  end
end
