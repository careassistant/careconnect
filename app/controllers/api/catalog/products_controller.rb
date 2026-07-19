# frozen_string_literal: true

module API
  module Catalog
    class ProductsController < API::BaseController
      before_action :set_product, only: [:show, :update, :destroy, :report]

      def index
        scope = ::Catalog::Product.order(:name)
        scope = scope.search(params[:q]) if params[:q].present?
        render json: scope.map { |p| product_payload(p) }
      end

      def show
        render json: product_payload(@product)
      end

      def create
        product = ::Catalog::Product.new(product_params)
        authorize! product
        product.save!
        ::Assistant::SendAvailableProductsServicesJob.perform_later
        render json: product_payload(product), status: :created
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.messages}, status: :unprocessable_entity
      end

      def update
        authorize! @product
        @product.update!(product_params)
        ::Assistant::SendAvailableProductsServicesJob.perform_later
        render json: product_payload(@product)
      rescue ActiveRecord::RecordInvalid => e
        render json: {errors: e.record.errors.messages}, status: :unprocessable_entity
      end

      def destroy
        authorize! @product
        @product.destroy!
        head :no_content
      end

      def report
        authorize! @product, to: :report?
        render json: ::Catalog::ItemReport.new(item: @product, days: params[:days]).call
      end

      private

      def set_product
        @product = ::Catalog::Product.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:not_found, :not_found)
      end

      def product_params
        params.permit(:name, :description, :sku, :price_cents, :status, :commission_rate, :max_commission_rate)
      end

      def product_payload(product)
        {
          id: product.id,
          code: product.code,
          sku: product.sku,
          name: product.name,
          description: product.description,
          price_cents: product.price_cents,
          status: product.status,
          commission_rate: product.commission_rate,
          max_commission_rate: product.max_commission_rate,
          max_commission_amount_cents: product.max_commission_amount.cents,
          created_at: product.created_at,
          updated_at: product.updated_at
        }
      end
    end
  end
end
