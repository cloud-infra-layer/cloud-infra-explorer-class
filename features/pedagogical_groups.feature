Feature: Enterprise resource groups and inventory filtering
  As a cloud engineer or team lead
  I want to organize resources into tagged groups and filter inventory by group
  So that I can inspect workload cost estimates and surface risks together

  @unauthenticated
  Scenario: Guest filters demo inventory by seeded resource groups
    Given the Sample Environment demo data is seeded
    When I visit the dashboard
    Then I should see stack cards for "3-Tier Web Application", "Async Worker & Log Pipeline", and "GenAI Inference Lab"
    When I open the stack "3-Tier Web Application"
    Then I should see the group filter header for "3-Tier Web Application"
    And the resource results should include "Demo web server"
    And the resource results should include "demo-app-db"
    And the resource results should include "Demo application assets"
    And the resource results should not include "Demo staging server"
    And I should not see group editing controls

  Scenario: Signed-in user creates a custom group, tags a resource in inventory, and removes it
    Given the application has an empty resource inventory
    And the application contains an EC2 instance named "checkout-api"
    When I visit the dashboard
    And I create a group named "Checkout Service" with summary "Handles customer orders"
    And I click "Show all"
    And I tag "checkout-api" with group "Checkout Service"
    Then I should see group tag "Checkout Service" on "checkout-api"
    When I visit the dashboard
    Then I should see a stack card for "Checkout Service"
    When I open the stack "Checkout Service"
    Then the resource results should include "checkout-api"
    When I remove group tag "Checkout Service" from "checkout-api"
    Then I should see "No resources match the current filters."
    When I delete the group
    Then I should see "Deleted group Checkout Service."
    And the resource results should include "checkout-api"

  Scenario: Signed-in user saves filtered inventory results as a new group
    Given the application has an empty resource inventory
    And the application contains an EC2 instance named "web-node"
    And the application contains an S3 bucket named "logs-bucket"
    When I visit the resource listing
    And I filter by "Compute"
    And I save the filtered resources as group "Compute Fleet"
    Then I should see "Created group Compute Fleet with 1 resource."
    And the resource results should include "web-node"
    And the resource results should not include "logs-bucket"
