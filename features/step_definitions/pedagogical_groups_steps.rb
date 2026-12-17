Then("I should see stack cards for {string}, {string}, and {string}") do |first, second, third|
  within(".stacks-panel") do
    expect(page).to have_css(".stack-card", text: first)
    expect(page).to have_css(".stack-card", text: second)
    expect(page).to have_css(".stack-card", text: third)
  end
end

Then("I should see a stack card for {string}") do |name|
  within(".stacks-panel") do
    expect(page).to have_css(".stack-card", text: name)
  end
end

Then("I should not see a stack card for {string}") do |name|
  within(".stacks-panel") do
    expect(page).not_to have_css(".stack-card", text: name)
  end
end

When("I open the stack {string}") do |name|
  within(".stacks-panel") { click_link name }
end

Then("I should see the group filter header for {string}") do |name|
  within(".group-filter-panel") do
    expect(page).to have_text(name)
  end
end

Then("I should not see group editing controls") do
  expect(page).not_to have_link("Edit group")
  expect(page).not_to have_button("Delete group")
  expect(page).not_to have_css(".group-assign-details")
end

When("I create a group named {string} with summary {string}") do |name, summary|
  click_link "+ New group"
  fill_in "Group name", with: name
  fill_in "Summary (optional)", with: summary
  click_button "Create group"
end

When("I tag {string} with group {string}") do |resource_name, group_name|
  within("tbody tr", text: resource_name) do
    find("details.group-assign-details summary").click
    select group_name, from: "resource_group_id"
    click_button "Add"
  end
end

Then("I should see group tag {string} on {string}") do |group_name, resource_name|
  within("tbody tr", text: resource_name) do
    expect(page).to have_css(".group-tag-link", text: group_name)
  end
end

When("I remove group tag {string} from {string}") do |group_name, resource_name|
  within("tbody tr", text: resource_name) do
    within(".group-tag-item", text: group_name) do
      click_button "×"
    end
  end
end

When("I delete the group") do
  within(".group-filter-panel") do
    click_button "Delete group"
  end
end

When("I save the filtered resources as group {string}") do |name|
  within(".save-group-popover-panel", visible: :all) do
    find("input[name='resource_group[name]']", visible: :all).set(name)
    find("input[type='submit']", visible: :all).click
  end
end
