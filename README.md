# Cloud Infrastructure Explorer

Cloud Infrastructure Explorer is a shared AWS inventory dashboard that helps teams browse multi-service resources by category, prioritize what they use most, hide distracting inventory, and review monthly spend trends without modifying AWS infrastructure.

The project is being developed by a four-person team for Columbia University's COMS W4152: Engineering Software-as-a-Service.

## Deployment & Evaluation

- **Live SaaS Deployment (Heroku):** https://cloud-infra-explorer-class-8dbdbc772bf8.herokuapp.com/
- **GitHub Repository:** https://github.com/cloud-infra-layer/cloud-infra-explorer-class

> **Evaluating the Deployed App (Guest Demo Mode & Live AWS):**
> Evaluating the product does **NOT** require signing in or an AWS account.
> Open the live URL directly as a guest to enter the seeded, read-only
> `Sample Environment` in Demo Mode: inspect **System Health**,
> explore **Resource Groups**, review **Cost Explorer** spend trends,
> search and filter inventory, pin/hide resources, create or edit resource groups,
> and simulate a refresh. Demo changes are isolated to the browser session and
> never modify the shared seed data or AWS. Sign in with **Google** or **GitHub**
> OAuth to open **Cloud Accounts** (`Connect Account`) and link an AWS account
> via a read-only cross-account IAM role (`sts:AssumeRole` + `ExternalId`).
> Connected accounts support persistent workspace-scoped groups and curation.
> Automated tests use synthetic data and stubbed/mocked AWS clients.

### What to try on Heroku

1. Open the deployment link above—no login required—to land directly on **Overview** in **Demo Mode** (`Sample Environment`).
2. Review **System Health** (click **View at-risk resources** to jump to filtered Inventory), open a **Resource Groups** card (e.g., `3-Tier Web Application`, `GenAI Inference Lab`) to inspect its members, summary, estimated costs, and risks, and try the **Cost Explorer** time ranges.
3. In **Inventory**, combine filters and test session-scoped pin/unpin and hide/restore. Create, edit, or delete a demo group, simulate a refresh on **Overview**, or open a sample resource's AWS Console prompt. None of these actions changes AWS infrastructure.
4. Sign in with **Google** or **GitHub** to open **Cloud Accounts**, then create a read-only IAM role in your AWS account using the displayed **Account ID**, **External ID**, and read-only policy (and activate **IAM user and role access to Billing information** + open **Cost Explorer** once), and submit the Role ARN to run an async multi-region and Cost Explorer scan. Connected accounts support persistent workspace-scoped custom resource groups.

## Project Overview

Our MVP focuses on a **shared, curated view of the assets a team uses most**.
The intended workflow is to find a resource, pin it for quick access, hide
irrelevant inventory, and restore it when needed. These preferences belong to the
shared team view, not individual user accounts, and do not change resources in AWS.

### Implemented capabilities

| Capability | Current status |
|---|---|
| Guest Demo Mode & OAuth workspaces | Unauthenticated visitors land on `Sample Environment`; Google and GitHub OAuth (`User`, `UserIdentity`, `Workspace`) scope live accounts and shared curation |
| System Health & Risk Signals | PostgreSQL-only `HealthEvaluator` flags cost MoM acceleration, high/idle/stopped EC2, Single-AZ/degraded RDS, and live partial/failed scans with `health=at_risk` inventory filtering |
| Resource Groups | Named, environment-scoped groups with optional summaries, checkbox-based member selection, inventory filtering, member health rollups and estimated costs; session-only CRUD in Demo Mode and persistent workspace-scoped CRUD for connected accounts |
| Connect live AWS accounts | Cross-account `sts:AssumeRole` + `ExternalId` verification, automatic enabled-region discovery, and `"Sample Environment"` Demo Mode fallback |
| Browse multi-service inventory by category | Account-wide Overview cards and `/resources` Inventory for Compute, Storage, Database, and AI / ML (EC2, S3, RDS, Bedrock) with inline summaries and HTTPS console links |
| Cost Explorer on Overview | Account-scoped monthly spend insights (MoM/YoY) and multi-service chart with time ranges, synced via `CostSync`, plus `cost_access_denied` Billing IAM guidance |
| Search & filter inventory | Unified filter bar with search by name/service/ID, multi-select categories, group, region, health (`all`/`at_risk`), and visibility/pinned filters, with removable active filter tokens |
| Shared pin/unpin and hide/restore | Feature-flagged UI; workspace-scoped in PostgreSQL (session-scoped in Demo Mode); pinned rows sort first without changing AWS |
| Async refresh & reconciliation | `ScansController` → `EnvironmentScanJob` (`Solid Queue`) → `ScanCoordinator` → `CloudProvider::Adapter` → `ResourceSync` / `CostSync`; Demo Mode simulates refresh feedback without calling AWS |

