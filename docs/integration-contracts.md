# Cloud Infrastructure Explorer: Integration Contracts

## 1. AWS Resource Contract

Every AWS resource discovered by our application must be converted into a consistent format before being stored in PostgreSQL.

### Resource Fields

| Field | Type | Description |
|---|---|---|
| provider | String | Cloud provider, initially "aws" |
| resource_id | String | Unique provider-assigned resource identifier |
| service | String | AWS service, initially "ec2" or "s3" |
| name | String | Human-readable resource name |
| region | String, nullable | AWS region when applicable |
| metadata | Hash | Additional non-secret resource properties |
| console_url | String, nullable | Direct AWS Console link when available |

These seven fields are the only discovery payload. PostgreSQL resource rows may also store application-owned columns such as shared personalization flags (`pinned`, `hidden`). The adapter must never emit those fields, and ResourceSync must reject them if they appear in a discovery batch. Persistence updates discovery attributes in place so personalization and database IDs survive repeated scans.

### Example EC2 Resource

```ruby
{
  provider: "aws",
  resource_id: "i-0123456789abcdef0",
  service: "ec2",
  name: "production-server",
  region: "us-east-2",
  metadata: {
    instance_type: "t3.micro",
    state: "running"
  },
  console_url: "https://console.aws.amazon.com/ec2/"
}
```

### Integration Rules

1. AWS-specific API calls belong in the cloud provider adapter.
2. The adapter returns normalized resource records using this contract.
3. The application stores records in PostgreSQL.
4. The frontend reads stored records rather than calling AWS directly.
5. Failed scans must not delete previously discovered resources.
6. No AWS credentials or sensitive metadata may be stored in resource records.

### Initial Scope

- Provider: AWS
- Region: one region per scan, supplied by the selected environment; the team sandbox uses `us-east-2` (US East, Ohio)
- Resource types: EC2 instances and S3 buckets
- Access: Read-only
- Scanning: Manually triggered



## 2. Cloud Provider Adapter Contract

The cloud provider adapter retrieves AWS resources and passes
normalized data to the Rails backend.

### Interface

Class: CloudProvider::Adapter

Method: list_resources(connection_context)

### Input

connection_context contains:
- provider: "aws"
- region: "us-east-2"
- resource_types: ["ec2", "s3"]

Request `["ec2"]`, `["s3"]`, or `["ec2", "s3"]`. Both services require the selected environment's explicit region.
The adapter accepts symbol or string hash keys; values use the strings shown above.
The region must be an AWS region code supplied by the selected environment, such as `us-east-2` or `eu-west-1`. The adapter passes it to the SDK and includes it in returned resources. Region format validation does not establish service availability or account access; AWS permissions and region availability determine whether discovery succeeds. Scans do not enumerate other regions automatically.

AWS credentials must be obtained securely from the environment,
not passed through or stored in application resource records.

### Output

The method returns:

- resources: Array of normalized resource records
- errors: Array of structured error records

Each resource follows the AWS Resource Contract in Section 1.

Each error includes:
- resource_type: The affected service
- code: A machine-readable error identifier
- message: A safe, human-readable explanation

### Rules

1. AWS SDK calls remain inside the provider adapter.
2. The adapter must not write directly to PostgreSQL.
3. The Rails backend handles persistence and scan status.
4. Errors must not be interpreted as an empty inventory.
5. Failed scans must preserve previously stored resources.

### Adapter behavior

- `CloudProvider::Adapter` is implemented in `app/services/cloud_provider/adapter.rb`.
- EC2 discovery reads all response pages and reservations. It uses the `Name` tag,
  falling back to the instance ID when the tag is missing or blank.
- Console links are generated for regions recognized by the installed SDK in the commercial AWS partition. Other regions return `console_url: nil` rather than an incorrect link.
- Discovery does not filter by sandbox account, test tags, instance ID, instance type, or state. Credentials determine the account being scanned.
- Metadata includes only `instance_type` and `state`; arbitrary tags and raw AWS
  responses are not copied into metadata.
- A successful empty discovery returns `{ resources: [], errors: [] }`.
- If any page fails, all results for that service are discarded and a safe structured error is returned. An error is not proof that resources disappeared.
- Unsupported types produce `unsupported_resource_type`. Successful results from either service are preserved when the other service fails. The backend must not treat the overall scan as a complete successful inventory or delete missing resources based on it.
- Expected failures use `credentials_unavailable`, `aws_api_error`, `network_error`, or `invalid_resource`, with the affected service as `resource_type`. Raw exception messages are not returned. Invalid input uses `invalid_context` and `resource_type: "connection"`.
- This adapter performs no database writes and does not implement scan status,
  reconciliation, or historical snapshots.


