class HomeController < ApplicationController
  def index
    environment = resolve_selected_environment
    @resource_counts = environment ? environment.resources.where(provider: "aws").group(:service).count : {}
  end
end
