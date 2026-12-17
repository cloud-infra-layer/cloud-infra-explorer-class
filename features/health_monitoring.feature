Feature: System health monitoring and risk signals
  As a visitor or team member inspecting cloud infrastructure
  I want clear early-warning signals for spend spikes and resource risks
  So that I can spot bad states before they cause outages or surprise bills

  @unauthenticated
  Scenario: Guest sees seeded system health risks and filters at-risk resources
    Given the Sample Environment demo data is seeded
    When I visit the dashboard
    Then I should see "1 critical · 2 warnings" in the system health panel
    And I should see "AWS Bedrock spend accelerating"
    And I should see "demo-app-db has no Multi-AZ failover"
    When I click "View at-risk resources"
    Then the resource results should include "demo-app-db"
    And the resource results should include "Demo staging server"
    And the resource results should not include "Demo web server"
    When I expand the health details for "demo-app-db"
    Then I should see "Last scan shows Single-AZ deployment; an Availability Zone disruption can interrupt database access."

  Scenario: Healthy live environment shows no active risk signals without false alarms
    Given the application has an empty resource inventory
    And a live environment has healthy compute and database resources
    When I visit the dashboard
    Then I should see "No active risk signals" in the system health panel
