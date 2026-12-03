require "rails_helper"

RSpec.describe "Browsing stored inventory", type: :feature do
  let!(:auth) { sign_in_via_oauth }
  let(:workspace) { auth.fetch(:workspace) }
  let!(:environment) { workspace.environments.create!(name: "Course development", provider: "aws", region: "us-east-1") }
  let(:instance_attributes) do
    {
      provider: "aws", service: "ec2", resource_id: "i-course-web",
      name: "Course web server", region: "us-east-1",
      metadata: { instance_type: "t3.micro", state: "running" }
    }
  end
  let(:bucket_attributes) do
    {
      provider: "aws", service: "s3", resource_id: "course-assets",
      name: "Course assets", region: nil, metadata: {}
    }
  end

  before do
    Resource.delete_all

    # Browsing stored inventory must not initiate discovery.
    expect(CloudProvider::Adapter).not_to receive(:new)
    expect(ScanCoordinator).not_to receive(:new)
  end

  it "shows the same cloud identifier separately for each environment" do
    other_environment = workspace.environments.create!(name: "Course testing", provider: "aws", region: "us-east-1")
    first = environment.resources.create!(instance_attributes)
    other_environment.resources.create!(instance_attributes.merge(name: "Testing web server"))
    environment.resources.create!(bucket_attributes)

    visit root_path(environment_id: environment.id)

    within("a.category-card", text: "Compute") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end
    within("a.category-card", text: "Storage") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end

    within(".category-grid") { click_link "Compute" }
    expect(page).to have_css("tbody tr", count: 1)
    expect(page).to have_text("Course web server")
    expect(page).to have_css(".resource-details-list dd.resource-identifier", text: first.resource_id, count: 1, visible: :all)

    visit root_path(environment_id: other_environment.id)
    within(".category-grid") { click_link "Compute" }
    expect(page).to have_css("tbody tr", count: 1)
    expect(page).to have_text("Testing web server")
    expect(page).not_to have_text("Course web server")

    visit resources_path(environment_id: environment.id, service: "s3")
    expect(page).to have_css("tbody tr", count: 1)
    expect(page).to have_text("Course assets")
    expect(page).to have_text("Unknown")
  end

  it "lets a user follow category cards, switch categories, and return to the dashboard" do
    environment.resources.create!(instance_attributes)
    environment.resources.create!(bucket_attributes)

    visit root_path
    within(".category-grid") { click_link "Compute" }

    expect(page).to have_current_path(resources_path(category: "compute"))
    expect(page).to have_css(".inventory-category.is-active", text: "Compute")
    expect(page).not_to have_css("h1")
    within("table.resource-table") do
      expect(page).to have_css("tbody tr", count: 1)
      expect(page).to have_text("Course web server")
      expect(page).to have_css(".resource-details-summary")
      expect(page).not_to have_text("Course assets")
    end

    visit resources_path(category: "storage")

    expect(page).to have_current_path(resources_path(category: "storage"))
    expect(page).to have_css(".inventory-category.is-active", text: "Storage")
    expect(page).not_to have_css("h1")
    within("table.resource-table") do
      expect(page).to have_css("tbody tr", count: 1)
      expect(page).to have_text("Course assets")
      expect(page).not_to have_text("Course web server")
    end

    click_link "Back to overview"
    expect(page).to have_current_path(root_path)
    within(".category-grid") { click_link "Storage" }
    expect(page).to have_css(".inventory-category.is-active", text: "Storage")
  end

  it "keeps an empty category accessible beside populated inventory" do
    environment.resources.create!(instance_attributes)

    visit root_path

    within("a.category-card", text: "Compute") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end
    within("a.category-card", text: "Storage") do
      expect(page).to have_css(".resource-count", text: "0 resources")
      expect(page).to have_css(".category-meta", text: Resource::CATEGORIES.fetch("storage").fetch(:description))
      expect(page).not_to have_css(".category-insight")
    end
    within(".category-grid") { click_link "Storage" }
    expect(page).to have_text("No resources match the current filters.")
    expect(page).not_to have_css("table")
  end

  it "guides users through an entirely empty inventory" do
    visit root_path

    expect(page).to have_css(".category-card .resource-count", text: "0 resources", count: 4)
    expect(page).not_to have_css(".category-card .category-insight")
    expect(page).not_to have_text("No stored resources yet.")
    expect(page).not_to have_css("table")

    within(".category-grid") { click_link "Compute" }
    expect(page).to have_text("No resources match the current filters.")
    expect(page).not_to have_css("table")

    visit resources_path
    expect(page).to have_text("No resources match the current filters.")
    expect(page).not_to have_css("table")
  end

  it "reflects successful synthetic syncs without duplicating repeated inventory" do
    sync = ResourceSync.new(environment: environment)
    sync.call(resources: [ instance_attributes ])
    visit root_path
    expect(page).to have_css("a.category-card", text: "1 resource")

    updated = instance_attributes.merge(name: "Renamed web server")
    sync.call(resources: [ updated, bucket_attributes ])
    sync.call(resources: [ updated, bucket_attributes ])
    visit root_path

    within("a.category-card", text: "Compute") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end
    within("a.category-card", text: "Storage") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end
    within(".category-grid") { click_link "Compute" }
    expect(page).to have_text("Renamed web server")
    expect(page).not_to have_text("Course web server")
    expect(page).to have_css("tbody tr", count: 1)

    visit resources_path(service: "s3")
    expect(page).to have_text("Course assets")
    expect(page).to have_css("tbody tr", count: 1)
  end

  it "continues to display the previous inventory after a rejected sync batch" do
    sync = ResourceSync.new(environment: environment)
    sync.call(resources: [ instance_attributes ])

    expect do
      sync.call(resources: [
        instance_attributes.merge(name: "Uncommitted rename"),
        bucket_attributes.merge(service: "unsupported")
      ])
    end.to raise_error(ResourceSync::Error) { |error| expect(error.code).to eq("invalid_resource") }

    visit root_path
    within("a.category-card", text: "Compute") do
      expect(page).to have_css(".resource-count", text: "1 resource")
    end
    within("a.category-card", text: "Storage") do
      expect(page).to have_css(".resource-count", text: "0 resources")
    end

    within(".category-grid") { click_link "Compute" }
    expect(page).to have_text("Course web server")
    expect(page).not_to have_text("Uncommitted rename")
    expect(page).not_to have_text("Course assets")
    expect(page).to have_css("tbody tr", count: 1)
  end
end