## 3. Component Ownership

### Cloud Integration Developer
- Implements CloudProvider::Adapter
- Handles AWS SDK requests and API errors
- Returns normalized resource records
- Does not write to PostgreSQL

### Application & Data Developer
- Implements Resource and Scan models
- Handles persistence and database migrations
- Implements ResourceNormalizer and inventory updates
- Preserves existing resources when scans fail

### Frontend & Product Developer
- Builds Rails views and user interactions
- Displays resources from the Rails backend
- Does not call AWS APIs directly

### Technical Lead & Integration Engineer
- Implements ScanCoordinator
- Connects the adapter to the persistence layer
- Reviews cross-component integration
- Coordinates integration testing

## 4. Sprint 1 Dashboard Contract

`GET /` and `GET /dashboard` render `DashboardController#index` using
`app/views/dashboard/index.html.erb`. The named route helper is `dashboard_path`.
The existing `/home/index` placeholder route remains available.

The controller reads stored AWS EC2 and S3 resources across **all environments**.
It does not initiate scans or call the cloud provider adapter. Resources are
ordered by name, then database ID, and their environments are preloaded.
Records with the same AWS identifier in different environments remain separate;
the prototype displays environment names to distinguish them.

### Variables available to the view

| Variable | Shape | Empty inventory |
|---|---|---|
| `@resources_by_service` | Hash from service string to an array of Resource objects | `{ "ec2" => [], "s3" => [] }` |
| `@resource_counts` | Hash from service string to its stored resource count | `{ "ec2" => 0, "s3" => 0 }` |

Both service keys always exist. Counts are derived from the same resource arrays
shown by the view. No seed data is required for the page to render successfully.

The initial template provides category anchors, counts, basic resource tables,
and empty-state messages. The frontend developer can iterate on presentation
using this interface. Category anchors are sections on the dashboard; separate
category listing routes are not part of Issue #11. Environment filtering,
pagination, authentication, and live scanning are separate work. This prototype
loads the small Sprint 1 inventory into memory and does not provide per-user
environment isolation.



---

# 5. Sprint 2 Integration Contracts

## Objective

Sprint 2 connects AWS discovery to persistent inventory and the Rails frontend.

The intended workflow is:

User → Rails Controller → ScanCoordinator → CloudProvider::Adapter
                                      ↓
                                ResourceSync
                                      ↓
                                  PostgreSQL
                                      ↓
                                   Dashboard

All cloud access remains read-only.

## 5.1 Component Ownership

### Cloud Integration (GS)

Owns:
- `app/services/cloud_provider/`
- AWS SDK interactions
- EC2 and S3 discovery
- Provider-specific error handling
- Mocked AWS API tests
- AWS setup documentation

The adapter never writes to PostgreSQL.

### Application & Data (Sam)

Owns:
- `app/models/scan.rb`
- `app/models/resource.rb`
- Database migrations
- `app/services/resource_sync.rb`
- Scan persistence and resource upserts
- Database and service tests

Persistence services never call AWS APIs.

### Frontend & Product (Ian)

Owns:
- Rails views and frontend components
- Manual scan controls
- Scan status and error presentation
- Resource listings and dashboard updates
- Frontend and integration tests

Frontend views never call AWS APIs directly.

### Technical Direction & Integration (Brayden)

Owns:
- `app/services/scan_coordinator.rb`
- Scan orchestration
- `app/controllers/scans_controller.rb`
- Integration contracts
- Cross-component integration tests
- CI verification and deployment

## 5.2 Cloud Provider Adapter

Existing interface:

CloudProvider::Adapter#list_resources(connection_context)

Input:

{
  provider: "aws",
  region: "us-east-2",
  resource_types: ["ec2", "s3"]
}

Output:

{
  resources: [...],
  errors: [...]
}

Each resource must follow the normalized resource contract in Section 1.

Each error must contain:
- resource_type
- code
- message

EC2 and S3 discovery are supported. Each request requires one explicit region, including S3-only requests. Missing or malformed regions fail before any AWS client is created. There is no implicit account-wide scan or fallback to the sandbox region.

EC2 calls the selected region's `DescribeInstances` endpoint with pagination. S3 calls paginated `ListBuckets` using `bucket_region` equal to the selected region and a matching regional client. S3 returns account-owned general-purpose buckets only; directory buckets and buckets owned by another account are out of scope.

