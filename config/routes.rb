Rails.application.routes.draw do
  root "dashboard#index"
  get "dashboard", to: "dashboard#index", as: :dashboard
  get "home/index"

  get "login", to: "sessions#new", as: :login
  get "auth/:provider/callback", to: "sessions#create"
  post "auth/:provider/callback", to: "sessions#create"
  get "auth/failure", to: "sessions#failure"
  delete "logout", to: "sessions#destroy", as: :logout

  resources :resources, only: :index do
    member do
      patch :pin
      patch :unpin
      patch :hide
      patch :restore
    end
  end

  resources :environments, only: %i[index new create edit update destroy] do
    resources :scans, only: :create
  end

  resources :resource_groups, path: "groups", only: %i[new create edit update destroy]
  post "demo_scan", to: "demo_scans#create", as: :demo_scan
  post "demo_console", to: "demo_console#create", as: :demo_console

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check
end
