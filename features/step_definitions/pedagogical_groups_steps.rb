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

Then("I should see role-ordered members {string}, {string}, and {string}") do |r1, r2, r3|
  roles = all(".stack-member-list .role-label-badge").map(&:text)
  expect(roles).to eq([ r1, r2, r3 ])
end

Then("I should not see stack editing controls") do
  expect(page).not_to have_link("Edit stack")
  expect(page).not_to have_button("Delete stack")
  expect(page).not_to have_button("Add resource")
end

When("I create a stack named {string} of type {string} with summary {string}") do |name, type_label, summary|
  click_link "+ New stack"
  fill_in "Stack name", with: name
  select type_label, from: "Grouping type"
  fill_in "Architecture summary", with: summary
  click_button "Create stack"
end

When("I assign {string} to the stack with role {string}") do |resource_name, role_label|
  within("section[aria-label='Assign resource to stack']") do
    option = find("select option", text: /\A#{Regexp.escape(resource_name)}/).text
    select option, from: "Resource"
    fill_in "Role in stack", with: role_label
    click_button "Add resource"
  end
end

Then("I should see {string} in role {string}") do |resource_name, role_label|
  within(".stack-member-card", text: resource_name) do
    expect(page).to have_css(".role-label-badge", text: role_label)
  end
end

When("I remove {string} from the stack") do |resource_name|
  within(".stack-member-card", text: resource_name) do
    click_button "Remove"
  end
end

When("I delete the stack") do
  click_button "Delete stack"
end
