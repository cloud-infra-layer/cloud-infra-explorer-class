class DemoPromptsController < ApplicationController
  skip_before_action :require_authentication, only: :create

  ACTIONS = {
    "scan" => "refresh cloud resources",
    "new_group" => "create resource groups",
    "edit_group" => "edit resource groups",
    "delete_group" => "delete resource groups"
  }.freeze

  def create
    capability = ACTIONS.fetch(params[:action_name].to_s) { "manage cloud resources" }
    message = if user_signed_in?
      "Demo Mode is read-only. Connect an AWS account to #{capability}."
    else
      "Demo Mode is read-only. Sign in and connect an AWS account to #{capability}."
    end

    flash[:demo_prompt] = {
      "message" => message,
      "cta_label" => user_signed_in? ? "Connect Account" : "Sign in",
      "cta_path" => user_signed_in? ? new_environment_path : login_path
    }

    target = if params[:return_to] == "resources"
      demo_env = Environment.demo.order(:id).first
      resources_path(sanitized_inventory_filters(selected_environment: demo_env, live_environments: []))
    else
      root_path
    end

    redirect_to target, status: :see_other
  end
end
