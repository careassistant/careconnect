# frozen_string_literal: true

# Helpers shared by the ReAct live smoke specs (spec/domains/re_act/integration/).
module ReActSmoke
  # The wall-clock anchor every smoke example runs under — recording AND
  # replay. Without this, cassettes have a built-in expiry: a frozen
  # tool-call arg like "2026-07-13T10:00:00" (computed from
  # next_occurring(:monday) at recording time) stops matching the spec's own
  # freshly-computed monday the moment the real calendar rolls past it, and
  # date-relative analytics data drifts out from under recorded queries.
  # Anchoring recording and replay to the same date makes both deterministic
  # forever.
  #
  # When doing a full re-record, move this to the re-recording day (any
  # mid-morning weekday time) — never re-record with a RECORDED_AT in the
  # past, or the LLM's own "today" reasoning and the DB's clock disagree.
  RECORDED_AT = "2026-07-08T10:00:00+08:00"

  # Postgres sequences advance across process runs even under
  # DatabaseCleaner's transaction strategy, and HashID codes derive from raw
  # ids — pinning the sequence keeps id-derived codes identical between the
  # recording run and every replay. setval bypasses transaction rollback, so
  # each example must pin to ids no other example uses.
  def pin_next_id!(table, id)
    ActiveRecord::Base.connection.execute(
      "SELECT setval(pg_get_serial_sequence('#{table}', 'id'), #{id}, false)"
    )
  end
end

# Opt-in per describe block: `include_context "ReAct smoke clock"`.
#
# A TICKING offset clock, not travel_to's frozen instant: SessionOrchestrator
# and friends stamp real elapsed time (finish! sets ends_at = Time.zone.now,
# which must land after starts_at), so a hard freeze makes a start-then-finish
# flow invalid. Stubbing the same surface TimeHelpers does (Time.now,
# Date.today, DateTime.now) with an anchor + real elapsed offset keeps every
# derived clock (Time.current, Time.zone.now, Date.current) on the recording
# day while seconds still pass within an example.
RSpec.shared_context "ReAct smoke clock" do
  before do
    anchor    = Time.zone.parse(ReActSmoke::RECORDED_AT)
    real_base = Process.clock_gettime(Process::CLOCK_REALTIME)
    ticking   = -> { anchor + (Process.clock_gettime(Process::CLOCK_REALTIME) - real_base) }

    allow(Time).to receive(:now) { ticking.call.to_time }
    allow(Date).to receive(:today) { ticking.call.to_date }
    allow(DateTime).to receive(:now) { ticking.call.to_datetime }
  end
end

RSpec.configure do |config|
  config.include ReActSmoke
end
