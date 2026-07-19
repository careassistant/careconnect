# frozen_string_literal: true

module API
  module Catalog
    class ServicesController < API::BaseController
      before_action :set_service, only: [:show, :update, :destroy, :report]

      def index
        scope = ::Catalog::Service.order(:name)
        scope = scope.search(params[:q]) if params[:q].present?
        render json: scope.map { |s| service_payload(s) }
      end

      def show
        render json: service_payload(@service)
      end

      def create
        service = ::Catalog::Service.new(service_params)
        authorize! service
        service.save!
        ::Assistant::SendAvailableProductsServicesJob.perform_later
        render json: service_payload(service), status: :created
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.messages}, status: :unprocessable_entity
      end

      def update
        authorize! @service
        @service.update!(service_params)
        ::Assistant::SendAvailableProductsServicesJob.perform_later
        render json: service_payload(@service)
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.messages}, status: :unprocessable_entity
      end

      def destroy
        authorize! @service
        @service.destroy!
        head :no_content
      end

      def report
        authorize! @service, to: :report?
        render json: ::Catalog::ItemReport.new(item: @service, days: params[:days]).call
      end

      private

      def set_service
        @service = ::Catalog::Service.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:not_found, :not_found)
      end

      def service_params
        params.permit(:name, :description, :price_cents, :status, :commission_rate, :max_commission_rate)
      end

      def service_payload(service)
        {
          id: service.id,
          code: service.code,
          name: service.name,
          description: service.description,
          price_cents: service.price_cents,
          status: service.status,
          commission_rate: service.commission_rate,
          max_commission_rate: service.max_commission_rate,
          max_commission_amount_cents: service.max_commission_amount.cents,
          created_at: service.created_at,
          updated_at: service.updated_at
        }
      end
    end
  end
end