S3 resource mapping uses the bucket name for both `resource_id` and `name`, `BucketRegion` for `region`, and an empty metadata hash. No object contents, tags, or raw SDK responses are retrieved. The list response provides the region; no `HeadBucket` or `GetBucketLocation` calls are made. Console links are included for recognized commercial AWS regions and otherwise remain null.

Both services require a nonblank resource identifier. S3 also requires a returned region matching the requested region. Missing or inconsistent required fields produce `invalid_resource`; the adapter does not guess a region, silently skip records, or return a bucket with `region: nil`. Optional fields do not cause service failure.

Discovery is all-or-nothing within each service: a failed page or invalid required field discards that service's results. The other service is still attempted, and its successful results are retained, including valid empty results. An error identifies the failed service so the coordinator can distinguish partial from failed scans. SDK retries are bounded, and neither service performs database writes or deletion.

Successful discovery of zero resources is valid.

Failed discovery must never be interpreted as proof that existing resources
have been deleted.

## 5.3 Resource Persistence

New service:

ResourceSync

Proposed interface:

ResourceSync.new(environment: environment).call(resources: resources)

Returns:

{
  created: 0,
  updated: 0
}

Responsibilities:
- Validate normalized resource records.
- Associate resources with the selected Environment.
- Insert newly discovered resources.
- Update previously discovered resources.
- Avoid duplicates on repeated scans.
- Preserve resources belonging to other environments.
- Never store AWS credentials or secrets.

Existing resource identity rules remain unchanged:

EC2:
environment_id + provider + region + resource_id

S3:
environment_id + provider + resource_id

Sprint 2 synchronization is additive/update-based.

Deleting resources absent from a scan is out of scope.

A failed database write must report an error rather than silently
claiming synchronization succeeded.

### ResourceSync implementation interface (Issue #32)

- Pass an existing, persisted `Environment` and an array of normalized hashes.
  String or symbol keys are accepted, but conflicting copies of the same key
  are rejected. Input hashes are not modified.
- Required fields are nonblank string `provider`, `resource_id`, `service`, and
  `name`, plus hash `metadata`. `region` and `console_url` may be absent or null;
  a present value must be a nonblank string. Missing optional fields clear old
  stored values. Nullable regions remain supported by persistence even when
  the current adapter provides an explicit region.
- Only the seven normalized resource fields are accepted. Incoming database IDs,
  environment IDs, timestamps, and unknown fields are rejected. The constructor's
  environment controls every association and lookup; provider must match it.
- Metadata is restricted to the current discovery contract: EC2 may contain
  `instance_type` and `state` with string or null values; S3 accepts `{}`.
  Unknown metadata keys are rejected rather than silently stored. Demo seed
  metadata is separate and does not pass through this live-discovery service.
  Future adapter metadata additions require updating this allowlist together.
  Callers must still avoid secrets in otherwise allowed strings.
- `created` counts newly inserted rows. `updated` counts existing rows whose
  stored attributes actually changed. Unchanged rows are not saved or counted;
  an unchanged repeat returns `{ created: 0, updated: 0 }`.
- Duplicate identities within one batch are rejected, even if their attributes
  match. No implicit last-record-wins rule is applied.
- Each call locks the selected environment row and saves its resources in one
  transaction/savepoint. Calls through ResourceSync for the same environment
  serialize; existing unique indexes also protect identities. Discovery happens
  before this lock, in the coordinator. The caller should pass a clean Environment
  object with no unsaved attribute changes.
- Any failed write rolls back the entire batch, including earlier inserts and
  updates. Failures raise `ResourceSync::Error`, exposing a safe `code` and
  `message`, instead of returning success counts. Codes are `invalid_environment`,
  `invalid_resources`, `invalid_resource`, `duplicate_resource`, or
  `persistence_failed`. Never serialize the exception's cause or raw database text.
- Empty input returns zero counts and deletes nothing. Failed discovery is handled
  by the coordinator, which passes only successful service results into this
  service. ResourceSync neither creates Scan records nor decides scan status.

Coordinator error handling example:

```ruby
begin
  counts = ResourceSync.new(environment: environment).call(resources: successful_resources)
rescue ResourceSync::Error => error
  safe_error = { resource_type: "persistence", code: error.code, message: error.message }
  # Record safe_error in scan.error_details and finish with a failure status.
  # No writes from this failed batch remain; do not report success counts.
end
```

