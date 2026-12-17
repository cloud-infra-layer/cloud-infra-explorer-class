Given("the Sample Environment demo data is seeded") do
  load Rails.root.join("db/seeds.rb")
end

Given("a live environment has healthy compute and database resources") do
  environment = @current_workspace.environments.live.find_or_create_by!(name: "Healthy Production") do |env|
    env.provider = "aws"
    env.region = "us-east-1"
  end

  environment.resources.create!(
    provider: "aws",
    service: "ec2",
    resource_id: "i-healthy-cuke",
    name: "healthy-web",
    region: "us-east-1",
    metadata: {
      instance_type: "t3.small",
      state: "running",
      cpu_utilization_pct: "32.50"
    }
  )

  environment.resources.create!(
    provider: "aws",
    service: "rds",
    resource_id: "healthy-db",
    name: "healthy-db",
    region: "us-east-1",
    metadata: {
      engine: "postgres",
      status: "available",
      multi_az: "true"
    }
  )
end

Then("the system health posture should be {string}") do |label|
  within(".health-panel") do
    expect(page).to have_css(".health-pill", text: label)
  end
end
