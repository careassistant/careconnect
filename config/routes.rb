# frozen_string_literal: true

Rails.application.routes.draw do
  devise_for :admin,
    class_name: "Admin",
    path: "admin",
    # controllers: {
    #   sessions: "admins/sessions",
    #   omniauth_callbacks: "admin/omniauth_callbacks"
    # }

  # authenticate :admin, ->(user) { user.admin? } do
  #   mount GoodJob::Engine => 'good_job'
  # end

  # devise_for :accounts, class_name: "Practitioner::Account"
  # devise_for :patients, class_name: "Patient::Account"

  # devise_for :account, class_name: "Account"

  namespace :webhooks, constraints: {format: :json} do
    resources :facebook_pages, only: %i[index create]
  end

  # get 'auth/:provider/callback', to: 'sessions#create'
  # get '/login', to: 'sessions#new'
  root "home#index"
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
