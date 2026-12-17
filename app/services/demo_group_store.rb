class DemoGroupStore
  SESSION_KEY = :demo_group_state

  def initialize(environment:, session:)
    @environment = environment
    @session = session
  end

  def all
    return [] unless @environment

    seeded = @environment.resource_groups.includes(resource_group_memberships: :resource).order(:id).filter_map do |group|
      group_id = group.id.to_s
      next if deleted_ids.include?(group_id)

      override = overrides[group_id]
      attrs = if override
        {
          id: group_id,
          environment_id: @environment.id,
          name: override["name"],
          summary: override["summary"],
          resource_ids: Array(override["resource_ids"]).map(&:to_i)
        }
      else
        {
          id: group_id,
          environment_id: @environment.id,
          name: group.name,
          summary: group.summary,
          resource_ids: group.resource_group_memberships.map(&:resource_id)
        }
      end
      attrs
    end

    custom = created_entries.map do |entry|
      {
        id: entry.fetch("id").to_s,
        environment_id: @environment.id,
        name: entry["name"],
        summary: entry["summary"],
        resource_ids: Array(entry["resource_ids"]).map(&:to_i)
      }
    end

    combined = seeded + custom
    resources_by_id = load_environment_resources(combined.flat_map { |attrs| attrs[:resource_ids] })

    combined.map do |attrs|
      group = DemoResourceGroup.new(attrs)
      group.member_resources = attrs[:resource_ids].filter_map { |rid| resources_by_id[rid] }
      group
    end
  end

  def find(id)
    target = id.to_s
    all.find { |group| group.id.to_s == target } || raise(ActiveRecord::RecordNotFound)
  end

  def build(attrs = {})
    DemoResourceGroup.new(attrs.merge(environment_id: @environment.id))
  end

  def create(name:, summary:, resource_ids:)
    group = build(name: name, summary: summary, resource_ids: Array(resource_ids).map(&:to_i))
    return [ false, group ] unless valid_group?(group)

    state = mutable_state
    state["seq"] += 1
    new_id = "demo-#{state['seq']}"
    state["created"] << {
      "id" => new_id,
      "name" => group.name.to_s.strip,
      "summary" => group.summary.presence,
      "resource_ids" => group.resource_ids
    }
    save_state!(state)
    [ true, find(new_id) ]
  end

  def update(group, name:, summary:, resource_ids:)
    group.name = name
    group.summary = summary
    group.resource_ids = resource_ids unless resource_ids.nil?
    return false unless valid_group?(group, excluding_id: group.id)

    state = mutable_state
    target_id = group.id.to_s
    payload = {
      "name" => group.name.to_s.strip,
      "summary" => group.summary.presence,
      "resource_ids" => group.resource_ids
    }

    if custom_id?(target_id)
      entry = state["created"].find { |item| item["id"].to_s == target_id }
      raise ActiveRecord::RecordNotFound unless entry

      entry.merge!(payload)
    else
      state["overrides"][target_id] = payload
    end

    save_state!(state)
    true
  end

  def destroy(group)
    state = mutable_state
    target_id = group.id.to_s

    if custom_id?(target_id)
      state["created"].reject! { |item| item["id"].to_s == target_id }
    else
      state["deleted_ids"] |= [ target_id ]
      state["overrides"].delete(target_id)
    end

    save_state!(state)
  end

  private

  def raw_state
    @raw_state ||= begin
      stored = @session[SESSION_KEY]
      stored.is_a?(Hash) ? stored.deep_stringify_keys : {}
    end
  end

  def mutable_state
    {
      "seq" => raw_state.fetch("seq", 0).to_i,
      "overrides" => raw_state.fetch("overrides", {}).deep_dup,
      "deleted_ids" => Array(raw_state["deleted_ids"]).map(&:to_s).uniq,
      "created" => Array(raw_state["created"]).map(&:deep_dup)
    }
  end

  def save_state!(state)
    @session[SESSION_KEY] = state
    @raw_state = state
  end

  def overrides
    raw_state.fetch("overrides", {})
  end

  def deleted_ids
    Array(raw_state["deleted_ids"]).map(&:to_s)
  end

  def created_entries
    Array(raw_state["created"])
  end

  def custom_id?(id)
    id.to_s.start_with?("demo-")
  end

  def valid_group?(group, excluding_id: nil)
    return false unless group.valid?

    normalized = group.name.to_s.strip
    duplicate = all.any? { |other| other.id.to_s != excluding_id.to_s && other.name.to_s.strip == normalized }
    if duplicate
      group.errors.add(:name, "has already been taken")
      return false
    end

    true
  end

  def load_environment_resources(ids)
    unique_ids = ids.uniq
    return {} if unique_ids.empty?

    @environment.resources.where(provider: "aws", id: unique_ids).index_by(&:id)
  end
end
