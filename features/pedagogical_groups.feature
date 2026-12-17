Feature: Enterprise resource groups and inventory filtering
  As a cloud engineer or team lead
  I want to organize resources into tagged groups and filter inventory by group
  So that I can inspect workload cost estimates and surface risks together

  @unauthenticated
  Scenario: Guest explores and customizes demo resource groups in session
    Given the Sample Environment demo data is seeded
    When I visit the dashboard
    Then I should see stack cards for "3-Tier Web Application", "Async Worker & Log Pipeline", and "GenAI Inference Lab"
    When I open the stack "3-Tier Web Application"
    Then I should see the group filter header for "3-Tier Web Application"
    And the resource results should include "Demo web server"
    And the resource results should include "demo-app-db"
    And the resource results should include "Demo application assets"
    And the resource results should not include "Demo staging server"
    When I visit the dashboard
    And I create a group named "Demo Checkout" with summary "Session-only stack"
    When I edit the group to select "Demo web server"
    Then the resource results should include "Demo web server"
    When I delete the group
    Then I should see "Deleted group Demo Checkout for this session."

  Scenario: Signed-in user creates a custom group and adds or removes resources on the edit page
    Given the application has an empty resource inventory
    And the application contains an EC2 instance named "checkout-api"
    And the application contains an S3 bucket named "checkout-assets"
    When I visit the dashboard
    And I create a group named "Checkout Service" with summary "Handles customer orders"
    Then I should see "No resources match the current filters."
    When I edit the group to select "checkout-api"
    Then the resource results should include "checkout-api"
    And the resource results should not include "checkout-assets"
    When I visit the dashboard
    Then I should see a stack card for "Checkout Service"
    When I open the stack "Checkout Service"
    And I edit the group to unselect "checkout-api"
    Then I should see "No resources match the current filters."
    When I delete the group
    Then I should see "Deleted group Checkout Service."
    And the resource results should include "checkout-api"
