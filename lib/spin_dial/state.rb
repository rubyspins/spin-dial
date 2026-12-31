# frozen_string_literal: true
# strict: true

require_relative "bucket"

module SpinDial
  # Monotonic clock in seconds for cache TTL checks.
  class SystemClock
    def now_s = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Deterministic clock for tests.
  class ManualClock
    def initialize(now_s = 0.0)
      @now = now_s.to_f # strict: allow Integer or Float seconds
    end

    def now_s = @now

    def advance(seconds)
      @now += seconds.to_f # strict: allow Integer or Float seconds
    end
  end

  # Audit record passed to the optional change callback whenever a flag is modified.
  class Change
    attr_reader :action, :flag, :percent_bps, :actor_id

    def initialize(action:, flag:, percent_bps: nil, actor_id: nil)
      @action = action
      @flag = flag
      @percent_bps = percent_bps
      @actor_id = actor_id
    end

    def percent = @percent_bps.nil? ? nil : @percent_bps / 100.0

    def to_s
      case @action
      when :set then "set #{@flag} #{Bucket.format_bps(@percent_bps.to_i)}"
      when :allow then "allow #{@flag} #{@actor_id}"
      when :disallow then "disallow #{@flag} #{@actor_id}"
      else "#{@action} #{@flag}"
      end
    end
  end

  # Immutable state of a single flag loaded into a Snapshot.
  class FlagState
    OFF = "off"
    PARTIAL = "partial"
    ON = "on"

    attr_reader :flag, :mode, :percent_bps

    def initialize(flag:, mode: OFF, percent_bps: 0, allowed_ids: [])
      @flag = flag
      @mode = normalize_mode(mode)
      @percent_bps = percent_bps
      @allowed = build_allowed(allowed_ids)
    end

    def percent = @percent_bps / 100.0

    def allowed_ids = @allowed.keys.sort

    def allowed_count = @allowed.length

    def on?(actor_id = nil)
      return false if @mode == OFF
      return true if @mode == ON
      return false if actor_id.nil?
      return true if @allowed.key?(actor_id)
      return false if @percent_bps <= 0
      return true if @percent_bps >= Bucket::SCALE

      Bucket.for(@flag, actor_id) < @percent_bps
    end

    def summary
      case @mode
      when OFF then "#{@flag}: off"
      when ON then "#{@flag}: on (100%)"
      else "#{@flag}: #{Bucket.format_bps(@percent_bps)} (allowed: #{@allowed.length})"
      end
    end

    private

    def normalize_mode(raw)
      return ON if raw == ON
      return PARTIAL if raw == PARTIAL

      OFF
    end

    def build_allowed(ids)
      map = {}
      ids.each { |id| map[id.to_s] = true }
      map
    end
  end

  # Immutable read-only map of FlagState entries swapped atomically on reload.
  class Snapshot
    def initialize = @states = {}

    def put(state)
      @states[state.flag] = state
      nil
    end

    def fetch(flag)
      raw = @states[flag]
      raw.is_a?(FlagState) ? raw : nil # strict: allow Hash[String, FlagState] value
    end
  end
end
