# frozen_string_literal: true

namespace :api do
  resource :me, only: [:show, :update], controller: :me

  namespace :catalog do
    resources :services, only: [:index, :show, :create, :update, :destroy] do
      member { get :report }
    end
    resources :products, only: [:index, :show, :create, :update, :destroy] do
      member { get :report }
    end
  end

  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [:index, :destroy] do
    resources :line_items, only: [:update, :destroy], module: :orders
  end

  resources :invoices, only: [:index, :create, :show] do
    collection { get :summary }
  end

  resources :sessions, only: [:update] do
    collection { get :summary }
  end

  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    member { get :earnings, to: "providers/earnings#show" }
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
    resources :available_slots, only: [:index], module: :providers
    resources :payouts, only: [:index, :create, :show], module: :providers
    resources :commissions, only: [:create, :destroy], module: :providers
  end

  resources :customers, only: [:index, :show, :create, :update] do
    member do
      get :session_summary, to: "customers/session_summary#show"
      get :bookings, to: "customers/bookings#index"
      get :invoices, to: "customers/invoices#index"
    end
  end
end
