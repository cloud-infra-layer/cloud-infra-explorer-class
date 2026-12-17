class HealthEvaluator
  MAX_OVERVIEW_FINDINGS = 5

  CPU_WARNING_THRESHOLD = 75.0
  CPU_CRITICAL_THRESHOLD = 90.0
  CPU_IDLE_THRESHOLD = 5.0

  TOTAL_SPEND_WARNING_PCT = 20.0
  TOTAL_SPEND_CRITICAL_PCT = 40.0
  SERVICE_SPEND_WARNING_PCT = 25.0
  SERVICE_SPEND_CRITICAL_PCT = 50.0

  DEGRADED_RDS_STATUSES = %w[
    failed
    storage-full
    incompatible-network
    incompatible-option-group
    incompatible-parameters
    incompatible-restore
    inaccessible-encryption-credentials
  ].freeze

  SEVERITY_RANK = { "critical" => 0, "warning" => 1 }.freeze
  CATEGORY_RANK = { "cost" => 0, "scan_failed" => 0, "resource" => 1, "scan_partial" => 2 }.freeze

  def self.evaluate_resource(resource)
    metadata = resource.metadata.to_h
    case resource.service
    when "ec2" then evaluate_ec2(resource, metadata)
    when "rds" then evaluate_rds(resource, metadata)
    end
  end

  def self.evaluate_resources(resources)
    Array(resources).each_with_object({}) do |resource, statuses|
      finding = evaluate_resource(resource)
      statuses[resource.id] = if finding
        {
          severity: finding.fetch(:severity),
          label: finding.fetch(:severity).capitalize,
          code: finding.fetch(:code),
          title: finding.fetch(:title),
          reason: finding.fetch(:reason)
        }
      else
        { severity: "healthy", label: "Healthy", code: nil, title: nil, reason: nil }
      end
    end
  end

  def initialize(environment:, resources:, cost_insights: nil, latest_scan: nil, include_account_signals: true)
    @environment = environment
    @resources = Array(resources)
    @cost_insights = cost_insights
    @latest_scan = latest_scan
    @include_account_signals = include_account_signals
  end

  def call
    findings = []
    resource_statuses = self.class.evaluate_resources(@resources)

    if @include_account_signals
      findings.concat(evaluate_cost_trajectory)
      findings.concat(evaluate_scan_health)
    end

    @resources.each do |resource|
      finding = self.class.evaluate_resource(resource)
      findings << finding if finding
    end

    sorted = sort_findings(findings)
    critical_count = sorted.count { |item| item[:severity] == "critical" }
    warning_count = sorted.count { |item| item[:severity] == "warning" }

    posture, posture_label = if critical_count.positive?
      [ "critical", "At Risk" ]
    elsif warning_count.positive?
      [ "warning", "Needs Attention" ]
    else
      [ "healthy", "Healthy" ]
    end

    {
      posture: posture,
      posture_label: posture_label,
      critical_count: critical_count,
      warning_count: warning_count,
      total_count: sorted.size,
      findings: sorted.first(MAX_OVERVIEW_FINDINGS),
      has_more: sorted.size > MAX_OVERVIEW_FINDINGS,
      resource_statuses: resource_statuses
    }
  end

  private

  def evaluate_cost_trajectory
    return [] unless @cost_insights.is_a?(Hash)

    items = []
    mom_pct = @cost_insights[:mom_pct]
    period_label = @cost_insights[:period_label]

    if mom_pct && mom_pct >= TOTAL_SPEND_WARNING_PCT
      severity = mom_pct >= TOTAL_SPEND_CRITICAL_PCT ? "critical" : "warning"
      items << {
        severity: severity,
        category: "cost",
        code: "cost_total_surge",
        title: "Account monthly spend surging (+#{format('%.1f', mom_pct)}% MoM)",
        reason: "Total monthly spend rose #{format('%.1f', mom_pct)}% to $#{format('%.2f', @cost_insights[:current_total])} in #{period_label}.",
        resource: nil
      }
    end

    fastest_pct = @cost_insights[:fastest_pct]
    fastest_service = @cost_insights[:fastest_service]
    if fastest_pct && fastest_service.present? && fastest_pct >= SERVICE_SPEND_WARNING_PCT
      severity = fastest_pct >= SERVICE_SPEND_CRITICAL_PCT ? "critical" : "warning"
      label = ResourcesHelper.cost_series_legend_label_for(
        fastest_service,
        provider: @cost_insights[:fastest_provider] || "aws"
      )
      items << {
        severity: severity,
        category: "cost",
        code: "cost_service_surge",
        title: "#{label} spend accelerating (+#{format('%.1f', fastest_pct)}% MoM)",
        reason: "#{label} rose #{format('%.1f', fastest_pct)}% MoM to $#{format('%.2f', @cost_insights[:fastest_amount])} in #{period_label}.",
        resource: nil
      }
    end

    items
  end

  def evaluate_scan_health
    return [] unless @environment && !@environment.demo?

    if @environment.connection_status == "error" || @latest_scan&.status == "failed"
      return [ {
        severity: "critical",
        category: "scan_failed",
        code: "scan_or_connection_failed",
        title: "Connection or last scan failed",
        reason: @environment.last_connection_error.presence ||
          "The most recent scan failed; stored inventory reflects the last successful run.",
        resource: nil
      } ]
    end

    if @latest_scan&.status == "partial"
      return [ {
        severity: "warning",
        category: "scan_partial",
        code: "scan_partial",
        title: "Last scan was partial",
        reason: "Some services or regions could not be scanned in the latest run; stored inventory in unverified regions was preserved.",
        resource: nil
      } ]
    end

    []
  end

  def sort_findings(findings)
    findings.sort_by do |item|
      [
        SEVERITY_RANK.fetch(item[:severity], 9),
        CATEGORY_RANK.fetch(item[:category], 9),
        item[:title].to_s.downcase,
        item[:resource]&.resource_id.to_s
      ]
    end
  end

  def self.evaluate_ec2(resource, metadata)
    state = metadata["state"].to_s
    if state == "stopped"
      return {
        severity: "warning",
        category: "resource",
        code: "ec2_stopped",
        title: "#{resource.name} is stopped",
        reason: "Last scan showed instance stopped while attached EBS storage continues to incur charges.",
        resource: resource
      }
    end

    cpu = Float(metadata["cpu_utilization_pct"], exception: false)
    return nil unless cpu

    if cpu >= CPU_CRITICAL_THRESHOLD
      {
        severity: "critical",
        category: "resource",
        code: "ec2_cpu_critical",
        title: "#{resource.name} near CPU saturation (#{format('%.1f', cpu)}%)",
        reason: "Last scan recorded #{format('%.1f', cpu)}% average CPU utilization.",
        resource: resource
      }
    elsif cpu >= CPU_WARNING_THRESHOLD
      {
        severity: "warning",
        category: "resource",
        code: "ec2_cpu_warning",
        title: "#{resource.name} elevated CPU (#{format('%.1f', cpu)}%)",
        reason: "Last scan recorded #{format('%.1f', cpu)}% average CPU utilization; check capacity headroom.",
        resource: resource
      }
    elsif state == "running" && cpu < CPU_IDLE_THRESHOLD
      {
        severity: "warning",
        category: "resource",
        code: "ec2_idle",
        title: "#{resource.name} running idle (#{format('%.1f', cpu)}% CPU)",
        reason: "Last scan recorded #{format('%.1f', cpu)}% CPU while running, indicating potential over-provisioning.",
        resource: resource
      }
    end
  end
  private_class_method :evaluate_ec2

  def self.evaluate_rds(resource, metadata)
    status = metadata["status"].to_s
    if DEGRADED_RDS_STATUSES.include?(status)
      return {
        severity: "critical",
        category: "resource",
        code: "rds_degraded",
        title: "#{resource.name} database status #{status}",
        reason: "Last scan reported RDS status '#{status}', indicating degraded database availability.",
        resource: resource
      }
    end

    if metadata["multi_az"].to_s == "false"
      {
        severity: "warning",
        category: "resource",
        code: "rds_single_az",
        title: "#{resource.name} has no Multi-AZ failover",
        reason: "Last scan shows Single-AZ deployment; an Availability Zone disruption can interrupt database access.",
        resource: resource
      }
    end
  end
  private_class_method :evaluate_rds
end
