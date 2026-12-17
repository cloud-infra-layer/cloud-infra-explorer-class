require "active_support/testing/time_helpers"
require "uri"

module GuestInventorySteps
  include ActiveSupport::Testing::TimeHelpers

  def shared_demo_snapshot
    [ Environment, Resource, ResourceGroup, ResourceGroupMembership, Scan, CostSnapshot ].to_h do |model|
      [ model.name, model.order(:id).map(&:attributes) ]
    end
  end

  def inventory_names
    all("table.resource-table tbody th[scope='row']").map(&:text)
  end

  def active_inventory_tokens
    all(".filter-token").map do |token|
      "#{token.find('.filter-token-dimension').text} #{token.find('.filter-token-value').text}"
    end
  end

  def visit_inventory_with_preferences(filters, visibility, pinned)
    filters = filters.stringify_keys.merge("visibility" => visibility)
    pinned == "only" ? filters["pinned"] = "1" : filters.delete("pinned")
    visit resources_path(filters)
  end
end

World(GuestInventorySteps)

Before("@guest_inventory") do
  @original_guest_session_name = Capybara.session_name
  @guest_external_calls = []
  calls = @guest_external_calls
  @guest_guarded_methods = [
    [ CloudProvider::Adapter, :new ],
    [ EnvironmentScanJob, :perform_later ]
  ].map do |target, method_name|
    original = target.method(method_name)
    target.define_singleton_method(method_name) do |*args, **kwargs|
      calls << "#{target}.#{method_name}"
      raise "Guest scenarios must not invoke AWS discovery or enqueue live scans"
    end
    [ target, method_name, original ]
  end
end

After("@guest_inventory") do
  @guest_guarded_methods&.each do |target, method_name, original|
    target.define_singleton_method(method_name, original)
  end
  travel_back
  Capybara.reset_sessions!
  Capybara.session_name = @original_guest_session_name
  # Check even if application error handling rescued the guard's exception.
  expect(@guest_external_calls).to be_empty
end

Given("the guest inventory contains these resources:") do |table|
  environment = Environment.demo.order(:id).first || Environment.create!(
    name: "Guest scenario", provider: "aws", region: "us-east-1", demo: true
  )
  # Each scenario owns its sample inventory inside Cucumber's test transaction.
  environment.resource_groups.destroy_all
  environment.resources.destroy_all
  environment.scans.destroy_all
  environment.cost_snapshots.destroy_all

  table.hashes.each_with_index do |row, index|
    metadata = case row.fetch("service")
    when "ec2"
      { "state" => row.fetch("state"), "cpu_utilization_pct" => 32.5 }
    when "rds"
      { "status" => "available", "engine" => "postgres", "multi_az" => false }
    else
      {}
    end
    resource = environment.resources.create!(
      name: row.fetch("name"), provider: "aws", service: row.fetch("service"),
      resource_id: "guest-resource-#{index}", region: row.fetch("region"), metadata: metadata
    )
    group = environment.resource_groups.find_or_create_by!(name: row.fetch("group"))
    group.resources << resource
  end
  @shared_demo_records = shared_demo_snapshot
end

When("I use guest browser {string}") do |name|
  Capybara.session_name = "guest-#{name}".to_sym
end

When("I open a demo inventory URL with visibility {string} and pinned {string}") do |visibility, pinned|
  visit_inventory_with_preferences({}, visibility, pinned)
end

When("I open the current inventory URL with visibility {string} and pinned {string}") do |visibility, pinned|
  filters = Rack::Utils.parse_nested_query(URI.parse(page.current_url).query.to_s)
  visit_inventory_with_preferences(filters, visibility, pinned)
end

Then("the inventory rows should be ordered as:") do |table|
  expect(inventory_names).to eq(table.raw.flatten)
end

Then("the resource results should be exactly:") do |table|
  expect(inventory_names).to match_array(table.raw.flatten)
end

Then("the shared demo records should be unchanged") do
  expect(shared_demo_snapshot).to eq(@shared_demo_records)
end

Then(/^the Compute overview should show (\d+) resources?$/) do |count|
  within(".category-card", text: "Compute") do
    label = count.to_i == 1 ? "1 resource" : "#{count} resources"
    expect(page).to have_css(".resource-count", exact_text: label)
  end
end

When("I simulate a demo refresh at {string}") do |timestamp|
  travel_to(Time.iso8601(timestamp)) { click_button "Refresh resources" }
end

Then("the demo refresh timestamp should be {string}") do |timestamp|
  displayed = find(".account-update time")["datetime"]
  expect(Time.iso8601(displayed)).to eq(Time.iso8601(timestamp))
end

Then("the overview should have no demo refresh timestamp") do
  expect(page).to have_css(".account-update")
  expect(page).not_to have_css(".account-update time")
end

When("I choose the {string} facet option {string}") do |facet, option|
  # rack_test follows the rendered links but does not execute popover JavaScript.
  within("nav[aria-label='#{facet} filters']", visible: :all) do
    find("a", text: /#{Regexp.escape(option)}/, visible: :all).click
  end
end

When("I select the Checkout investigation filters") do
  steps <<~GHERKIN
    When I visit the resource inventory
    And I choose the "Group" facet option "Checkout"
    And I choose the "Category" facet option "Compute"
    And I choose the "Region" facet option "us-east-1"
    And I choose the "Health" facet option "At risk"
    And I search for "checkout"
  GHERKIN
end

When("I remove the {string} filter token") do |label|
  find("a[aria-label='Remove #{label} filter']").click
end

Then("the inventory search should contain {string}") do |query|
  expect(page).to have_field("Search resources", with: query)
end

Then("the active filter tokens should be:") do |table|
  expect(active_inventory_tokens).to match_array(table.raw.flatten)
end

Then("the active investigation filters should be preserved") do
  expect(active_inventory_tokens).to match_array([
    "Group: Checkout", "Category: Compute", "Region: us-east-1", "Health: At risk"
  ])
end

Then("there should be no active filter tokens") do
  expect(page).not_to have_css(".filter-token")
end
