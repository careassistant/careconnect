require 'public_activity/testing'

PublicActivity.enabled = false

RSpec.configure do |config|
  config.around(:each, :public_activity) do |each|
    PublicActivity.with_tracking { each.run }
  end
end
