module ActiveSupport
  class Duration
    def strftime(format: '%H:%M')
      Time.at(to_i).utc.strftime(format)
    end
  end
end
