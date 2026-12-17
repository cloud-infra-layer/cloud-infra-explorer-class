class DashboardController < ApplicationController
  skip_before_action :require_authentication, only: :index

  COST_RANGES = %w[3M 6M 1Y YTD MAX].freeze

  def index
    @live_environments = workspace_live_environments.to_a
    @connected_environment = resolve_selected_environment(params[:environment_id])
    @demo_mode = @connected_environment&.demo? == true
    @scan_enabled = ENV["ENABLE_MANUAL_SCANS"] == "true" && !@demo_mode
    @scan_environments = @live_environments

    if @connected_environment
      if @demo_mode
        @demo_last_scanned_at = parse_demo_timestamp(session[:demo_last_scanned_at])
        if flash[:demo_scan_popup].present?
          popup = flash[:demo_scan_popup].with_indifferent_access
          @scan_popup = { status: popup[:status], summary: popup[:summary], errors: Array(popup[:errors]) }
        end
      else
        scans = @connected_environment.scans
        @last_successful_scan = scans.where(status: "completed").order(completed_at: :desc).first
        @latest_scan = scans.order(started_at: :desc, id: :desc).first if @scan_enabled || @connected_environment.connected_role?
        @scan_running = @latest_scan&.status == "running"
        if @latest_scan && !@scan_running && session[:pending_scan_id].to_s == @latest_scan.id.to_s
          session.delete(:pending_scan_id)
          @scan_popup = build_scan_popup(@latest_scan)
        end
      end
    end

    @denied_types = permission_denied_types(@latest_scan)
    @cost_permission_denied = @denied_types.include?("cost")
    @cost_unavailable = Array(@latest_scan&.error_details).any? { |detail| detail["resource_type"] == "cost" && detail["code"] == "cost_unavailable" }

    visible = if @connected_environment
      scope = @connected_environment.resources.where(provider: "aws", service: Resource::SERVICES)
      @demo_mode ? exclude_demo_hidden(scope) : scope.visible
    else
      Resource.none
    end
    @category_insights = build_category_insights(visible, @denied_types)

    @cost_range = COST_RANGES.include?(params[:cost_range].to_s) ? params[:cost_range].to_s : "6M"
    full_chart = build_cost_chart("MAX", environment: @connected_environment)
    @cost_chart = build_cost_chart(@cost_range, environment: @connected_environment)
    @cost_insights = build_cost_insights(full_chart)

    @health_report = HealthEvaluator.new(
      environment: @connected_environment,
      resources: visible.to_a,
      cost_insights: @cost_insights,
      latest_scan: @latest_scan,
      include_account_signals: true
    ).call

    @stack_cards = build_stack_cards(@connected_environment)
  end

  private

  def permission_denied_types(scan)
    return [] unless scan

    Array(scan.error_details).filter_map do |detail|
      if detail["code"] == "cost_access_denied" || CloudProvider::Adapter.permission_denied_message?(detail["message"])
        detail["resource_type"]
      end
    end.uniq
  end

  def build_scan_popup(scan)
    summary = case scan.status
    when "completed"
      if scan.discovered_count.zero?
        "Scan completed: #{scan.created_count} created · #{scan.updated_count} updated. No resources found."
      else
        "Scan completed: #{scan.created_count} created · #{scan.updated_count} updated."
      end
    when "partial"
      "Scan partially completed: #{scan.created_count} created · #{scan.updated_count} updated."
    else
      "Scan failed. Previously stored resources were preserved."
    end

    {
      status: scan.status,
      summary: summary,
      errors: Array(scan.error_details)
    }
  end

  def build_category_insights(visible_scope, denied_types)
    Resource::CATEGORIES.to_h do |key, config|
      services = config.fetch(:services)
      resources = visible_scope.where(service: services).to_a
      denied = resources.empty? && (services & denied_types).any?
      [ key, {
        count: resources.size,
        permission_denied: denied,
        insight: denied ? "No read access for this service." : category_insight(key, resources)
      } ]
    end
  end

  DATABASE_ENGINE_LABELS = {
    "mysql" => "MySQL",
    "postgres" => "PostgreSQL",
    "postgresql" => "PostgreSQL",
    "mariadb" => "MariaDB",
    "aurora-mysql" => "Aurora MySQL",
    "aurora-postgresql" => "Aurora PostgreSQL"
  }.freeze

  def category_insight(key, resources)
    return nil if resources.empty?

    case key
    when "compute"
      states = resources.map { |resource| resource.metadata.to_h["state"].to_s }
      running = states.count("running")
      stopped = states.count("stopped")
      "#{running} running · #{stopped} stopped"
    when "storage"
      objects = resources.sum { |resource| resource.metadata.to_h["object_count"].to_i }
      "#{resources.size} #{resources.one? ? 'bucket' : 'buckets'} · #{number_with_delimiter(objects)} objects"
    when "databases"
      engines = resources.map { |resource| resource.metadata.to_h["engine"].presence }.compact.uniq
      labels = engines.map { |engine| DATABASE_ENGINE_LABELS.fetch(engine.to_s.downcase) { engine.to_s.capitalize } }.uniq.sort
      labels.any? ? "#{resources.size} instances · #{labels.join(', ')}" : "#{resources.size} instances"
    when "ai"
      active = resources.count { |resource| resource.metadata.to_h["lifecycle_status"].to_s == "ACTIVE" }
      "#{active} active #{active == 1 ? 'model' : 'models'}"
    else
      "#{resources.size} resources"
    end
  end

  def number_with_delimiter(number)
    ActiveSupport::NumberHelper.number_to_delimited(number)
  end

  def build_cost_chart(range, environment:)
    return { periods: [], series: [], range: range } if environment.nil?

    snapshots = environment.cost_snapshots
      .where(granularity: "MONTHLY")
      .order(:period_start, :period_end, :service_code)
      .to_a

    return { periods: [], series: [], range: range } if snapshots.empty?

    periods = filter_cost_periods(snapshots.map(&:period_start).uniq.sort, range)
    return { periods: [], series: [], range: range } if periods.empty?

    service_codes = snapshots.map(&:service_code).uniq.sort
    amounts = snapshots.index_by { |snapshot| [ snapshot.period_start, snapshot.service_code ] }

    series = service_codes.map do |service_code|
      {
        service_code: service_code,
        provider: environment.provider,
        values: periods.map { |period| amounts[[ period, service_code ]]&.amount.to_f }
      }
    end

    { periods: periods, series: series, range: range }
  end

  def filter_cost_periods(periods, range)
    return periods if periods.empty? || range == "MAX"

    anchor = periods.last
    case range
    when "3M" then periods.last(3)
    when "6M" then periods.last(6)
    when "1Y" then periods.last(12)
    when "YTD" then periods.select { |period| period.year == anchor.year }
    else periods
    end
  end

  def build_cost_insights(chart)
    periods = chart.fetch(:periods)
    series = chart.fetch(:series)
    return if periods.empty? || series.empty?

    totals_by_period = periods.each_with_index.to_h do |period, index|
      [ period, series.sum { |row| row.fetch(:values).fetch(index) } ]
    end

    current_period = periods.last
    current_total = totals_by_period.fetch(current_period)
    previous_period = current_period - 1.month
    year_ago_period = current_period - 12.months
    previous_total = totals_by_period[previous_period]
    year_ago_total = totals_by_period[year_ago_period]

    mom_pct = percent_change(previous_total, current_total)
    yoy_pct = percent_change(year_ago_total, current_total)

    last_index = periods.size - 1
    top = series.max_by { |row| row.fetch(:values).fetch(last_index) }
    top_amount = top.fetch(:values).fetch(last_index)
    top_share = current_total.positive? ? (top_amount / current_total) * 100.0 : nil

    fastest = series.filter_map do |row|
      current = row.fetch(:values).fetch(last_index)
      previous = last_index.positive? ? row.fetch(:values).fetch(last_index - 1) : nil
      next unless previous&.positive?

      { row: row, change: ((current - previous) / previous) * 100.0, amount: current }
    end.max_by { |entry| entry.fetch(:change) }

    {
      period_label: current_period.strftime("%B %Y"),
      current_total: current_total,
      mom_pct: mom_pct,
      yoy_pct: yoy_pct,
      top_service: top.fetch(:service_code),
      top_provider: top.fetch(:provider),
      top_amount: top_amount,
      top_share: top_share,
      fastest_service: fastest&.dig(:row, :service_code),
      fastest_provider: fastest&.dig(:row, :provider),
      fastest_pct: fastest&.fetch(:change),
      fastest_amount: fastest&.fetch(:amount)
    }
  end

  def percent_change(previous, current)
    return if previous.nil? || previous <= 0

    ((current - previous) / previous) * 100.0
  end

  def parse_demo_timestamp(raw)
    return nil if raw.blank?

    Time.zone.parse(raw.to_s)
  rescue ArgumentError
    nil
  end

  def build_stack_cards(environment)
    return [] unless environment

    groups = if environment.demo?
      DemoGroupStore.new(environment: environment, session: session).all
    else
      environment.resource_groups.includes(resource_group_memberships: :resource).order(:id).to_a
    end

    hidden_ids = environment.demo? ? demo_hidden_ids : nil
    groups.map do |group|
      member_resources = environment.demo? ? group.resources.to_a : group.resource_group_memberships.map(&:resource)
      member_resources = member_resources.reject { |resource| environment.demo? ? hidden_ids.include?(resource.id) : resource.hidden? }
      health = HealthEvaluator.new(
        environment: environment,
        resources: member_resources,
        include_account_signals: false
      ).call

      {
        group: group,
        member_count: member_resources.size,
        service_counts: member_resources.group_by(&:service).transform_values(&:size),
        health: health,
        cost_summary: ResourceGroup.member_cost_summary(member_resources)
      }
    end
  end
end
