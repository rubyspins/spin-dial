# frozen_string_literal: true
# strict: true

require_relative "spin_dial/version"
require_relative "spin_dial/errors"
require_relative "spin_dial/bucket"
require_relative "spin_dial/state"
require_relative "spin_dial/memory_store"
require_relative "spin_dial/dial"

# Feature flags with deterministic percentage rollouts and allowlists.
module SpinDial
  def self.new(store, flags:, refresh_seconds: Dial::DEFAULT_REFRESH_SECONDS, clock: SystemClock.new, on_error: nil, &)
    Dial.new(store, flags:, refresh_seconds:, clock:, on_error:, &)
  end

  def self.bucket(flag, actor) = Bucket.for(flag, actor)

  def self.memory_store = MemoryStore.new
end
