# frozen_string_literal: true
# strict: true

require_relative "bucket"
require_relative "errors"
require_relative "state"

module SpinDial
  # Thread-safe TTL snapshot cache with outage fallback and single-report error handling.
  class SnapshotCache
    attr_reader :refresh_seconds

    def initialize(store, refresh_seconds:, clock:, on_error: nil)
      @store = store
      @refresh_seconds = refresh_seconds
      @clock = clock
      @on_error = on_error
      @lock = Mutex.new
      @snapshot = Snapshot.new
      @loaded_at = -1.0
      @ever_loaded = false
      @error_reported = false
    end

    def current
      now = current_time
      return @snapshot if @loaded_at >= 0.0 && (now - @loaded_at) < @refresh_seconds

      @lock.synchronize do
        now_locked = current_time
        reload_unlocked(now_locked) if @loaded_at < 0.0 || (now_locked - @loaded_at) >= @refresh_seconds
        @snapshot
      end
    end

    def reload!
      @lock.synchronize { reload_unlocked(current_time) }
      nil
    end

    private

    def current_time
      @clock.now_s.to_f # strict: allow injectable clock
    end

    def reload_unlocked(now)
      fresh = Snapshot.new
      @store.load_into(fresh) # strict: allow store adapter dispatch
      @snapshot = fresh
      @loaded_at = now
      @ever_loaded = true
      @error_reported = false
      nil
    rescue StandardError => e
      @loaded_at = now
      report_store_error(e)
      nil
    end

    def report_store_error(error)
      return nil if @error_reported

      @error_reported = true
      if @on_error.nil?
        warn "spin-dial: store read failed (#{error.class}: #{error.message}); using #{@ever_loaded ? "last known flags" : "off"}"
      else
        @on_error.call(error) # strict: allow user error callback
      end
      nil
    end
  end

  # Cached feature flag evaluator and mutator with bounded refresh interval and outage fallback.
  class Dial
    DEFAULT_REFRESH_SECONDS = 5.0

    attr_reader :flags

    def initialize(store, flags:, refresh_seconds: DEFAULT_REFRESH_SECONDS, clock: SystemClock.new, on_error: nil, &on_change)
      @store = store
      @flags = normalize_flags(flags)
      @cache = SnapshotCache.new(store, refresh_seconds: validate_refresh(refresh_seconds), clock:, on_error:)
      @on_change = on_change
    end

    def refresh_seconds = @cache.refresh_seconds

    def on?(flag, actor = nil)
      name = require_flag(flag)
      actor_id = actor.nil? ? nil : Bucket.normalize_actor_id(actor)
      state = @cache.current.fetch(name)
      return false if state.nil?

      state.on?(actor_id)
    end

    def status(flag)
      name = require_flag(flag)
      @cache.current.fetch(name) || FlagState.new(flag: name)
    end

    def list
      snap = @cache.current
      @flags.map { |name| snap.fetch(name) || FlagState.new(flag: name) }
    end

    def set(flag, percent:)
      name = require_flag(flag)
      bps = Bucket.percent_to_bps(percent)
      @store.write_percent(name, bps) # strict: allow store adapter dispatch
      @cache.reload!
      emit_change(Change.new(action: :set, flag: name, percent_bps: bps))
      bps / 100.0
    end

    def on(flag)
      name = require_flag(flag)
      @store.write_on(name) # strict: allow store adapter dispatch
      @cache.reload!
      emit_change(Change.new(action: :on, flag: name, percent_bps: Bucket::SCALE))
      true
    end

    def off(flag)
      name = require_flag(flag)
      @store.write_off(name) # strict: allow store adapter dispatch
      @cache.reload!
      emit_change(Change.new(action: :off, flag: name, percent_bps: 0))
      false
    end

    def allow(flag, actor)
      name = require_flag(flag)
      actor_id = Bucket.normalize_actor_id(actor)
      @store.write_allow(name, actor_id) # strict: allow store adapter dispatch
      @cache.reload!
      emit_change(Change.new(action: :allow, flag: name, actor_id:))
      true
    end

    def disallow(flag, actor)
      name = require_flag(flag)
      actor_id = Bucket.normalize_actor_id(actor)
      @store.write_disallow(name, actor_id) # strict: allow store adapter dispatch
      @cache.reload!
      emit_change(Change.new(action: :disallow, flag: name, actor_id:))
      true
    end

    def reload!
      @cache.reload!
      true
    end

    private

    def normalize_flags(raw)
      raise ArgumentError, "flags must be a non-empty Array" unless raw.is_a?(Array) && !raw.empty?

      out = []
      raw.each do |item|
        name = Bucket.normalize_flag(item)
        out << name unless out.include?(name)
      end
      out.freeze
    end

    def validate_refresh(seconds)
      raise ArgumentError, "refresh_seconds must be a non-negative number" unless seconds.is_a?(Integer) || seconds.is_a?(Float)

      val = seconds.to_f # strict: allow Integer or Float refresh interval
      raise ArgumentError, "refresh_seconds must be a non-negative finite number" if val.nan? || val.infinite? || val < 0.0

      val
    end

    def require_flag(flag)
      name = Bucket.normalize_flag(flag)
      raise ArgumentError, "unknown flag: #{name.inspect}" unless @flags.include?(name)

      name
    end

    def emit_change(change)
      cb = @on_change
      return nil if cb.nil?

      cb.call(change) # strict: allow user change callback
      nil
    end
  end
end
