Before("@onboarding") do
  @original_credentials_new = CloudProvider::AwsCredentials.method(:new)
end

After("@onboarding") do
  if @original_credentials_new
    CloudProvider::AwsCredentials.define_singleton_method(:new, @original_credentials_new)
  end
end

Given("a Sample Environment exists") do
  Environment.find_or_create_by!(name: "Sample Environment", provider: "aws", region: "us-east-1") do |env|
    env.demo = true
    env.enabled_regions = [ "us-east-1" ]
  end
end

Given("a Sample Environment exists with a demo resource {string}") do |name|
  env = Environment.find_or_create_by!(name: "Sample Environment", provider: "aws", region: "us-east-1") do |item|
    item.demo = true
    item.enabled_regions = [ "us-east-1" ]
  end
  env.resources.find_or_create_by!(provider: "aws", service: "ec2", resource_id: "i-demo-guest-1", region: "us-east-1") do |res|
    res.name = name
    res.metadata = { state: "running" }
  end
end

Then("I should see a {string} link") do |label|
  expect(page).to have_link(label)
end

When("I visit the cloud accounts page") do
  visit environments_path
end

Then("I should be on the login page") do
  expect(page).to have_current_path(login_path)
  expect(page).to have_button("Continue with Google")
  expect(page).to have_button("Continue with GitHub")
end

When("I sign in with Google") do
  click_button "Continue with Google"
end

Given("AWS STS role verification will succeed for account {string}") do |account_id|
  resolver = Object.new
  resolver.define_singleton_method(:verify) do |role_arn:, external_id:, region: "us-east-1"|
    { ok: true, aws_account_id: account_id, enabled_regions: %w[us-east-1 us-east-2] }
  end
  resolver.define_singleton_method(:discover_enabled_regions) do |credentials:, region: "us-east-1"|
    %w[us-east-1 us-east-2]
  end
  resolver.define_singleton_method(:for_environment) do |_env, region: nil|
    nil
  end

  CloudProvider::AwsCredentials.define_singleton_method(:new) { resolver }
end

Given("AWS discovery finds resources across regions with partial RDS permission denial") do
  adapter = Object.new
  adapter.define_singleton_method(:list_resources) do |_options|
    {
      resources: [
        {
          provider: "aws", service: "ec2", resource_id: "i-ohio-1", name: "ohio-web",
          region: "us-east-2", metadata: { state: "running" }, console_url: nil
        },
        {
          provider: "aws", service: "s3", resource_id: "virginia-bucket", name: "virginia-bucket",
          region: "us-east-1", metadata: {}, console_url: nil
        }
      ],
      errors: [
        {
          resource_type: "rds",
          code: "aws_api_error",
          message: "AWS denied read access for this service. Check IAM role permissions and retry."
        }
      ]
    }
  end
  adapter.define_singleton_method(:list_costs) { |_options| { costs: [], errors: [] } }

  CloudProvider::Adapter.define_singleton_method(:new) { adapter }
end

Given("AWS discovery succeeds while Cost Explorer denies access") do
  adapter = Object.new
  adapter.define_singleton_method(:list_resources) do |_options|
    {
      resources: [
        {
          provider: "aws", service: "ec2", resource_id: "i-billing-1", name: "billing-check-web",
          region: "us-east-1", metadata: { state: "running" }, console_url: nil
        }
      ],
      errors: []
    }
  end
  adapter.define_singleton_method(:list_costs) do |_options|
    {
      costs: [],
      errors: [
        {
          resource_type: "cost",
          code: "cost_access_denied",
          message: "AWS denied read access to Cost Explorer. Activate IAM user and role access to Billing information in AWS Billing Account Settings."
        }
      ]
    }
  end

  CloudProvider::Adapter.define_singleton_method(:new) { adapter }
end

When("I visit the new AWS account page") do
  visit new_environment_path
end

When("I connect the AWS account {string} with role {string}") do |name, role_arn|
  fill_in "Account label", with: name
  fill_in "IAM Role ARN", with: role_arn
  perform_enqueued_jobs do
    click_button "Test & Connect Account"
  end
end

When("I filter inventory by region {string}") do |region|
  find(".inventory-regions a", text: region, visible: :all).click
end
