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

When("I click the {string} button") do |label|
  click_button label
end

Then("I should see the demo prompt {string} with action {string}") do |message, action_label|
  within(".toast-popup--demo") do
    expect(page).to have_text(message)
    expect(page).to have_link(action_label)
  end
end

When("I create a group named {string} with summary {string}") do |name, summary|
  click_link "+ New group"
  fill_in "Group name", with: name
  fill_in "Summary (optional)", with: summary
  click_button "Create group"
end

When("I edit the group to select {string}") do |resource_name|
  click_link "Edit group"
  check resource_name
  click_button "Save group"
end

When("I edit the group to unselect {string}") do |resource_name|
  click_link "Edit group"
  uncheck resource_name
  click_button "Save group"
end

When("I delete the group") do
  within(".group-filter-panel") do
    click_button "Delete group"
  end
end
