# Cloud Infrastructure Explorer

Cloud Infrastructure Explorer is a shared AWS inventory dashboard that helps teams browse multi-service resources by category, prioritize what they use most, hide distracting inventory, and review monthly spend trends without modifying AWS infrastructure.

The project is being developed by a four-person team for Columbia University's COMS W4152: Engineering Software-as-a-Service.

## Deployment & Evaluation

- **Live SaaS Deployment (Heroku):** https://cloud-infra-explorer-class-8dbdbc772bf8.herokuapp.com/
- **GitHub Repository:** https://github.com/cloud-infra-layer/cloud-infra-explorer-class

> **Evaluating the Deployed App (Demo Mode & Live AWS):**
> Evaluating the product does **NOT** require an AWS account or AWS credentials.
> Sign in with Google or GitHub OAuth to enter your workspace's seeded, read-only
> `Sample Environment` in Demo Mode: browse category cards, inspect Cost Explorer
> spend trends, and search or filter inventory. When you are ready to view live
> infrastructure, open **Cloud Accounts** (`Connect Account`) to link an AWS
> account via a read-only cross-account IAM role (`sts:AssumeRole` +
> `ExternalId`). Automated RSpec, Minitest, Cucumber, and system suites cover all
> workflows with stubbed/mocked AWS clients.

### What to try on Heroku

1. Open the deployment link above and sign in with **Google** or **GitHub**.
2. In **Demo Mode** (`Sample Environment`), review **Overview** category cards and the **Cost Explorer** chart (try the time ranges), or open **Inventory** to search and filter across categories and regions.
3. To inspect live AWS infrastructure, open **Cloud Accounts**, create a read-only IAM role in your AWS account using the displayed **Account ID**, **External ID**, and read-only policy, then submit the Role ARN to run an async multi-region and Cost Explorer scan.

## Project Overview

Our MVP focuses on a **shared, curated view of the assets a team uses most**.
The intended workflow is to find a resource, pin it for quick access, hide
irrelevant inventory, and restore it when needed. These preferences belong to the
shared team view, not individual user accounts, and do not change resources in AWS.

### Implemented capabilities

| Capability | Current status |
|---|---|
| OAuth login & workspaces | Google and GitHub OAuth (`User`, `UserIdentity`, `Workspace`) scoping accounts and shared curation |
| Connect live AWS accounts | Cross-account `sts:AssumeRole` + `ExternalId` verification, automatic enabled-region discovery, and `"Sample Environment"` Demo Mode fallback |
| Browse multi-service inventory by category | Account-wide Overview cards and `/resources` Inventory for Compute, Storage, Database, and AI / ML (EC2, S3, RDS, Bedrock) |
| Cost Explorer on Overview | Account-scoped monthly spend insights (MoM/YoY) and multi-service chart with time ranges, synced via `CostSync` |
| Search & filter inventory | Search by name/service/ID with multi-select category chips, region filter, visibility (`all`/`visible`/`hidden`), and pinned filters |
| Shared pin/unpin and hide/restore | Feature-flagged UI; workspace-scoped; pinned rows sort first; hide/restore without changing AWS |
| Async refresh & reconciliation | `ScansController` → `EnvironmentScanJob` (`Solid Queue`) → `ScanCoordinator` → `CloudProvider::Adapter` → `ResourceSync` / `CostSync` |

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
| Rails 8.1.4 | Web application framework |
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

Clone the public project:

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

### 5. Initialize the database

Run:

```bash
bin/rails db:prepare
```

This creates or prepares the local database and loads the database schema.

### 6. Start the application

Run:

```bash
bin/rails server
```

Open:

http://localhost:3000

You should see the Rails application running.

Stop the server by pressing `Ctrl+C`.

### 7. Run tests

RSpec is the primary testing focus for course evaluation and new regression
coverage. Existing Minitest tests remain supplementary regression coverage;
Cucumber describes acceptance scenarios. All suites run without live AWS credentials.

RSpec covers inventory models and services, search and personalization, adapter
discovery, ScanCoordinator orchestration, and manual scan requests. Adapter specs
use stubbed SDK clients; coordinator and request specs exercise persistence with
synthetic discovery responses. The suites are not exactly equivalent, and no
line-coverage percentage is claimed. See the coverage map and rubric audit in
[spec/README.md](spec/README.md), and verify results for the submitted commit.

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
*(24 acceptance scenarios covering OAuth login, AWS account onboarding, account-wide Cost Explorer, inventory search/category/region filters, pin/hide/restore, and successful/failed async manual scans with mocked AWS.)*

**4. Rails system-test runner**:

The system-test runner includes a browser-based test for manual scan controls
(when the scan flag is enabled in test), including loading-state feedback and
duplicate-submission prevention at desktop and mobile viewport sizes. Existing
RSpec feature specs use Capybara RackTest and do not independently verify
JavaScript or visual layout.

```bash
bin/rails test:system
```

**5. Full CI Checks (Linting & Security Analysis)**:

Run the complete local CI suite (RuboCop, Brakeman, bundler-audit, and tests):

```bash
bin/ci
```

GitHub Actions runs Rails tests, RSpec, Cucumber, lint, and security checks on pull
requests and pushes to `main`. `bin/ci` also runs all three test suites. See
[RSpec setup and coverage](spec/README.md) for the current coverage boundaries.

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

## Demo inventory and dashboard

After preparing the development database, load fictional resources with:

