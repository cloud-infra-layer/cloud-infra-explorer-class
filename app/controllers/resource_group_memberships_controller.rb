class ResourceGroupMembershipsController < ApplicationController
  def create
    group = ResourceGroup.joins(:environment)
      .where(environments: { workspace_id: current_workspace.id, demo: false })
      .find(params[:resource_group_id])
    resource = group.environment.resources.find(params[:resource_id])

    membership = group.resource_group_memberships.find_or_initialize_by(resource: resource)
    filters = sanitized_inventory_filters(selected_environment: group.environment, live_environments: workspace_live_environments.to_a)

    if membership.save
      redirect_to resources_path(filters), status: :see_other, notice: "Added #{resource.name} to #{group.name}."
    else
      redirect_to resources_path(filters), status: :see_other, alert: membership.errors.full_messages.to_sentence
    end
  end

  def destroy
    membership = ResourceGroupMembership.joins(resource_group: :environment)
      .where(environments: { workspace_id: current_workspace.id, demo: false })
      .find(params[:id])
    group = membership.resource_group
    resource_name = membership.resource.name
    membership.destroy!

    filters = sanitized_inventory_filters(selected_environment: group.environment, live_environments: workspace_live_environments.to_a)
    redirect_to resources_path(filters), status: :see_other, notice: "Removed #{resource_name} from #{group.name}."
  end
end
