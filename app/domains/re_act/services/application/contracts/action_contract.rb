# frozen_string_literal: true

module ReAct
  module Application
    module Contracts
      # dry-validation of LLM-produced tool arguments (spec §11.2, design
      # §4.3). Built per tool from the Phase 3 schema convention:
      #   {name => {type: :string|:integer|:number|:boolean|:array|:string_or_hash, description:, required:}}
      # Invalid args are feedback (Failure[:tool_error, …] → error
      # observation), never exceptions (spec §6.3).
      class ActionContract
        include Dry::Monads[:result]

        # A preset name or an explicit {from,to} range — models send either a
        # JSON-encoded string or a raw object interchangeably, so both must validate.
        STRING_OR_HASH = (Dry::Types["params.string"] | Dry::Types["params.hash"]).freeze

        TYPE_SPECS = {
          string: :string,
          integer: :integer,
          number: :float,
          boolean: :bool,
          array: :array,
          string_or_hash: STRING_OR_HASH
        }.freeze

        def self.for(schema)
          return new(nil) if schema.empty?

          contract = Dry::Validation.Contract do
            params do
              schema.each do |name, spec|
                type = TYPE_SPECS.fetch(spec.fetch(:type, :string), :string)
                spec[:required] ? required(name).filled(type) : optional(name).maybe(type)
              end
            end
          end

          new(contract)
        end

        def initialize(contract)
          @contract = contract
        end

        def call(args)
          return Success(args.to_h.transform_keys(&:to_sym)) if @contract.nil?

          result = @contract.call(args.to_h)
          return Success(result.to_h) if result.success?

          # rubocop:disable Rails/DeprecatedActiveModelErrorsMethods
          Failure[:tool_error, "invalid arguments: #{result.errors.to_h}"]
          # rubocop:enable Rails/DeprecatedActiveModelErrorsMethods
        end
      end
    end
  end
end
