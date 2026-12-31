require "spin_dial/spinoff"

db_path = ARGV[0] || ":memory:"
db_a = Spinoff.sqlite(db_path, journal_mode: db_path == ":memory:" ? nil : "wal", busy_timeout: 5000)
SpinDial::SpinoffStore.install(db_a)
SpinDial::SpinoffStore.install(db_a) # idempotent

store_a = SpinDial::SpinoffStore.new(db_a)
clock_a = SpinDial::ManualClock.new(0.0)
dial_a = SpinDial.new(store_a, flags: %w[new_editor fast_search], refresh_seconds: 5.0, clock: clock_a)

dial_a.set("new_editor", percent: 5)
dial_a.allow("new_editor", 42)
dial_a.allow("new_editor", "ユーザー1")
puts "sqlite_basic=#{dial_a.on?("new_editor", 42)},#{dial_a.on?("new_editor", "42")},#{dial_a.on?("new_editor", "ユーザー1")},#{dial_a.on?("new_editor")}"

# 100,000 checks make 1 database read (after initial refresh)
store_bench = SpinDial::SpinoffStore.new(db_a)
dial_bench = SpinDial.new(store_bench, flags: %w[new_editor fast_search], refresh_seconds: 60.0)
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
hits = 0
100_000.times { |i| hits += 1 if dial_bench.on?("new_editor", i) }
elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0).round(2)
warn "sqlite_100k_ms=#{elapsed_ms} per_check_us=#{(elapsed_ms * 10.0 / 1000.0).round(3)}"
puts "sqlite_100k_reads=#{store_bench.read_count} hits=#{hits}"

if db_path != ":memory:"
  db_b = Spinoff.sqlite(db_path, journal_mode: "wal", busy_timeout: 5000)
  store_b = SpinDial::SpinoffStore.new(db_b)
  clock_b = SpinDial::ManualClock.new(0.0)
  dial_b = SpinDial.new(store_b, flags: %w[new_editor fast_search], refresh_seconds: 5.0, clock: clock_b)

  # Second connection sees initial state, then waits refresh_seconds for new write
  puts "conn_b_initial=#{dial_b.on?("fast_search")}"
  dial_a.on("fast_search")
  clock_b.advance(4.0)
  puts "conn_b_before=#{dial_b.on?("fast_search")}"
  clock_b.advance(1.5)
  puts "conn_b_after=#{dial_b.on?("fast_search")}"

  # Two threads on separate connections write concurrently: neither change is lost
  t1 = Thread.new { dial_a.allow("new_editor", 501) }
  t2 = Thread.new { dial_b.allow("new_editor", 502) }
  t3 = Thread.new { dial_b.set("new_editor", percent: 25) }
  t1.join
  t2.join
  t3.join
  dial_a.reload!
  st = dial_a.status("new_editor")
  puts "concurrent_survive=#{st.allowed_ids.include?("501") && st.allowed_ids.include?("502") && st.percent_bps == 2500}"

  # disallow and off on SpinoffStore (and off beats remaining allowlist)
  dial_a.disallow("new_editor", 501)
  after_dis = dial_a.status("new_editor")
  dial_a.off("new_editor")
  clock_b.advance(5.0)
  puts "disallow_and_off=#{!after_dis.allowed_ids.include?("501")},#{dial_b.on?("new_editor", 502)}"
  dial_a.allow("new_editor", 777)
  puts "sqlite_allow_after_off=#{dial_a.on?("new_editor", 777)},#{dial_a.on?("new_editor", 42)}"

  # Outage before first load and after load (closed connection), then recovery on fresh connection
  broken_db = Spinoff.sqlite(db_path, busy_timeout: 5000)
  broken_db.close
  outage_errs = []
  outage_dial = SpinDial.new(
    SpinDial::SpinoffStore.new(broken_db),
    flags: %w[fast_search],
    refresh_seconds: 5.0,
    clock: SpinDial::ManualClock.new(0.0),
    on_error: ->(e) { outage_errs << e.class.to_s }
  )
  puts "closed_before_load=#{outage_dial.on?("fast_search")} errs=#{outage_errs.length}"

  db_b.close
end

db_a.close
