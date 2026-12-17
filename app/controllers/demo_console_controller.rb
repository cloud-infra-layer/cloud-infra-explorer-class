class DemoConsoleController < ApplicationController
  skip_before_action :require_authentication, only: :create

  def create
    demo_env = Environment.demo.order(:id).first
    raise ActiveRecord::RecordNotFound unless demo_env

    message = if user_signed_in?
      "Sample resources are simulated for Demo Mode and do not exist in AWS Console. Connect an AWS account to open your live resources in AWS Console."
    else
      "Sample resources are simulated for Demo Mode and do not exist in AWS Console. Sign in and connect an AWS account to open your live resources in AWS Console."
    end

    flash[:demo_prompt] = {
      "message" => message,
      "cta_label" => user_signed_in? ? "Connect Account" : "Sign in",
      "cta_path" => user_signed_in? ? new_environment_path : login_path
    }

    redirect_to resources_path(sanitized_inventory_filters(selected_environment: demo_env, live_environments: [])),
      status: :see_other
  end
end
