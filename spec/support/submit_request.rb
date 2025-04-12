module SubmitRequest
  def submit_request(example, params: nil, headers: nil)
    method, path = example.metadata.dig(:example_group, :description).split(" ")

    send(method.downcase, path, params: params, headers: headers)
  end
end

RSpec.configure do |config|
  config.include SubmitRequest, type: :request
end
