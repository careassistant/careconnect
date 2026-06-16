# frozen_string_literal: true

Rails.application.routes.draw do
  def draw(routes_name)
    instance_eval(File.read(Rails.root.join("config/routes/#{routes_name}.rb")))
  end

  draw :admins
  draw :api
  draw :webhooks

  # devise_for :accounts, class_name: "Practitioner::Account"
  # devise_for :patients, class_name: "Patient::Account"
  devise_for :account,
    class_name: "Account",
    path: "account",
    only: %i[sessions],
    controllers: {
      sessions: "accounts/sessions"
    }

  namespace :accounts do
    namespace :webauthn do
      resources :registrations, only: %i[index new create destroy]
      resource :session, only: %i[new create]
    end
  end

  # get 'auth/:provider/callback', to: 'sessions#create'
  # get '/login', to: 'sessions#new'
  get '/privacy_policy', to: "home#privacy_policy"
  get '/app', to: 'spa#index'
  get '/app/*path', to: 'spa#index'
  root "home#index"
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  mount ActionCable.server => "/ws"

  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