```bash
bin/rails db:seed
```

Open `/` or `/dashboard` on the running Rails server to view seeded multi-service
inventory and monthly cost trends for the `Sample Environment` demo. Loading seeds
and viewing the dashboard do not call AWS or require AWS credentials.

The `Sample Environment` uses fictional `us-east-1` resources and cost
snapshots. It is separate from the team's live `us-east-2` sandbox. Cost Explorer
follows the selected environment (sibling environments do not share chart data).
Rerunning seeds refreshes demo records while preserving their database IDs and
unrelated inventory. Keep the demo environment's name, provider, and region
stable; changing them can create another demo environment. Manual edits to seeded
resource attributes are overwritten on the next seed run.

The dashboard reads stored records. Running the adapter or
`script/verify_resources.rb` alone returns discovery results without saving them;
the implemented ScanCoordinator workflow persists both inventory and scan history.

**Iteration 3 / Heroku configuration environment variables:**

- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET`: Google OAuth2 app credentials (`/auth/google_oauth2/callback`)
- `GITHUB_CLIENT_ID` / `GITHUB_CLIENT_SECRET`: GitHub OAuth app credentials (`/auth/github/callback`)
- `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_APP_PRINCIPAL_ARN` / `AWS_STS_REGIONAL_ENDPOINTS=regional`: Host IAM identity allowed to call `sts:AssumeRole` on user-connected read-only roles
- `SOLID_QUEUE_IN_PUMA=true`: Runs `Solid Queue` background scan workers inside the single `web` dyno
- `ENABLE_RESOURCE_PERSONALIZATION=true`: Enables pin/unpin/hide/restore actions on live workspace accounts
- `ENABLE_MANUAL_SCANS=true`: Enables background resource & cost scans (`ScansController` + `EnvironmentScanJob`)

To exercise live OAuth login and AWS sandbox scanning locally:

1. Create local OAuth apps pointing to `http://localhost:3000/auth/github/callback` and `http://localhost:3000/auth/google_oauth2/callback`.
2. Sign in to the team sandbox via AWS CLI (`docs/aws-setup.md`):
   ```bash
   aws login --profile cloud-explorer-setup --region us-east-2
   aws sts get-caller-identity --profile cloud-explorer-source
   ```
   Note that `aws sts get-caller-identity` prints an `sts:assumed-role` session ARN, while IAM role trust policies require the underlying IAM role ARN (`arn:aws:iam::821058455060:role/managed/AccountFullAccessRole`).
3. Export the required environment variables in the same shell before booting Rails:
   ```bash
   export GOOGLE_CLIENT_ID="your-google-client-id"
   export GOOGLE_CLIENT_SECRET="your-google-client-secret"
   export GITHUB_CLIENT_ID="your-github-client-id"
   export GITHUB_CLIENT_SECRET="your-github-client-secret"

   export AWS_PROFILE="cloud-explorer-source"
   export AWS_STS_REGIONAL_ENDPOINTS="regional"
   export AWS_APP_PRINCIPAL_ARN="arn:aws:iam::821058455060:role/managed/AccountFullAccessRole"

   export SOLID_QUEUE_IN_PUMA="true"
   export ENABLE_MANUAL_SCANS="true"
   export ENABLE_RESOURCE_PERSONALIZATION="true"

   bin/rails server
   ```
4. In the AWS IAM Console (`821058455060`), create a role (e.g. `CloudInfraExplorerReadOnly`) trusting `AWS_APP_PRINCIPAL_ARN` with the `ExternalId` shown on `/environments/new`, attach `config/aws/read-only-policy.json` (or `ReadOnlyAccess`), ensure Cost Explorer is enabled in AWS Billing if testing spend charts, and paste the Role ARN into the form.

Missing flags disable those endpoints (404 / UI hidden). Rails CSRF protection
remains enabled on write forms. Hidden state is a presentation preference, not an
access-control boundary.

## Development Status

Iteration 3 delivers OAuth authentication (`Google` / `GitHub`), workspace isolation, read-only `Sample Environment` Demo Mode onboarding, cross-account AWS IAM role connection (`sts:AssumeRole` + `ExternalId`), asynchronous multi-region & Cost Explorer discovery via `Solid Queue`, category-based inventory browsing/search, and workspace-scoped pin/hide/restore curation.

Automated RSpec, Minitest, Cucumber, and browser system suites cover OAuth sign-in, account onboarding, workspace isolation, Cost Explorer, search/personalization, and async scan controls with stubbed/mocked AWS SDK responses. Live AWS sandbox connectivity is verified separately from automated CI.

## Team

Developed by a four-person Columbia University team for **COMS W4152: Engineering Software-as-a-Service** (Fall 2026):

| Member Name | Columbia UNI | Project Responsibility / Role | GitHub Handle |
|---|---|---|---|
| **Geonsik Moon** | `gm3239` | Cloud Integration & AWS Discovery | [@gsmoon97](https://github.com/gsmoon97) |
| **Ian Choi** | `ic2561` | Frontend & Product Development | [@IanJChoi](https://github.com/IanJChoi) |
| **Samuel Lee** | `sl5806` | Application & Data Architecture | [@slee4456](https://github.com/slee4456) |
| **Brayden Adcox** | `ba2851` | Technical Lead & Integration Engineering | [@braydenadcox](https://github.com/braydenadcox) |

Repository: https://github.com/cloud-infra-layer/cloud-infra-explorer-class


