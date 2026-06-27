# frozen_string_literal: true

module API
  module Providers
    class EarningsController < API::BaseController
      def show
        provider   = Provider::Profile.find_by!(code: params[:id])
        date_range = resolve_date_range(params[:period])
        render json: Provider::EarningsReport.new(provider:, date_range:).call
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      private

      def resolve_date_range(period)
        case period
        when "week" then 7.days.ago.beginning_of_day..Time.current
        when "month" then 30.days.ago.beginning_of_day..Time.current
        else Time.zone.today.all_day
        end
      end
    end
  end
end