**Team sandbox region:** `us-east-2` (US East, Ohio), where the team's AWS test sandbox is permitted by SCP. After verifying a connected IAM role via STS (`AWS_REGION` / `us-east-1`), the adapter discovers enabled AWS regions via `ec2:DescribeRegions`, scans regional services concurrently across them (tolerating region-scoped SCP denials when a service succeeds in at least one region), and runs account-wide `s3:ListAllMyBuckets` against an accessible region.

The application uses a Ruby on Rails monolith with PostgreSQL. Views read
PostgreSQL rather than calling AWS directly. When `ENABLE_MANUAL_SCANS` is on,
manual refresh follows:

`ScansController → EnvironmentScanJob (Solid Queue) → ScanCoordinator → CloudProvider::Adapter → ResourceSync / CostSync → PostgreSQL`

ScansController creates a running Scan and enqueues `EnvironmentScanJob` (while preventing duplicate concurrent refreshes). ScanCoordinator assumes the workspace's target IAM role, requests account-wide discovery, passes successful service results to ResourceSync, syncs monthly Cost Explorer data (subject to a 12-hour cooldown), and persists status, counts, timestamps, and safe errors without leaking SDK details. ResourceSync updates existing resources in place, preserving database IDs and personalization. Failed services and resources absent from a scan do not erase stored inventory on scan failure.

See [AWS development setup](docs/aws-setup.md) for optional local AWS sandbox CLI setup. This
is not required to evaluate the seeded `Sample Environment` demo or run the automated test suites.

## Technology Stack

| Technology | Purpose |
|---|---|
| Ruby 3.3.14 | Programming language |
| Rails 8.1.4.1 | Web application framework |
| PostgreSQL 15+ | Relational database |
| HTML / CSS / JavaScript | Frontend |
| Git / GitHub | Version control and collaboration |
| GitHub Actions | Continuous integration |
| AWS SDK for Ruby | Read-only discovery (EC2, S3, RDS, Bedrock) and Cost Explorer |

## Local Development Setup

These instructions use Ubuntu Linux, including Ubuntu through Windows Subsystem for Linux (WSL2).

macOS developers can use the same Ruby and Rails commands after installing the equivalent dependencies.

### 1. Install prerequisites

Required software:

- Git
- Ruby 3.3.14
- PostgreSQL 15+
- Bundler
- Required system libraries for Rails

**Windows developers:** Install WSL2 and Ubuntu first:

```powershell
wsl --install -d Ubuntu
```

Restart your computer if prompted, then open Ubuntu.

Inside Ubuntu, install system dependencies:

```bash
sudo apt update

sudo apt install -y \
  git curl build-essential autoconf bison \
  libssl-dev libyaml-dev libreadline-dev zlib1g-dev \
  libffi-dev libgmp-dev libpq-dev \
  libvips pkg-config
```

