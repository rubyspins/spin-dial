# frozen_string_literal: true
# strict: true

require_relative "bucket"
require_relative "errors"
require_relative "state"

module SpinDial
  # Thread-safe, fork-safe TTL snapshot cache with outage fallback and single-report error handling.
  class SnapshotCache
    EMPTY_SNAPSHOT = Snapshot.new

    attr_reader :refresh_seconds

    def initialize(store, refresh_seconds:, clock:, on_error: nil)
      @store = store
      @refresh_seconds = refresh_seconds
      @clock = clock
      @on_error = on_error
      @lock = Mutex.new
      @snapshot = EMPTY_SNAPSHOT
      @loaded_at = -1.0
      @pid = Process.pid
      @failing = false
    end

    # While one thread reloads, the others go on with the flags they have.
    def current
      return @snapshot if fresh?
      return @snapshot unless take_lock

      error = nil
      begin
        reset_after_fork
        error = reload_unlocked unless fresh?
      ensure
        @lock.unlock
      end
      report(error) unless error.nil?
      @snapshot
    end

    # Reads the store now. Says whether that worked.
    def reload!
      error = @lock.synchronize do
        reset_after_fork
        reload_unlocked
      end
      report(error) unless error.nil?
      !@failing
    end

    private

    def fresh? = @pid == Process.pid && @loaded_at >= 0.0 && (current_time - @loaded_at) < @refresh_seconds

    # False when another thread is reloading and there are flags to go on with.
    def take_lock
      return true if @lock.try_lock
      return false if @pid == Process.pid && !@snapshot.equal?(EMPTY_SNAPSHOT)

      @lock.lock
      true
    end

    def current_time
      @clock.now_s.to_f # strict: allow injectable clock
    end

    def reset_after_fork
      return nil if @pid == Process.pid

      @pid = Process.pid
      @loaded_at = -1.0
      @failing = false
      nil
    end

    # Gives the error that is still to be reported: the first of an outage.
    def reload_unlocked
      loaded = Snapshot.new
      @store.load_into(loaded) # strict: allow store adapter dispatch
      @snapshot = loaded
      @failing = false
      nil
    rescue StandardError => e
      reported = @failing
      @failing = true
      reported ? nil : e
    ensure
      @loaded_at = current_time
    end

    # Outside the lock, and without letting a broken callback fail a check.
    def report(error)
      if @on_error.nil?
        fallback = @snapshot.equal?(EMPTY_SNAPSHOT) ? "off" : "last known flags"
        warn "spin-dial: store read failed (#{error.class}: #{error.message}); using #{fallback}"
      else
        @on_error.call(error) # strict: allow user error callback
      end
      nil
    rescue StandardError => e
      warn "spin-dial: on_error failed (#{e.class}: #{e.message})"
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

    def allow(flag, actor) = update_actor(flag, actor, :allow)

    def disallow(flag, actor) = update_actor(flag, actor, :disallow)

    # Reads the store now, and says whether that worked.
    def reload! = @cache.reload!

    private

    def update_actor(flag, actor, action)
      name = require_flag(flag)
      actor_id = Bucket.normalize_actor_id(actor)
      if action == :allow
        @store.write_allow(name, actor_id) # strict: allow store adapter dispatch
      else
        @store.write_disallow(name, actor_id) # strict: allow store adapter dispatch
      end
      @cache.reload!
      emit_change(Change.new(action:, flag: name, actor_id:))
      true
    end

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
