require 'rails_helper'

module Provider
  RSpec.describe ManagementTool, type: :model do
    let(:management_tool) { described_class.new }
    let(:operation_agent) { described_class.new(conversation: conversation) }
    let(:assistant) { operation_agent.assistant }
    let!(:conversation) { create(:conversation_record, :with_account) }

    describe '#create' do
      context 'when valid attributes are provided' do
        it 'creates a new profile' do
          expect do
            management_tool.create(
              name: 'John Doe',
              birth_date: '1990-01-01',
              phone: '+639471399977',
              address: Faker::Address.full_address
            )
          end.to change(Profile.all, :count).by(1)
        end
      end

      context 'when invalid attributes are provided' do
        it 'returns an error message' do
          expect do
            expect(
              management_tool.create(
              name: '',
              birth_date: '1990-01-01',
              phone: '+6394713997',
              address: Faker::Address.full_address
              ) 
            ).to include('Failure')
          end.not_to change(Profile.all, :count)
        end
      end
    end

    describe '#search' do
      xcontext 'when search criteria are provided' do
        it 'returns matching profiles' do
          # Assuming profiles are already created in the test database
          result = management_tool.search(name: 'John Doe')
          expect(result).to include('Success')
        end
      end

      xcontext 'when no search criteria are provided' do
        it 'returns an error message' do
          result = management_tool.search
          expect(result).to include('Please select the search criteria')
        end
      end
    end

    describe '#update' do
      xcontext 'when valid attributes are provided' do
        it 'updates the profile' do
          result = management_tool.update(code: '123', name: 'Jane Doe')
          expect(result).to include('Success')
        end
      end

      xcontext 'when the profile does not exist' do
        it 'returns an error message' do
          result = management_tool.update(code: '999', name: 'Jane Doe')
          expect(result).to include('does not exist')
        end
      end
    end
  end
end
