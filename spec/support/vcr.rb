# frozen_string_literal: true

require "vcr"

VCR.configure do |config|
  config.hook_into :webmock
  config.allow_http_connections_when_no_cassette = false

  config.ignore_localhost = true
  config.ignore_host "chromedriver.storage.googleapis.com"

  config.cassette_library_dir = File.expand_path("../cassettes", __dir__)
  config.configure_rspec_metadata!
  config.default_cassette_options = {
    # Enable automatic expiration and re-recording of cassettes
    # re_record_interval: 1.week,
    record: ENV["CI"] ? :none : :once,
    record_on_error: false,
    match_requests_on: %i[method uri body]
  }

  # Make sure headers containing secrets aren't recorded in cassettes and stored in git
  %w[Authorization X-Api-Key].each do |sensitive_header|
    config.filter_sensitive_data("[#{sensitive_header.upcase}]") do |interaction|
      interaction.request.headers[sensitive_header]&.first
    end
  end
end

module VCR::RSpec::Metadata
  def vcr_cassette_name_for(metadata)
    description   =
      if metadata[:description].empty?
        # we have an "it { is_expected.to be something }" block
        metadata[:scoped_id].parameterize
      else
        metadata[:description].underscore
      end

    example_group =
      if metadata.key?(:example_group)
        metadata[:example_group]
      else
        metadata[:parent_example_group]
      end

    if example_group
      [vcr_cassette_name_for(example_group), description].join("/")
    else
      description
    end
  end
end

RSpec.configure do |config|
  # record_on_error: false is inert under configure_rspec_metadata!: VCR's own
  # integration ejects the cassette from an after(:each) hook where nothing
  # raises, so Cassette#run_failed? never flips and a FAILED example's partial
  # recording is still written to disk — where it then silently replays as if
  # it were a good recording. Marking the cassette failed ourselves (in an
  # after hook declared AFTER VCR's, so it runs BEFORE the eject — RSpec runs
  # after hooks in reverse declaration order) makes record_on_error behave as
  # documented: a red recording run writes nothing.
  config.after(:each, vcr: ->(v) { !!v }) do |example|
    VCR.current_cassette&.run_failed! if example.exception
  end

  def check_vcr_rerecord_mode
    cassette = VCR.current_cassette
    return unless cassette.present?
    return unless cassette.tags.include?(:rerecord) || ENV['RERECORD_CASSETTES']
    raise ':rerecord tag used in non-test env' unless Rails.env.test?

    File.write(cassette.file, '') if File.file?(cassette.file)
  end

  config.before :example do
    check_vcr_rerecord_mode
  end
end
