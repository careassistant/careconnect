# frozen_string_literal: true

module API
  class CustomersController < API::BaseController
    before_action :set_customer, only: [:show, :update]

    def index
      scope = case params[:scope]
              when "anonymous" then Customer::Record.anonymous.where(created_at: 7.days.ago..)
              when "all" then Customer::Record.identified.or(Customer::Record.anonymous.where(created_at: 7.days.ago..))
              else Customer::Record.identified
              end
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.order(:name).map { |c| customer_summary(c) }
    end

    def show
      render json: customer_detail(@customer)
    end

    def create
      customer = Customer::Record.new(customer_params)
      return render_error(:contact_required, :unprocessable_entity) if contact_missing?(customer)

      customer.save!
      render json: customer_detail(customer), status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def update
      @customer.assign_attributes(customer_params)
      return render_error(:contact_required, :unprocessable_entity) if contact_missing?(@customer)

      @customer.save!
      render json: customer_detail(@customer)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    private

    def set_customer
      @customer = Customer::Record.find_by_hashid(params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:customer_not_found, :not_found)
    end

    def contact_missing?(customer)
      customer.email.blank? && customer.msisdn.blank?
    end

    def customer_params
      params.permit(:name, :email, :msisdn, :age, :birth_date, :full_address)
    end

    def customer_summary(customer)
      {
        id: customer.hashid,
        code: customer.hashid,
        name: customer.name,
        email: customer.email,
        msisdn: customer.msisdn,
        identified: customer.identified?
      }
    end

    def customer_detail(customer)
      customer_summary(customer).merge(
        full_address: customer.full_address,
        age: customer.age,
        birth_date: customer.birth_date
      )
    end
  end
end
