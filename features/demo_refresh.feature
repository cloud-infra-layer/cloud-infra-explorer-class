@unauthenticated @personalization @guest_inventory
Feature: Simulate a refresh of sample inventory
  As a visitor exploring the product
  I want to try refreshing the sample environment
  So that I can understand the workflow without connecting an AWS account

  Background:
    Given the guest inventory contains these resources:
      | name          | service | region    | state   | group |
      | Demo web      | ec2     | us-east-1 | running | Web   |
      | Demo staging  | ec2     | us-east-1 | stopped | Web   |

  Scenario: Refresh updates the session timestamp and shows completion feedback
    When I visit the dashboard
    Then the overview should have no demo refresh timestamp
    When I simulate a demo refresh at "2026-12-16T14:00:00Z"
    Then the demo refresh timestamp should be "2026-12-16T14:00:00Z"
    And I should see "Demo scan completed: 0 created · 2 updated in this session."
    When I simulate a demo refresh at "2026-12-16T14:05:00Z"
    Then the demo refresh timestamp should be "2026-12-16T14:05:00Z"
    And the shared demo records should be unchanged

  Scenario: Simulated refresh preserves session preferences and custom groups
    When I visit the resource inventory
    And I pin the resource "Demo web"
    And I hide the resource "Demo staging"
    And I visit the dashboard
    And I create a group named "Release checklist" with summary "My demo release"
    And I edit the group to select "Demo web"
    And I visit the dashboard
    And I simulate a demo refresh at "2026-12-16T14:00:00Z"
    Then I should see a stack card for "Release checklist"
    When I open the stack "Release checklist"
    Then the resource results should be exactly:
      | Demo web |
    And I should see a pinned row for "Demo web"
    When I visit the resource inventory
    Then I should see a hidden row for "Demo staging"
    And the shared demo records should be unchanged

  Scenario: A demo refresh timestamp is not shared with another guest
    When I use guest browser "Alice"
    And I visit the dashboard
    And I simulate a demo refresh at "2026-12-16T14:00:00Z"
    And I use guest browser "Bob"
    And I visit the dashboard
    Then the overview should have no demo refresh timestamp
    When I use guest browser "Alice"
    And I visit the dashboard
    Then the demo refresh timestamp should be "2026-12-16T14:00:00Z"
    And the shared demo records should be unchanged
