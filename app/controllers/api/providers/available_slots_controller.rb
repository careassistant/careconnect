# frozen_string_literal: true

module API
  module Providers
    class AvailableSlotsController < API::BaseController
      before_action :set_provider

      def index
        date = parse_date(params[:date])
        return render_error(:invalid_date, :unprocessable_entity) unless date

        slots = WorkingHourSchedule::AvailableSlots.new(owner: @provider, date: date).call
        render json: {provider_code: @provider.code, date: date.iso8601, slots: slots}
      end

      private

      def set_provider
        @provider = Provider::Profile.find_by!(code: params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def parse_date(value)
        Date.parse(value)
      rescue ArgumentError, TypeError
        nil
      end
    end
  end
end
