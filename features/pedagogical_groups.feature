Feature: Pedagogical and architectural resource stacks
  As a student or team member learning and operating AWS architecture
  I want resources grouped into role-ordered stacks with learning objectives
  So that I understand how components work together rather than reading a flat console table

  @unauthenticated
  Scenario: Guest explores seeded pedagogical stacks in Demo Mode
    Given the Sample Environment demo data is seeded
    When I visit the dashboard
    Then I should see stack cards for "3-Tier Web Application", "Async Worker & Log Pipeline", and "GenAI Inference Lab"
    When I open the stack "3-Tier Web Application"
    Then I should see role-ordered members "Web Tier", "Primary DB", and "Asset Store"
    And I should see "Learning Objective"
    And I should see "no estimate"
    And I should not see stack editing controls

  Scenario: Signed-in user creates a custom stack, assigns a resource, and removes it
    Given the application has an empty resource inventory
    And the application contains an EC2 instance named "checkout-api"
    When I visit the dashboard
    And I create a stack named "Checkout Service" of type "Workload" with summary "Handles customer orders"
    And I assign "checkout-api" to the stack with role "API Tier"
    Then I should see "checkout-api" in role "API Tier"
    When I visit the dashboard
    Then I should see a stack card for "Checkout Service"
    When I open the stack "Checkout Service"
    And I remove "checkout-api" from the stack
    Then I should see "No resources are assigned to this stack yet."
    When I delete the stack
    Then I should see "Deleted stack Checkout Service."
    And I should not see a stack card for "Checkout Service"
