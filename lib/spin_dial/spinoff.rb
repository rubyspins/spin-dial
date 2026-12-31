# frozen_string_literal: true
# strict: true

require "spinoff"
require_relative "../spin_dial"

module SpinDial
  # Spinoff-backed store for SQLite and PostgreSQL using dataset operations with no raw SQL.
  class SpinoffStore
    FLAGS_TABLE = :spin_dial_flags
    ALLOWS_TABLE = :spin_dial_allows
    BUSY_RETRIES = 20

    def self.install(db)
      db.transaction(immediate: true) do
        db.advisory_lock("spin_dial.install")
        create_flags_table(db)
        create_allows_table(db)
      end
      nil
    end

    def self.create_flags_table(db)
      db.create_table?(FLAGS_TABLE) do |t|
        t.string :flag, primary_key: true
        t.string :mode, null: false, default: FlagState::OFF
        t.integer :percent_bps, null: false, default: 0
      end
      nil
    end
    private_class_method :create_flags_table

    def self.create_allows_table(db)
      db.create_table?(ALLOWS_TABLE) do |t|
        t.string :flag, null: false
        t.string :actor_id, null: false
        t.primary_key %i[flag actor_id]
      end
      nil
    end
    private_class_method :create_allows_table

    def initialize(db)
      @db = db
      @lock = Mutex.new
      @read_count = 0
    end

    def read_count = @lock.synchronize { @read_count }

    def load_into(snapshot)
      @lock.synchronize do
        @read_count += 1
        flags_rows = @db[FLAGS_TABLE].select(:flag, :mode, :percent_bps).all # strict: allow Spinoff dataset read
        allow_rows = @db[ALLOWS_TABLE].select(:flag, :actor_id).all # strict: allow Spinoff dataset read
        populate_snapshot(snapshot, flags_rows, allow_rows)
      end
      nil
    end

    def write_percent(flag, bps)
      mode = bps >= Bucket::SCALE ? FlagState::ON : FlagState::PARTIAL
      with_flag_lock(flag) { upsert_flag(flag, mode, bps) }
      nil
    end

    def write_on(flag)
      with_flag_lock(flag) { upsert_flag(flag, FlagState::ON, Bucket::SCALE) }
      nil
    end

    def write_off(flag)
      with_flag_lock(flag) { upsert_flag(flag, FlagState::OFF, 0) }
      nil
    end

    def write_allow(flag, actor_id)
      with_flag_lock(flag) do
        @db[FLAGS_TABLE].insert_conflict.insert(flag:, mode: FlagState::PARTIAL, percent_bps: 0) # strict: allow Spinoff dataset write
        @db[FLAGS_TABLE].where(flag:, mode: FlagState::OFF).update(mode: FlagState::PARTIAL) # strict: allow Spinoff dataset write
        @db[ALLOWS_TABLE].insert_conflict.insert(flag:, actor_id:) # strict: allow Spinoff dataset write
      end
      nil
    end

    def write_disallow(flag, actor_id)
      with_flag_lock(flag) do
        @db[ALLOWS_TABLE].where(flag:, actor_id:).delete # strict: allow Spinoff dataset delete
      end
      nil
    end

    private

    def upsert_flag(flag, mode, bps)
      @db[FLAGS_TABLE]
        .insert_conflict(
          target: [:flag],
          update: { mode: Spinoff.excluded(:mode), percent_bps: Spinoff.excluded(:percent_bps) }
        )
        .insert(flag:, mode:, percent_bps: bps) # strict: allow Spinoff dataset upsert
      nil
    end

    def with_flag_lock(flag)
      attempts = 0
      loop do
        return @lock.synchronize do
          @db.transaction(immediate: true) do # strict: allow Spinoff transaction
            @db.advisory_lock("spin_dial.#{flag}") # strict: allow Spinoff advisory lock
            yield
          end
        end
      rescue Spinoff::DatabaseBusy
        attempts += 1
        raise if attempts >= BUSY_RETRIES

        sleep(0.01 * attempts)
      end
    end

    def populate_snapshot(snapshot, flags_rows, allow_rows)
      allow_flags = []
      allow_actors = []
      extract_allows(allow_rows, allow_flags, allow_actors)
      populate_flag_rows(snapshot, flags_rows, allow_flags, allow_actors)
      populate_orphan_allows(snapshot, allow_flags, allow_actors)
      nil
    end

    def extract_allows(allow_rows, allow_flags, allow_actors)
      allow_rows.each do |row|
        allow_flags << row["flag"].to_s # strict: allow database row value
        allow_actors << row["actor_id"].to_s # strict: allow database row value
      end
      nil
    end

    def populate_flag_rows(snapshot, flags_rows, allow_flags, allow_actors)
      flags_rows.each do |row|
        flag = row["flag"].to_s # strict: allow database row value
        mode = row["mode"].to_s # strict: allow database row value
        bps = row["percent_bps"].to_i # strict: allow database row value
        snapshot.put(FlagState.new(flag:, mode:, percent_bps: bps, allowed_ids: allows_for(allow_flags, allow_actors, flag)))
      end
      nil
    end

    def populate_orphan_allows(snapshot, allow_flags, allow_actors)
      allow_flags.each do |flag|
        next unless snapshot.fetch(flag).nil?

        ids = allows_for(allow_flags, allow_actors, flag)
        snapshot.put(FlagState.new(flag:, mode: FlagState::PARTIAL, percent_bps: 0, allowed_ids: ids))
      end
      nil
    end

    def allows_for(allow_flags, allow_actors, target_flag)
      ids = []
      idx = 0
      while idx < allow_flags.length
        ids << allow_actors[idx] if allow_flags[idx] == target_flag
        idx += 1
      end
      ids
    end
  end
end
