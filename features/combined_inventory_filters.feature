@unauthenticated @personalization @guest_inventory
Feature: Combine inventory filters without losing context
  As a developer investigating a workload
  I want search and filters to work together
  So that I can narrow the inventory and adjust one restriction at a time

  Background:
    Given the guest inventory contains these resources:
      | name              | service | region    | state   | group    |
      | checkout-east     | ec2     | us-east-1 | stopped | Checkout |
      | checkout-west     | ec2     | us-west-2 | stopped | Checkout |
      | checkout-healthy  | ec2     | us-east-1 | running | Checkout |
      | checkout-db       | rds     | us-east-1 |         | Checkout |
      | checkout-other    | ec2     | us-east-1 | stopped | Other    |
      | worker-east       | ec2     | us-east-1 | stopped | Checkout |

  Scenario: Search and all selected facets intersect
    When I select the Checkout investigation filters
    Then the resource results should be exactly:
      | checkout-east |
    And the active investigation filters should be preserved
    And the shared demo records should be unchanged

  Scenario: Removing a region filter preserves the other filters and search
    When I select the Checkout investigation filters
    And I remove the "Region us-east-1" filter token
    Then the resource results should be exactly:
      | checkout-east |
      | checkout-west |
    And the inventory search should contain "checkout"
    And the active filter tokens should be:
      | Group: Checkout   |
      | Category: Compute |
      | Health: At risk   |

  Scenario: Clearing search preserves the selected facets
    When I select the Checkout investigation filters
    And I click "Clear search"
    Then the search query should be empty
    And the active investigation filters should be preserved
    And the resource results should be exactly:
      | checkout-east |
      | worker-east   |

  Scenario: Clearing all filters also resets search
    When I select the Checkout investigation filters
    And I click "Clear filters"
    Then the search query should be empty
    And there should be no active filter tokens
    And the resource results should be exactly:
      | checkout-east    |
      | checkout-west    |
      | checkout-healthy |
      | checkout-db      |
      | checkout-other   |
      | worker-east      |

  Scenario: Removing a conflicting filter recovers from an empty result
    When I visit the resource inventory
    And I choose the "Group" facet option "Checkout"
    And I choose the "Category" facet option "Database"
    And I choose the "Region" facet option "us-west-2"
    And I search for "checkout"
    Then I should see "No resources match the current filters."
    And the resource results should be empty
    When I remove the "Region us-west-2" filter token
    Then the resource results should be exactly:
      | checkout-db |
    And the inventory search should contain "checkout"
    And the active filter tokens should be:
      | Group: Checkout    |
      | Category: Database |

  Scenario: All categories resets only the category selection
    When I select the Checkout investigation filters
    And I filter by "All categories"
    Then the resource results should be exactly:
      | checkout-east |
      | checkout-db   |
    And the inventory search should contain "checkout"
    And the active filter tokens should be:
      | Group: Checkout  |
      | Region: us-east-1 |
      | Health: At risk   |

  Scenario: Explicit pinned and visibility URLs combine with search and facets
    When I visit the resource inventory
    And I pin the resource "checkout-east"
    And I pin the resource "worker-east"
    And I hide the resource "checkout-east"
    And I select the Checkout investigation filters
    And I open the current inventory URL with visibility "hidden" and pinned "only"
    Then the resource results should be exactly:
      | checkout-east |
    When I open the current inventory URL with visibility "visible" and pinned "only"
    Then the resource results should be empty
    When I click "Clear search"
    Then the resource results should be exactly:
      | worker-east |
    And the active filter tokens should be:
      | Group: Checkout     |
      | Category: Compute   |
      | Region: us-east-1    |
      | Health: At risk     |
      | Visibility: Visible |
      | Pinned: Only pinned |
