require "rails_helper"

RSpec.describe HealthEvaluator do
  let(:environment) { Environment.new(name: "Prod", provider: "aws", region: "us-east-1", demo: false, connection_status: "connected") }

  def build_resource(service:, resource_id:, name:, metadata: {})
    Resource.new(
      id: resource_id.hash.abs,
      environment: environment,
      provider: "aws",
      service: service,
      resource_id: resource_id,
      name: name,
      region: "us-east-1",
      metadata: metadata
    )
  end

  it "evaluates EC2 thresholds with one finding per resource and safe Float parsing" do
    stopped_zero = build_resource(service: "ec2", resource_id: "i-1", name: "Stopped Box",
      metadata: { "state" => "stopped", "cpu_utilization_pct" => "0.00" })
    critical_cpu = build_resource(service: "ec2", resource_id: "i-2", name: "Hot Box",
      metadata: { "state" => "running", "cpu_utilization_pct" => "92.5" })
    warning_cpu = build_resource(service: "ec2", resource_id: "i-3", name: "Warm Box",
      metadata: { "state" => "running", "cpu_utilization_pct" => "78.0" })
    idle_running = build_resource(service: "ec2", resource_id: "i-4", name: "Idle Box",
      metadata: { "state" => "running", "cpu_utilization_pct" => "1.20" })
    healthy_box = build_resource(service: "ec2", resource_id: "i-5", name: "Healthy Box",
      metadata: { "state" => "running", "cpu_utilization_pct" => "35.0" })
    unparseable_cpu = build_resource(service: "ec2", resource_id: "i-6", name: "Unknown CPU",
      metadata: { "state" => "running", "cpu_utilization_pct" => "n/a" })

    report = described_class.new(
      environment: environment,
      resources: [ stopped_zero, critical_cpu, warning_cpu, idle_running, healthy_box, unparseable_cpu ]
    ).call

    expect(report[:posture]).to eq("critical")
    expect(report[:posture_label]).to eq("At Risk")
    expect(report[:critical_count]).to eq(1)
    expect(report[:warning_count]).to eq(3)
    expect(report[:total_count]).to eq(4)
    expect(report[:findings].map { |f| f[:code] }).to eq(%w[ec2_cpu_critical ec2_idle ec2_stopped ec2_cpu_warning])

    statuses = report[:resource_statuses]
    expect(statuses[stopped_zero.id][:code]).to eq("ec2_stopped")
    expect(statuses[healthy_box.id][:severity]).to eq("healthy")
    expect(statuses[unparseable_cpu.id][:severity]).to eq("healthy")
  end

  it "evaluates RDS resilience and avoids false warnings on S3 and Bedrock" do
    single_az = build_resource(service: "rds", resource_id: "db-1", name: "app-db",
      metadata: { "status" => "available", "multi_az" => "false" })
    degraded_db = build_resource(service: "rds", resource_id: "db-2", name: "broken-db",
      metadata: { "status" => "storage-full", "multi_az" => "true" })
    multi_az_db = build_resource(service: "rds", resource_id: "db-3", name: "ha-db",
      metadata: { "status" => "available", "multi_az" => "true" })
    s3_bucket = build_resource(service: "s3", resource_id: "bucket-1", name: "assets", metadata: {})
    bedrock_model = build_resource(service: "bedrock", resource_id: "nova", name: "Nova Lite",
      metadata: { "provider_name" => "Amazon", "lifecycle_status" => "ACTIVE" })

    report = described_class.new(
      environment: environment,
      resources: [ single_az, degraded_db, multi_az_db, s3_bucket, bedrock_model ]
    ).call

    expect(report[:critical_count]).to eq(1)
    expect(report[:warning_count]).to eq(1)
    expect(report[:findings].map { |f| f[:code] }).to eq(%w[rds_degraded rds_single_az])
    expect(report[:resource_statuses][s3_bucket.id][:severity]).to eq("healthy")
    expect(report[:resource_statuses][bedrock_model.id][:severity]).to eq("healthy")
  end

  it "ranks cost spikes above resource warnings and partial scans, and caps overview findings" do
    resources = (1..6).map do |idx|
      build_resource(service: "ec2", resource_id: "i-cap-#{idx}", name: "Stopped #{idx}", metadata: { "state" => "stopped" })
    end
    partial_scan = Scan.new(status: "partial", resource_types: %w[ec2], started_at: Time.current, completed_at: Time.current)
    cost_insights = {
      period_label: "November 2026",
      current_total: 179.15,
      mom_pct: 19.5,
      fastest_service: "Amazon Bedrock",
      fastest_provider: "aws",
      fastest_pct: 50.0,
      fastest_amount: 87.00
    }

    report = described_class.new(
      environment: environment,
      resources: resources,
      cost_insights: cost_insights,
      latest_scan: partial_scan,
      include_account_signals: true
    ).call

    expect(report[:total_count]).to eq(8)
    expect(report[:has_more]).to be(true)
    expect(report[:findings].size).to eq(HealthEvaluator::MAX_OVERVIEW_FINDINGS)
    expect(report[:findings].first[:code]).to eq("cost_service_surge")
    expect(report[:findings].first[:severity]).to eq("critical")
    expect(report[:findings].map { |f| f[:code] }).not_to include("scan_partial")

    # Without the cap overflow, partial scan appears after resource findings.
    smaller = described_class.new(
      environment: environment,
      resources: [ resources.first ],
      cost_insights: { period_label: "Nov", current_total: 100.0, mom_pct: 25.0 },
      latest_scan: partial_scan,
      include_account_signals: true
    ).call
    expect(smaller[:findings].map { |f| f[:code] }).to eq(%w[cost_total_surge ec2_stopped scan_partial])
  end

  it "omits account-level cost and scan signals when include_account_signals is false or in demo mode" do
    demo_env = Environment.new(name: "Sample Environment", provider: "aws", region: "us-east-1", demo: true, connection_status: "error")
    failed_scan = Scan.new(status: "failed", resource_types: %w[ec2], started_at: Time.current, completed_at: Time.current)

    demo_report = described_class.new(
      environment: demo_env,
      resources: [],
      latest_scan: failed_scan,
      include_account_signals: true
    ).call
    expect(demo_report[:posture]).to eq("healthy")
    expect(demo_report[:findings]).to be_empty

    member_only = described_class.new(
      environment: environment,
      resources: [],
      cost_insights: { period_label: "Nov", current_total: 200.0, mom_pct: 50.0 },
      latest_scan: failed_scan,
      include_account_signals: false
    ).call
    expect(member_only[:posture]).to eq("healthy")
    expect(member_only[:findings]).to be_empty
  end
end
