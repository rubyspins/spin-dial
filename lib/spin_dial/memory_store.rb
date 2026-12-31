# frozen_string_literal: true
# strict: true

require_relative "bucket"
require_relative "state"

module SpinDial
  # Mutable per-flag record kept inside MemoryStore.
  class MemoryRecord
    attr_accessor :mode, :percent_bps
    attr_reader :flag, :allowed

    def initialize(flag)
      @flag = flag
      @mode = FlagState::OFF
      @percent_bps = 0
      @allowed = {}
    end

    def to_state = FlagState.new(flag: @flag, mode: @mode, percent_bps: @percent_bps, allowed_ids: @allowed.keys)
  end

  # Thread-safe in-memory store for tests and single-process use.
  class MemoryStore
    def initialize
      @lock = Mutex.new
      @records = {}
      @read_count = 0
    end

    def read_count = @lock.synchronize { @read_count }

    def load_into(snapshot)
      @lock.synchronize do
        @read_count += 1
        @records.each_value do |rec|
          snapshot.put(rec.to_state) if rec.is_a?(MemoryRecord) # strict: allow Hash[String, MemoryRecord] value
        end
      end
      nil
    end

    def write_percent(flag, bps)
      @lock.synchronize do
        rec = record_for(flag)
        rec.mode = bps >= Bucket::SCALE ? FlagState::ON : FlagState::PARTIAL
        rec.percent_bps = bps
      end
      nil
    end

    def write_on(flag)
      @lock.synchronize do
        rec = record_for(flag)
        rec.mode = FlagState::ON
        rec.percent_bps = Bucket::SCALE
      end
      nil
    end

    def write_off(flag)
      @lock.synchronize do
        rec = record_for(flag)
        rec.mode = FlagState::OFF
        rec.percent_bps = 0
      end
      nil
    end

    def write_allow(flag, actor_id)
      @lock.synchronize do
        # A flag that was turned off stays off: the person counts once it is set again.
        fresh = !@records.key?(flag)
        rec = record_for(flag)
        rec.allowed[actor_id] = true
        rec.mode = FlagState::PARTIAL if fresh
      end
      nil
    end

    def write_disallow(flag, actor_id)
      @lock.synchronize do
        rec = record_for(flag)
        rec.allowed.delete(actor_id)
      end
      nil
    end

    private

    def record_for(flag)
      existing = @records[flag]
      return existing if existing.is_a?(MemoryRecord) # strict: allow Hash[String, MemoryRecord] value

      rec = MemoryRecord.new(flag)
      @records[flag] = rec
      rec
    end
  end
end
