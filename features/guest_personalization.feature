@unauthenticated @personalization @guest_inventory
Feature: Personalize sample inventory without signing in
  As a visitor evaluating the dashboard
  I want to organize sample resources for my current session
  So that I can try the product without changing another visitor's inventory

  Background:
    Given the guest inventory contains these resources:
      | name            | service | region    | state   | group |
      | Alpha staging   | ec2     | us-east-1 | stopped | Web   |
      | Zebra web       | ec2     | us-east-1 | running | Web   |

  Scenario: Pin and unpin a resource without signing in
    When I visit the resource inventory
    Then the inventory rows should be ordered as:
      | Alpha staging |
      | Zebra web     |
    When I pin the resource "Zebra web"
    Then I should see "Resource pinned for this session."
    And the inventory rows should be ordered as:
      | Zebra web     |
      | Alpha staging |
    When I visit the dashboard
    And I visit the resource inventory
    Then I should see a pinned row for "Zebra web"
    When I unpin the resource "Zebra web"
    Then I should not see a pinned row for "Zebra web"
    And the inventory rows should be ordered as:
      | Alpha staging |
      | Zebra web     |
    And the shared demo records should be unchanged

  Scenario: Hide and restore a resource while updating the overview
    When I visit the resource inventory
    And I hide the resource "Alpha staging"
    Then I should see "Resource hidden from your current session."
    And I should see a hidden row for "Alpha staging"
    When I visit the dashboard
    Then the Compute overview should show 1 resource
    When I open a demo inventory URL with visibility "visible" and pinned "all"
    Then the resource results should include "Zebra web"
    And the resource results should not include "Alpha staging"
    When I open a demo inventory URL with visibility "hidden" and pinned "all"
    And I restore the resource "Alpha staging"
    Then the resource results should be empty
    When I visit the dashboard
    Then the Compute overview should show 2 resources
    When I visit the resource inventory
    Then I should not see a hidden row for "Alpha staging"
    And the shared demo records should be unchanged

  Scenario: Guest preferences are isolated between browser sessions
    When I use guest browser "Alice"
    And I visit the resource inventory
    And I pin the resource "Zebra web"
    And I hide the resource "Alpha staging"
    And I use guest browser "Bob"
    And I visit the resource inventory
    Then I should not see a pinned row for "Zebra web"
    And I should not see a hidden row for "Alpha staging"
    And the resource results should be exactly:
      | Alpha staging |
      | Zebra web     |
    When I use guest browser "Alice"
    And I visit the resource inventory
    Then I should see a pinned row for "Zebra web"
    And I should see a hidden row for "Alpha staging"
    And the shared demo records should be unchanged