Install Ruby using [rbenv](https://github.com/rbenv/rbenv) and its [ruby-build](https://github.com/rbenv/ruby-build) plugin.

Once rbenv is configured, install the project Ruby version:

```bash
rbenv install 3.3.14
rbenv global 3.3.14
```

Confirm Ruby is installed:

```bash
ruby --version
```

Expected version: `3.3.14`.

Install Bundler if it is not already available:

```bash
gem install bundler
```

### 2. Clone the repository

Clone the project repository:

```bash
mkdir -p ~/GitHub
cd ~/GitHub

git clone https://github.com/cloud-infra-layer/cloud-infra-explorer-class.git
cd cloud-infra-explorer-class
```

For Windows developers using WSL2, keep the project inside the Ubuntu filesystem rather than `/mnt/c/` for better development performance.

### 3. Install Ruby dependencies

From the project directory, run:

```bash
bundle install
```

This installs the gems specified in `Gemfile` and `Gemfile.lock`.

### 4. Configure PostgreSQL

Install PostgreSQL if necessary:

```bash
sudo apt install -y postgresql postgresql-contrib
```

Start the database service:

```bash
sudo service postgresql start
```

Create a PostgreSQL role for your local Linux user if one does not already exist:

```bash
sudo -u postgres createuser --createdb "$USER"
```

This configures a local development role capable of creating the application databases.

The application's default development configuration uses local PostgreSQL. Production database credentials should be provided through environment variables.

To note: The codebase utilizes ```nulls_not_distinct: true``` and ```NULLS NOT DISTINCT```, and they were only introduced starting from postgresql 15.

### 5. Initialize and seed the database

Run:

```bash
bin/rails db:prepare
bin/rails db:seed
```

`db:prepare` creates the local database and loads the schema. `db:seed` loads fictional `us-east-1` resources, monthly spend snapshots (including the Nov 2026 `Amazon Bedrock` spend trend), and 3 seeded `ResourceGroup` saved views into the read-only `Sample Environment` for Demo Mode (no AWS credentials required; rerunning seeds is idempotent while keeping Demo Mode pin/hide, group changes, and simulated refresh state isolated to each user's HTTP session).

### 6. Configure OAuth and AWS (Optional for Live Accounts)

To evaluate Guest Demo Mode (`Sample Environment`) locally, neither OAuth keys nor AWS credentials are required. To sign in locally and enable live cross-account AWS scanning locally or on Heroku, configure the following environment variables:

- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET`: Google OAuth2 app credentials (`/auth/google_oauth2/callback`)
- `GITHUB_CLIENT_ID` / `GITHUB_CLIENT_SECRET`: GitHub OAuth app credentials (`/auth/github/callback`)
- `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_APP_PRINCIPAL_ARN` / `AWS_REGION=us-east-1` / `AWS_STS_REGIONAL_ENDPOINTS=regional`: Internal host IAM user credentials allowed to call `sts:AssumeRole` on user-connected read-only roles
- `SANDBOX_DEMO_ROLE_ARN` / `SANDBOX_DEMO_EXTERNAL_ID` (optional): Shared read-only sandbox role ARN and server-side External ID so evaluators without an AWS account can paste `SANDBOX_DEMO_ROLE_ARN` on `/environments/new` without matching their random workspace External ID
- `SOLID_QUEUE_IN_PUMA=true` (optional for single-process local development only; leave unset on Heroku where the `Procfile` `worker` dyno runs `bundle exec ./bin/jobs` independently)
- `ENABLE_RESOURCE_PERSONALIZATION=true`: Enables pin/unpin/hide/restore actions (PostgreSQL-backed on live accounts; session-only in Demo Mode)
- `ENABLE_MANUAL_SCANS=true`: Enables background resource and cost scans (`ScansController` + `EnvironmentScanJob`)

#### Internal Setup (App Host IAM User, One-Time Operator Step)

End users never create an IAM user or access keys. Only the app operator provisions one minimal IAM user for the Rails/Heroku server:

1. In **AWS IAM → Users → Create user**, create `cloud-infra-explorer-app` with **no Console login**.
2. Attach a minimal inline policy granting **only** `sts:AssumeRole` (`Resource: "*"`) and zero direct EC2/S3/RDS/Cost permissions.
3. Under **Security credentials → Access keys → Create access key** (**Application running outside AWS**), generate `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`.
4. Set `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_APP_PRINCIPAL_ARN=arn:aws:iam::<APP_ACCOUNT_ID>:user/cloud-infra-explorer-app`, `AWS_REGION=us-east-1`, and `AWS_STS_REGIONAL_ENDPOINTS=regional` in Heroku Config Vars (or your local shell).
5. *(Optional for evaluators without an AWS account)* Create a shared read-only role `CloudInfraExplorerReadOnly` in the team sandbox trusting `AWS_APP_PRINCIPAL_ARN` with a chosen secret `sts:ExternalId`, and set `SANDBOX_DEMO_ROLE_ARN` and `SANDBOX_DEMO_EXTERNAL_ID` on the server.

#### External Setup (Customer / Tester Read-Only IAM Role)

Any end user connecting an AWS account follows the instructions displayed on `/environments/new`:

1. Open **AWS Console → IAM → Roles → Create role**.
2. Choose **AWS account → Another AWS account**, enter the server's **Account ID** displayed on `/environments/new`, check **Require external ID**, and paste the workspace's **External ID**.
3. Attach AWS-managed `ReadOnlyAccess` or create a custom JSON policy using `config/aws/read-only-policy.json` (or deploy `config/aws/cloudformation-readonly-role.yaml`).
4. For Cost Explorer spend sync (required even with `ReadOnlyAccess`), as the AWS root user (or billing-authorized admin) open **AWS Billing and Cost Management → Account settings**, turn on **IAM user and role access to Billing information** (*Activate IAM Access*), and open **Cost Explorer** once to initialize spend tracking.
5. Name the role (e.g., `CloudInfraExplorerReadOnly`), click **Create role**, and paste the role's **ARN** into `/environments/new`.

Missing feature flags return `404` and hide the corresponding controls. Rails CSRF protection remains enforced on all write forms, and hidden inventory is a presentation preference rather than an access-control boundary.

### 7. Start the application

For guest-only evaluation after seeding, enable personalization and start Rails without OAuth or AWS credentials:

```bash
export ENABLE_RESOURCE_PERSONALIZATION="true"
bin/rails server
```

For optional live-account evaluation, configure local OAuth app keys (callback URLs `http://localhost:3000/auth/google_oauth2/callback` and `http://localhost:3000/auth/github/callback`), internal IAM user credentials and the following flags before starting Rails:

```bash
export GOOGLE_CLIENT_ID="your-google-client-id"
export GOOGLE_CLIENT_SECRET="your-google-client-secret"
export GITHUB_CLIENT_ID="your-github-client-id"
export GITHUB_CLIENT_SECRET="your-github-client-secret"

# Optional: needed for live AWS scanning
export AWS_ACCESS_KEY_ID="your-app-user-key-id"
export AWS_SECRET_ACCESS_KEY="your-app-user-secret"
export AWS_APP_PRINCIPAL_ARN="arn:aws:iam::<APP_ACCOUNT_ID>:user/cloud-infra-explorer-app"
export AWS_REGION="us-east-1"
export AWS_STS_REGIONAL_ENDPOINTS="regional"

export SOLID_QUEUE_IN_PUMA="true"
export ENABLE_MANUAL_SCANS="true"
export ENABLE_RESOURCE_PERSONALIZATION="true"

bin/rails server
```

Open http://localhost:3000 in your browser. Stop the server with `Ctrl+C`.

### 8. Run tests

RSpec is the primary testing focus for course evaluation and new regression
coverage. Existing Minitest tests remain supplementary regression coverage;
Cucumber describes acceptance scenarios. All suites run without live AWS credentials.

RSpec covers inventory models and services, search and personalization, adapter
discovery, ScanCoordinator orchestration, and manual scan requests. Adapter specs
use stubbed SDK clients; coordinator and request specs exercise persistence with
synthetic discovery responses. SimpleCov measures combined line coverage across
RSpec, Minitest, and Cucumber; this is not an RSpec-only percentage. See the
coverage map, latest recorded CI results, and limitations in
[spec/README.md](spec/README.md). Verify CI for the submitted commit.

Prepare the test database, then run suites sequentially:

```bash
RAILS_ENV=test bin/rails db:prepare
```

**1. RSpec (primary suite)**:

```bash
bundle exec rspec
```

See [RSpec setup and coverage](spec/README.md) for local commands and test mapping.

**2. Minitest (supplementary regression suite)**:

```bash
bin/rails test
```

**3. Cucumber User Stories (Acceptance & Feature BDD)**:

```bash
bundle exec cucumber
```
*(42 acceptance scenarios covering guest Demo Mode, session-isolated guest personalization & combined inventory filters, simulated demo refresh, OAuth login, AWS account onboarding & Billing IAM Access diagnostics, system health signals, resource groups, account-wide Cost Explorer, inventory search/category/region filters, pin/hide/restore, and successful/failed async manual scans with mocked AWS.)*

**4. Rails system-test runner**:

The system-test runner includes a browser-based test for manual scan controls
(when the scan flag is enabled in test), including loading-state feedback and
duplicate-submission prevention at desktop and mobile viewport sizes. Existing
RSpec feature specs use Capybara RackTest and do not independently verify
JavaScript or visual layout.

```bash
bin/rails test:system
```

**5. Merged SimpleCov Coverage & Full CI Checks:**

SimpleCov is configured in `.simplecov` and wired into Minitest, RSpec, and Cucumber. To generate the merged coverage report locally without stale slices, run the three suites sequentially:

```bash
rm -rf coverage
bin/rails test
bundle exec rspec
bundle exec cucumber
```

Inspect `coverage/.last_run.json` and `coverage/index.html` after Cucumber finishes. GitHub Actions runs all three suites in the `test` job, enforces the merged line-coverage floor (`COVERAGE_MINIMUM_LINE=91.0` via `ENFORCE_COVERAGE=true`), and uploads `coverage/` as the `simplecov-report` artifact.

Run the complete local CI suite (RuboCop, Brakeman, bundler-audit, tests, and seeds):

```bash
bin/ci
```

GitHub Actions runs Rails tests, RSpec, Cucumber, system tests, lint, and security checks on pull requests and pushes to `main`. See [RSpec setup and coverage](spec/README.md) for the current coverage boundaries.

### Project launch CI baseline

[GitHub Actions CI run #196](https://github.com/cloud-infra-layer/cloud-infra-explorer-class/actions/runs/49971636673)
passed for commit `1cc521a`, with the following results:

| Suite or check | Result |
|---|---|
| RSpec | 322 examples, 0 failures |
| Minitest | 150 runs, 1,672 assertions, 0 failures or errors |
| Cucumber | 42 scenarios and 385 steps, all passed |
| Merged SimpleCov line coverage | 93.05% (91.00% project minimum) |
| Rails system tests, lint and security checks | Passed |

This is a point-in-time result for the linked commit, not a claim that later commits
have passed. The coverage percentage combines the three non-system suites.

## Git Workflow

All development should happen on feature branches rather than directly on `main`.

### 1. Update your local repository

```bash
git switch main
git pull origin main
```

### 2. Create a feature branch

```bash
git switch -c feature/your-feature-name
```

Examples:

- `feature/aws-ec2-discovery`
- `feature/resource-dashboard`
- `feature/database-models`
- `feature/resource-search`

### 3. Make changes and test them

Implement your feature locally.

Run the relevant tests before submitting your work.

### 4. Commit your changes

```bash
git add .
git commit -m "Add resource dashboard"
```

Use descriptive commit messages.

### 5. Push your branch

```bash
git push -u origin feature/your-feature-name
```

### 6. Open a pull request

On GitHub:

1. Open the repository's **Pull Requests** tab.
2. Select **New pull request**.
3. Choose your feature branch and target `main`.
4. Describe your changes and how you tested them.
5. Request a review from another team member.

**Team convention:** Avoid merging your own PR without review. Merge only after required checks pass and review feedback is resolved.

After merging, teammates should pull the latest `main` before starting new work.

## Project Structure

```text
app/
  controllers/     Request handling
  models/          Application data models
  services/        AWS discovery, scan coordination, and inventory synchronization
  views/           HTML templates
  javascript/      Frontend JavaScript
  jobs/            Background job definitions

config/            Application configuration
db/                Database schema and migrations
spec/              Primary RSpec model, request, service, and feature coverage
test/              Supplementary Minitest regression coverage
features/          Cucumber acceptance scenarios
.github/workflows/ GitHub Actions CI
Gemfile            Ruby dependencies
```

Cross-component interfaces and frontend handoff details are documented in
[integration contracts](docs/integration-contracts.md).

## Security Guidelines

**Never commit credentials or secrets to GitHub.**

Do not commit:

- AWS access keys or secret access keys.
- Rails `config/master.key`.
- `.env` files containing credentials.
- Database passwords.
- API tokens or other private keys.

Use environment variables or approved secret-management mechanisms.

AWS access must initially be read-only and limited to the resources needed for the MVP.

Before committing changes, inspect the staged files:

```bash
git diff --cached --name-only
```

If credentials are accidentally committed, notify the team immediately and rotate the affected credentials.

## Troubleshooting

**PostgreSQL connection failure**

Make sure PostgreSQL is running:

```bash
sudo service postgresql start
pg_isready
```

**Database does not exist**

Run:

```bash
bin/rails db:prepare
```

**Missing Ruby gems**

Run:

```bash
bundle install
```

**Rails server does not start**

Check that you're in the project directory and using the correct Ruby version:

```bash
ruby --version
bundle exec rails --version
```

**Port 3000 already in use**

Stop the other Rails server, or run:

```bash
bin/rails server -p 3001
```

Then open http://localhost:3001.

## Team

Developed by a four-person Columbia University team for **COMS W4152: Engineering Software-as-a-Service** (Fall 2026):

| Member Name | Columbia UNI | Project Responsibility / Role | GitHub Handle |
|---|---|---|---|
| **Geonsik Moon** | `gm3239` | Cloud Integration & AWS Discovery | [@gsmoon97](https://github.com/gsmoon97) |
| **Ian Choi** | `ic2561` | Frontend & Product Development | [@IanJChoi](https://github.com/IanJChoi) |
| **Samuel Lee** | `sl5806` | Application & Data Architecture | [@slee4456](https://github.com/slee4456) |
| **Brayden Adcox** | `ba2851` | Technical Lead & Integration Engineering | [@braydenadcox](https://github.com/braydenadcox) |

Repository: https://github.com/cloud-infra-layer/cloud-infra-explorer-class


