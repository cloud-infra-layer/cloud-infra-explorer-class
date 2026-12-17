Feature: System health monitoring and risk signals
  As a visitor or team member inspecting cloud infrastructure
  I want clear early-warning signals for spend spikes and resource risks
  So that I can spot bad states before they cause outages or surprise bills

  @unauthenticated
  Scenario: Guest sees seeded system health posture and filters at-risk resources
    Given the Sample Environment demo data is seeded
    When I visit the dashboard
    Then the system health posture should be "At Risk"
    And I should see "AWS Bedrock spend accelerating"
    And I should see "demo-app-db has no Multi-AZ failover"
    When I click "View at-risk resources"
    Then the resource results should include "demo-app-db"
    And the resource results should include "Demo staging server"
    And the resource results should not include "Demo web server"

  Scenario: Healthy live environment shows a Healthy posture without false alarms
    Given the application has an empty resource inventory
    And a live environment has healthy compute and database resources
    When I visit the dashboard
    Then the system health posture should be "Healthy"
    And I should see "No active risk signals across stored inventory or monthly spend."
