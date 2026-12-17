class DemoScansController < ApplicationController
  skip_before_action :require_authentication, only: :create

  def create
    demo_env = Environment.demo.order(:id).first
    raise ActiveRecord::RecordNotFound unless demo_env

    session[:demo_last_scanned_at] = Time.current.iso8601
    resource_count = demo_env.resources.where(provider: "aws").count
    flash[:demo_scan_popup] = {
      "status" => "completed",
      "summary" => "Demo scan completed: 0 created · #{resource_count} updated in this session.",
      "errors" => []
    }
    redirect_to root_path, status: :see_other
  end
end
