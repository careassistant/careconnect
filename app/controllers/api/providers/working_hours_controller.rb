# frozen_string_literal: true

module API
  module Providers
    class WorkingHoursController < API::BaseController
      before_action :set_provider
      before_action :set_working_hour, only: [:update, :destroy]

      def index
        render json: @provider.working_hours.order(:wday, :opening).map { |working_hour| serialize(working_hour) }
      end

      def create
        working_hour = @provider.working_hours.build(working_hour_params)
        if working_hour.save
          ::Assistant::BroadcastOnSubscribeJob.perform_later
          render json: serialize(working_hour), status: :created
        else
          render json: {errors: working_hour.errors.full_messages}, status: :unprocessable_entity
        end
      end

      def update
        if @working_hour.update(working_hour_params)
          ::Assistant::BroadcastOnSubscribeJob.perform_later
          render json: serialize(@working_hour)
        else
          render json: {errors: @working_hour.errors.full_messages}, status: :unprocessable_entity
        end
      end

      def destroy
        @working_hour.destroy!
        ::Assistant::BroadcastOnSubscribeJob.perform_later
        head :no_content
      end

      private

      def set_provider
        @provider = Provider::Profile.find_by!(code: params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def set_working_hour
        return unless @provider

        @working_hour = @provider.working_hours.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:working_hour_not_found, :not_found)
      end

      def working_hour_params
        permitted              = params.permit(:wday, :opening, :closing, :slots, :timezone)
        permitted[:slots]    ||= 1
        permitted[:timezone] ||= Organization.current.timezone
        permitted
      end

      def serialize(working_hour)
        {
          id: working_hour.id,
          wday: working_hour.wday,
          opening: working_hour.opening,
          closing: working_hour.closing,
          slots: working_hour.slots,
          timezone: working_hour.timezone
        }
      end
    end
  end
end
