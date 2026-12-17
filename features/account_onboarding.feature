@onboarding
Feature: OAuth sign-in, AWS account onboarding, and account-wide scope
  As a cloud user
  I want to sign in with OAuth, connect my AWS account via IAM role, and view account-wide inventory
  So that I only see my own live infrastructure and permissions clearly

  @unauthenticated
  Scenario: Unauthenticated visitor explores Demo Mode first, while live accounts require OAuth sign-in
    Given a Sample Environment exists with a demo resource "Demo web server"
    When I visit the dashboard
    Then I should see "Demo Mode"
    And I should see "Sample Environment"
    And I should see a "Sign in" link
    When I visit the resource listing
    Then the resource results should include "Demo web server"
    When I visit the cloud accounts page
    Then I should be on the login page
    When I sign in with Google
    Then I should see "Demo Mode"
    And I should see "Connect Account"

  @manual_scan
  Scenario: Connecting a live AWS account verifies STS, runs initial discovery, and filters by region
    Given a Sample Environment exists
    And AWS STS role verification will succeed for account "821058455060"
    And AWS discovery finds resources across regions with partial RDS permission denial
    When I visit the new AWS account page
    And I connect the AWS account "Team Sandbox" with role "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    Then I should not see "Demo Mode"
    And I should see "Team Sandbox"
    And I should see "No read access"
    When I visit the resource listing
    And I filter inventory by region "us-east-2"
    Then the resource results should include "ohio-web"
    And the resource results should not include "virginia-bucket"

  @manual_scan
  Scenario: Cost Explorer access denial shows Billing IAM Access remediation steps
    Given a Sample Environment exists
    And AWS STS role verification will succeed for account "821058455060"
    And AWS discovery succeeds while Cost Explorer denies access
    When I visit the new AWS account page
    And I connect the AWS account "Billing Check" with role "arn:aws:iam::821058455060:role/CloudInfraExplorerReadOnly"
    Then I should see "No read access to Cost Explorer"
    And I should see "IAM user and role access to Billing information"