**PR discussion with Brayden:** review the changed-only count semantics, error
codes, all-or-nothing batch behavior, and metadata allowlist before integration.

## 5.4 Scan Model

New model: Scan

A Scan belongs to an Environment.

Required fields:
- environment_id
- status
- resource_types (JSON array)
- discovered_count
- created_count
- updated_count
- error_details (JSON array; stored scan errors)
- started_at
- completed_at

Allowed status values:
- running
- completed
- partial
- failed

Definitions:

running:
The scan has started but has not finished.

completed:
All requested resource types were discovered and synchronized
successfully, including valid empty results.

partial:
At least one requested resource type succeeded, but another failed.

failed:
Discovery or persistence failed without a fully successful result.

The Scan record must preserve safe error information.

Implementation interface for coordinator review (Issue #32):

- Stored errors use `error_details`, not `errors`, because `scan.errors` is the
  Rails validation-error interface. The adapter still returns `errors`; the
  coordinator assigns those safe entries to `scan.error_details`.
- Each error entry contains exactly `resource_type`, `code`, and `message`, all
  nonblank strings. Error types may identify a service, connection, or persistence
  failure. Shape validation cannot determine whether a message contains secrets:
  callers must supply sanitized messages, never raw exception text.
- `status` defaults to `running`. The coordinator explicitly supplies `started_at`
  and a nonempty array of unique `ec2`/`s3` strings in `resource_types`.
- Counts default to zero and must be nonnegative integers. `error_details`
  defaults to an empty array.
- `completed_at` is null while running and required for `completed`, `partial`,
  and `failed`. It cannot precede `started_at`.
- The coordinator sets the status, counts, and completion time together; the
  model does not initiate discovery or automatically transition statuses.
- Environments with scan history cannot be destroyed through the model; the
  foreign key also prevents deleting their parent directly in PostgreSQL.

Example creation and successful completion:

```ruby
scan = environment.scans.create!(resource_types: ["ec2", "s3"], started_at: Time.current)
scan.update!(status: "completed", completed_at: Time.current,
  discovered_count: 3, created_count: 2, updated_count: 1, error_details: [])
```

**PR discussion with Brayden:** confirm the `error_details` field name and these
timing/validation rules before integrating the coordinator.

Never save credentials or raw AWS exception messages.

## 5.5 ScanCoordinator

Existing constructor:

ScanCoordinator.new(environment: environment, adapter: adapter)

Sprint 2 extends the coordinator with a persistence service while
retaining injectable dependencies for testing.

Responsibilities:
1. Accept an Environment and requested resource types.
2. Create a Scan record with status running.
3. Call CloudProvider::Adapter#list_resources.
4. Separate successful discovery results from failed resource types.
5. Pass only successfully discovered resource types to ResourceSync.
6. Record resource counts and structured errors.
7. Mark the scan completed, partial, or failed.
8. Return the Scan result.

No AWS-specific SDK logic belongs in ScanCoordinator.

A failed or unsupported service must never cause existing resources
to be deleted.

Database persistence errors must result in a failed or partial scan
rather than a false success.

## 5.6 Manual Scan Endpoint

Proposed route:

POST /environments/:environment_id/scans

Controller:

ScansController#create

The controller:
- Resolves the selected Environment.
- Validates requested resource types.
- Invokes ScanCoordinator.
- Redirects to the dashboard after the synchronous Sprint 2 scan.
- Displays success, partial-success, or failure feedback.

The initial implementation is synchronous.

Background jobs, polling, and real-time progress updates are not
required for Sprint 2.

Ian can implement the form and status presentation using controller
stubs until the backend is connected.

Security requirement:

The scan endpoint must not be publicly usable without access control.

Production scan triggering must remain disabled until an appropriate
authorization mechanism is established.

## 5.7 Frontend Behavior

The dashboard should display:
- EC2 and S3 resource counts
- A manual scan action
- The latest scan status for the selected environment
- Safe error messages when discovery fails
- Updated stored resources after successful synchronization

The dashboard and resource listings continue reading from PostgreSQL.

They must not call CloudProvider::Adapter directly.

During a scan, the frontend must not falsely indicate that inventory
is up to date.

## 5.8 Acceptance Criteria

Sprint 2 is complete when:

1. EC2 and S3 discovery follow the normalized adapter contract.
2. A manual scan can be initiated through the authorized application UI.
3. ScanCoordinator orchestrates discovery and persistence.
4. Scan results and status are recorded in PostgreSQL.
5. New resources are created and existing resources are updated.
6. Repeated scans do not create duplicates.
7. Failed or partial scans preserve existing inventory.
8. The dashboard displays updated stored resources.
9. Automated tests pass without requiring real AWS credentials.
10. GitHub CI passes and the integrated application is deployed.

A live AWS sandbox test should be performed using approved
read-only credentials when the end-to-end integration is ready.

## 6. Sprint 3 Resource Search and Personalization (Issue #53)

### Agreed state semantics

- Personalization is shared by everyone viewing this application, not per user.
  No User model or multi-user ownership is introduced.
- Resources gain `pinned` and `hidden` booleans, each non-null with a database
  default of false. Existing inventory remains visible and unpinned.
- Normal inventory and dashboard counts exclude hidden resources. The UI must
  label these as **visible resources**, explain that hidden resources are excluded,
  and provide a discoverable hidden-inventory view with restoration controls.
- Visible inventory sorts by pinned descending, then name ascending and ID
  ascending. Hiding preserves the pin; restoring brings back that same pin state.
- Hiding never deletes inventory or prevents discovery updates. Personalization
  belongs to the database resource ID, keeping identical AWS IDs in separate
  environments independent.
- Discovery's seven-field allowlist stays unchanged: the adapter cannot supply
  personalization fields, and ResourceSync must preserve them during updates.

### Planned HTTP and deployment policy

The following interface is the implementation target for coordination with Ian
and Brayden; checkpoint 1 adds only persistence, scopes, and model tests.

- Search uses `GET /resources?q=...&service=ec2`; the existing optional service
  filter remains supported. Search matches literal, case-insensitive substrings
  in name, service, or resource ID, combined with the category filter.
- `visibility=hidden` selects hidden inventory; the default is visible inventory.
- Explicit PATCH member actions `/resources/:id/pin`, `/unpin`, `/hide`, and
  `/restore` set one boolean to a fixed value. GET never mutates personalization.
- Resource writes require `ENABLE_RESOURCE_PERSONALIZATION=true`. Manual scans
  require `ENABLE_MANUAL_SCANS=true`. The flags are independent. Iteration 2 does
  not use HTTP Basic or per-user login for these writes.
- Writes fail closed when the relevant flag is missing or not `true` (404).
  Rails CSRF protection remains enabled on mutation forms.
- Inventory reads remain available under the existing read-access policy. Hidden
  state is a presentation preference, not a confidentiality/access boundary.
- For the shared course demo, personalization may be enabled without AWS
  credentials. Enabling scans still requires a configured AWS credential source
  on the host if live discovery is desired. A later iteration should replace
  feature-flagged public writes with real application auth and AWS account linking.
- The frontend should explain that pin/hide changes affect the shared team view.

Checkpoint 1 exposes `Resource.visible`, `Resource.hidden`, and
`Resource.pinned_first`. Controllers must explicitly combine visibility and
ordering; no default scope is added, so synchronization still finds hidden rows.

Checkpoint 2 implements `Resource.search(query)` and the resource listing search
form. Queries are trimmed; missing or whitespace-only queries leave the relation
unrestricted. Search uses bound PostgreSQL ILIKE predicates with escaped wildcard
characters (`%`, `_`, and backslash). Category and environment scopes remain
composable with the search relation. HTTP array/hash values for `q` return 400;
unsupported service filters retain the existing 404 behavior. Clearing search
retains the selected category. No matching results have a distinct empty message.
Visibility controls, dashboard changes, and mutation endpoints remain subsequent
checkpoints; this checkpoint retains the existing listing visibility and ordering.

Checkpoint 3 implements the four PATCH member actions and the personalization
feature-flag guard described above. Actions locate resources by database ID
(including hidden resources), assign only their one fixed boolean, and redirect
with HTTP 303 to `/resources` with a shared-team notice. Unrelated request
attributes and user-supplied redirect URLs are ignored. Missing IDs return 404
when the feature is enabled. GET requests have no mutation route. Rails CSRF
protection is retained. UI controls and context-preserving redirects are deferred
to the interface checkpoint; current redirects return to the unfiltered listing.

### Checkpoint 4: visibility queries and frontend handoff

The resource listing now accepts `visibility=visible` (default) or
`visibility=hidden`. Missing/blank values mean visible; unsupported values or
arrays/hashes return 400. `@visibility` contains the selected normalized value.
Visibility combines with `q` and `service`, and both views order pinned first,
then name and database ID. Reads remain available independently of mutation access.

The dashboard's existing `@resources_by_service` and `@resource_counts` interfaces
now contain only visible inventory, retaining both service keys and zero counts
when appropriate. Arrays are ordered pinned first within each service. These
Sprint 3 semantics supersede the all-stored-inventory counts in Section 4.
Scan controls and scan-history queries are unchanged.

Ian's frontend integration remains required: label counts as visible resources,
explain that hidden inventory is excluded and preferences are shared, add hidden
inventory navigation/restoration controls, and preserve `visibility` alongside
`service` and `q` in forms and links. Until that work lands, the existing template
can render a direct hidden-inventory request but its search form and clear link
do not retain visibility, and its empty-state/count wording still describes the
older inventory view. This checkpoint adds no frontend controls or labels.

Checkpoint 5 adds synchronization regression coverage in Minitest and RSpec.
It checks defaults for new inventory, retention of personalization and database
IDs on EC2/S3 refreshes, unchanged repeat counts/timestamps, separate state across
environments, S3 null-to-known region updates, empty/omitted inventory, rejection
of incoming personalization keys, and preservation during failed-batch rollback.
ResourceSync's existing allowlist and identity lookup support these behaviors;
no production service changes are needed. These tests call persistence directly
with synthetic normalized records and make no live AWS requests.

---

# 7. Expanded inventory and Cost Explorer contracts

These contracts extend Section 1 for additional inventory services and introduce
a separate Cost Explorer payload. Demo seeds and live adapters must emit the
**same** shapes. ResourceSync rejects unknown metadata keys.

## 7.1 Inventory services

`Resource.service` values: `ec2`, `s3`, `rds`, `bedrock`.

Region-scoped identities (`environment_id + provider + service + region + resource_id`):
`ec2`, `rds`, `bedrock`.

S3 identity remains (`environment_id + provider + service + resource_id`).

### Metadata allowlists (string or null values only)

| service | keys |
|---|---|
| `ec2` | `instance_type`, `state`, `cpu_utilization_pct`, `estimated_monthly_cost_usd` |
| `s3` | `creation_date`, `size_bytes`, `object_count` |
| `rds` | `engine`, `engine_version`, `instance_class`, `status`, `multi_az`, `storage_gb`, `estimated_monthly_cost_usd` |
| `bedrock` | `provider_name`, `lifecycle_status`, `input_modalities`, `estimated_monthly_cost_usd` |

### Bedrock resource choice

Inventory rows are **foundation models** returned by `ListFoundationModels`.
`resource_id` is the model ID (for example `amazon.nova-lite-v1:0`). This keeps
the adapter aligned with a single Bedrock control-plane API while still supporting
an equal-weight AI/LLM overview card.

### Adapter enrichment

- EC2 `cpu_utilization_pct` comes from CloudWatch `AWS/EC2` `CPUUtilization`.
- S3 `size_bytes` / `object_count` come from CloudWatch `AWS/S3`
  `BucketSizeBytes` (StandardStorage) and `NumberOfObjects` (AllStorageTypes).
- Missing CloudWatch datapoints yield `null` for those metadata fields without
  failing the whole service discovery.
- `estimated_monthly_cost_usd` may be a deterministic estimate from known instance
  classes, or `null` when unknown. Account-level spend belongs in Cost Explorer.

### Example RDS resource

```ruby
{
  provider: "aws",
  resource_id: "demo-app-db",
  service: "rds",
  name: "demo-app-db",
  region: "us-east-1",
  metadata: {
    engine: "postgres",
    engine_version: "16.3",
    instance_class: "db.t4g.micro",
    status: "available",
    multi_az: "false",
    storage_gb: "20",
    estimated_monthly_cost_usd: "12.00"
  },
  console_url: "https://us-east-1.console.aws.amazon.com/rds/home?region=us-east-1#database:id=demo-app-db;is-cluster=false"
}
```

## 7.2 Cost Explorer contract

Cost data is **not** stored as `Resource` rows. Normalized cost records:

| Field | Type | Description |
|---|---|---|
| period_start | Date / ISO date string | Inclusive period start |
| period_end | Date / ISO date string | Inclusive period end |
| granularity | String | `DAILY` or `MONTHLY` |
| service_code | String | Cost Explorer SERVICE dimension value |
| amount | Decimal / numeric string | Unblended cost amount |
| currency | String | Currently `USD` |

`CloudProvider::Adapter#list_costs` returns `{ costs:, errors: }` using Cost Explorer
`GetCostAndUsage` grouped by `SERVICE`. `CostSync` upserts `CostSnapshot` rows for an
`Environment` using identity
`period_start + granularity + service_code` (updating `amount` and `period_end` in place during mid-month refreshes).

Demo `Sample Environment` remains `us-east-1` and does not need to match the live sandbox region.

## 7.3 Product categories (UI)

Dashboard cards and inventory filters use generic categories rather than one
nav link per AWS service:

| category key | label | services |
|---|---|---|
| `compute` | Compute | `ec2` |
| `storage` | Storage | `s3` |
| `databases` | Database | `rds` |
| `ai` | AI / ML | `bedrock` |

Add future services by extending `Resource::CATEGORIES` (and contracts/adapters),
not by adding top-nav entries per service. Inventory lives at `/resources` with
optional `category`, `visibility` (`all`|`visible`|`hidden`), and `pinned` filters.


---

# 8. Iteration 3: OAuth Workspaces & Live Multi-Account AWS Integration

## 8.1 Website Tenancy vs. Cloud Connections
- **Website identity (`User`, `UserIdentity`, `Workspace`, `WorkspaceMembership`):**
  Users authenticate via Google (`google_oauth2`) or GitHub (`github`) OAuth2 (`omniauth` + `omniauth-rails_csrf_protection`). First sign-in creates a default `Workspace`, and multiple OAuth providers with the same verified email link to the same `User` / `Workspace`.
- **Cloud connections (`Environment`):**
  Non-demo environments belong to a `Workspace` and store `aws_account_id`, `role_arn`, `external_id`, `enabled_regions` (`jsonb`), `connection_status`, and `last_cost_synced_at`.
- **Demo isolation:**
  The seeded `"Sample Environment"` environment (`demo: true`, `workspace_id: nil`) is served directly to unauthenticated guests on `/` and `/resources` (including `?group_id=` demo group filters), as well as to signed-in workspaces with zero connected live accounts. Pin/hide curation (`session[:demo_pinned_ids]`, `session[:demo_hidden_ids]`), Demo Mode resource groups (`DemoGroupStore` + `DemoResourceGroup` in `session[:demo_group_state]`), and simulated `"Refresh resources"` scans (`DemoScansController` + `session[:demo_last_scanned_at]`) operate entirely in the user's HTTP session without mutating PostgreSQL demo records or calling AWS, while `"AWS Console"` buttons in Demo Mode inventory route to `DemoConsoleController` (`POST /demo_console`) to display a toast explaining that sample resources do not exist in AWS Console. Live environments, `/environments`, `/scans`, and live workspace `ResourceGroup` records remain strictly authenticated and tenant-isolated.

## 8.2 Cross-Account Credentials & Account-Wide Discovery
- `CloudProvider::AwsCredentials` assumes customer read-only IAM roles via `sts:AssumeRole` with server-enforced per-workspace `sts:ExternalId` (user-supplied `external_id` params are ignored, and editing an account's `role_arn` re-verifies STS and rejects cross-account swaps; STS control-plane calls default to `ENV["AWS_REGION"]` / `"us-east-1"`, see `config/aws/cloudformation-readonly-role.yaml` and `config/aws/read-only-policy.json`). When `SANDBOX_DEMO_ROLE_ARN` and `SANDBOX_DEMO_EXTERNAL_ID` are set, `CloudProvider::AwsCredentials` substitutes `SANDBOX_DEMO_EXTERNAL_ID` only for exact `SANDBOX_DEMO_ROLE_ARN` matches during STS calls without storing it in PostgreSQL or rendering it in HTML views.
- `ScanCoordinator` executes account-wide discovery (`account_wide: true`, `regions: environment.scan_regions`):
  - `ec2`, `rds`, and `bedrock` run concurrently across each enabled region (`ec2:DescribeRegions`), tolerating region-scoped SCP denials whenever at least one region succeeds while still surfacing service-wide permission denials cleanly.
  - Reconciliation (`reconcile: true`) is scoped strictly to regions that verified cleanly in `verified_regions`, so denied regions never wipe previously stored inventory or team pin/hide curation.
  - `s3` runs once per account (`filter_s3_region: false`), prioritizing regions proven accessible by EC2/RDS before fallback candidates and recording each bucket's `bucket_region`.
  - `CloudProvider::Adapter` batches CloudWatch metrics with `get_metric_data`, limits Bedrock discovery to custom models, provisioned throughputs, and CloudWatch-invoked foundation models, and maps AWS `AccessDenied` / `UnauthorizedOperation` errors to safe permission-denied messages so Overview surfaces `"No read access"` instead of `"0 resources"`.
- `EnvironmentScanJob` runs scans asynchronously via `Solid Queue` (dedicated `worker` dyno running `bundle exec ./bin/jobs` in production via `Procfile`, or optional `SOLID_QUEUE_IN_PUMA=true` for single-process local development) guarded by a partial unique DB index on `scans` (`WHERE status = 'running'`), while the dashboard locks the refresh control (`Scanning…`), polls until completion, shows a transient centered toast notification, and syncs `MONTHLY` Cost Explorer snapshots via `CostSync` subject to a 12-hour cooldown (`sync_costs: true`).

---

# 9. Project Launch Extensions: Health Signals, Resource Groups & Cost Explorer Hardening

## 9.1 Cost Explorer Access & Labeling
- `CloudProvider::Adapter#list_costs` classifies `AccessDeniedException` as `cost_access_denied` with a safe message instructing operators to activate **IAM user and role access to Billing information** in AWS Billing Account Settings, open Cost Explorer once, and permit `ce:GetCostAndUsage`.
- `ScanCoordinator#call` treats `cost_errors` as `partial` (when inventory succeeded) rather than `completed`, preserving previously stored `cost_snapshots`.
- `ResourcesHelper.cost_series_legend_label_for` normalizes Cost Explorer `service_code` values without double-prefixing `"AWS "` (e.g., `"AWS Cost Explorer"`, `"AWS Glue"`, `"AWS CloudWatch"`), while `app/views/dashboard/_cost_chart.html.erb` uses precision-aware Y-axis scaling and `COST_SERIES_FALLBACK_COLORS` for multi-service live accounts.

## 9.2 System Health Evaluation (`HealthEvaluator`)
- `HealthEvaluator` (`app/services/health_evaluator.rb`) evaluates stored PostgreSQL state only (no AWS calls, no persisted findings table):
  - **Account-level (Overview only, `include_account_signals: true`):** MoM total and fastest-service spend acceleration from the last two `cost_snapshots` periods, plus live `connection_status == "error"` or `failed` / `partial` scans (Demo Mode is never marked stale or failed).
  - **Resource-level (Overview & Group member rollups):** At most one finding per resource (`ec2` stopped checked before running-idle `< 5%` CPU, `Float` CPU parsing for `>= 75%` warning / `>= 90%` critical, `rds` Single-AZ warning and degraded-status critical, zero false missing-metric warnings on `s3` or `bedrock`).
  - Findings sort deterministically (`critical` before `warning`, cost trajectory before resource findings, `partial` scan last) and cap at 5 on Overview; Overview's System Health header summarizes active risk counts without a redundant status pill, and `/resources` renders warning/critical explanations inside expandable `<details>` badges alongside `?health=at_risk` deep links from Overview.

## 9.3 Enterprise Resource Groups (`ResourceGroup` & `ResourceGroupMembership`)
- `ResourceGroup` (`name`, optional `summary`) and `ResourceGroupMembership` (`resource_group_id`, `resource_id`) act as saved workload views inside Inventory (`/resources?group_id=:id`), paired with a unified tokenized filter bar (`FilteredResourcesQuery`, `filter-popovers` Stimulus controller), resource checkboxes on `/groups/new` and `/groups/:id/edit` (strictly scoped to `@environment.resources`), and overview summary cards linking directly into each filtered inventory view. Overview aligns `Resource Groups` and `Service Categories` in matching panel grids, while Demo Mode uses `DemoGroupStore` (`session[:demo_group_state]`) and `DemoScansController` (`POST /demo_scan`) so guests and unconnected accounts can try group CRUD and scan refresh inside their session without modifying PostgreSQL.
- Both foreign keys (`resource_groups.environment_id`, `resource_group_memberships.resource_group_id`, `resource_group_memberships.resource_id`) enforce `ON DELETE CASCADE`, and `EnvironmentsController#destroy` deletes memberships and groups before resources so SQL `delete_all` reconciliation and account disconnects never violate constraints.
- Group cost rollups (`ResourceGroup.member_cost_summary`) sum only `metadata["estimated_monthly_cost_usd"]` across member resources (including Bedrock), counting unestimated members without touching account-wide `cost_snapshots`.
- Group reads and writes are strictly scoped (`Environment.demo` read-only for guests via `/resources?group_id=:id`; `current_workspace.environments.live` for authenticated group and membership CRUD).
