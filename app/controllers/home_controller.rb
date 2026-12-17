class HomeController < ApplicationController
  skip_before_action :require_authentication, only: :index

  def index
    environment = resolve_selected_environment
    @resource_counts = if environment
      scope = environment.resources.where(provider: "aws")
      scope = exclude_demo_hidden(scope) if environment.demo?
      scope.group(:service).count
    else
      {}
    end
  end
end
