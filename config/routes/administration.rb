# frozen_string_literal: true

# NOTE: path is set to /admin but namespace is administration

devise_for :admin,
  class_name: "Admin",
  path: "admin",
  only: %i[sessions],
  controllers: {
    sessions: "administration/sessions"
    # omniauth_callbacks: "admin/omniauth_callbacks"
  }

authenticate :admin do
  mount GoodJob::Engine => "/admin/good_job"
end

namespace :administration, path: "admin" do
  resource :home, only: %i[show]
end
