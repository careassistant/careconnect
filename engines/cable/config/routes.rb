# frozen_string_literal: true

Cable::Engine.routes.draw do
  mount ActionCable.server => "/ws"
end
