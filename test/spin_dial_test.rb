require "spin_dial"
require "spin_dial/road_cli"

puts "version=#{SpinDial::VERSION}"

def refusal
  yield
  "missed"
rescue StandardError => e
  "#{e.class}: #{e.message}"
end

class FlakyStore
  attr_accessor :failing

  def initialize(inner)
    @inner = inner
    @failing = false
  end

  def load_into(snapshot)
    raise "db unavailable" if @failing

    @inner.load_into(snapshot)
  end

  def write_percent(flag, bps) = @inner.write_percent(flag, bps)
  def write_on(flag) = @inner.write_on(flag)
  def write_off(flag) = @inner.write_off(flag)
  def write_allow(flag, actor_id) = @inner.write_allow(flag, actor_id)
  def write_disallow(flag, actor_id) = @inner.write_disallow(flag, actor_id)
end

class FakeCLI
  def initialize = @commands = {}

  def command(name, _desc, &block) = @commands[name] = block

  def run(name, args) = @commands.fetch(name).call(args)
end

class CaptureIO
  attr_reader :lines

  def initialize = @lines = []

  def puts(text) = @lines << text.to_s
end

class DialConnector
  attr_reader :opens, :closes

  def initialize(store, flags)
    @store = store
    @flags = flags
    @opens = 0
    @closes = 0
  end

  def with_dial
    @opens += 1
    dial = SpinDial.new(@store, flags: @flags)
    yield dial
  ensure
    @closes += 1
  end
end

# 1. Fixed bucket values (ASCII, Integer == String, Japanese UTF-8)
puts "bucket_42_int=#{SpinDial.bucket("new_editor", 42)}"
puts "bucket_42_str=#{SpinDial.bucket("new_editor", "42")}"
puts "bucket_same=#{SpinDial.bucket("new_editor", 42) == SpinDial.bucket("new_editor", "42")}"
puts "bucket_jp1=#{SpinDial.bucket("new_editor", "ユーザー1")}"
puts "bucket_jp2=#{SpinDial.bucket("fast_search", "田中")}"

# 2. 100,000-id rollout distribution, monotonicity, flag independence, and 0 / 0.01 / 99.99 / 100%
store = SpinDial.memory_store
clock = SpinDial::ManualClock.new(100.0)
audit = []
audit_percents = []
dial = SpinDial.new(store, flags: %w[new_editor fast_search], refresh_seconds: 5.0, clock:) do |c|
  audit << c.to_s
  audit_percents << c.percent unless c.percent.nil?
end

puts "refresh_seconds=#{dial.refresh_seconds} initial_off=#{dial.on?("new_editor")},#{dial.on?("new_editor", 42)}"

dial.set("new_editor", percent: 0)
c0 = 0
100_000.times { |i| c0 += 1 if dial.on?("new_editor", i) }

dial.set("new_editor", percent: 0.01)
c001 = 0
100_000.times { |i| c001 += 1 if dial.on?("new_editor", i) }

dial.set("new_editor", percent: 5)
in5 = {}
100_000.times { |i| in5[i] = true if dial.on?("new_editor", i) }

dial.set("fast_search", percent: 5)
overlap = 0
100_000.times { |i| overlap += 1 if dial.on?("fast_search", i) && in5.key?(i) }

dial.set("new_editor", percent: 25)
in25_count = 0
kept_all_5 = true
100_000.times do |i|
  on_now = dial.on?("new_editor", i)
  in25_count += 1 if on_now
  kept_all_5 = false if in5.key?(i) && !on_now
end

dial.set("new_editor", percent: 5)
lower_added = false
100_000.times do |i|
  on_now = dial.on?("new_editor", i)
  lower_added = true if on_now && !in5.key?(i)
end

dial.set("new_editor", percent: 99.99)
c9999 = 0
100_000.times { |i| c9999 += 1 if dial.on?("new_editor", i) }

dial.set("new_editor", percent: 100)
c100 = 0
100_000.times { |i| c100 += 1 if dial.on?("new_editor", i) }

puts "dist_0=#{c0} dist_001=#{c001} dist_5=#{in5.length} dist_25=#{in25_count} overlap=#{overlap}"
puts "monotonic_up=#{kept_all_5} monotonic_down=#{!lower_added}"
puts "dist_9999=#{c9999} dist_100=#{c100} no_actor_at_100=#{dial.on?("new_editor")}"

# 3. Rule precedence: off wins, then allowed, then percentage; no actor requires on-for-everyone
dial.off("new_editor")
dial.allow("new_editor", 42)
puts "allow_after_off=#{dial.on?("new_editor", 42)}"
dial.set("new_editor", percent: 0)
puts "after_allow=#{dial.on?("new_editor", 42)},#{dial.on?("new_editor", "42")},#{dial.on?("new_editor")},#{dial.on?("new_editor", 99)}"
unset = SpinDial.new(SpinDial.memory_store, flags: %w[new_editor])
unset.allow("new_editor", 42)
puts "allow_on_unset=#{unset.on?("new_editor", 42)},#{unset.on?("new_editor", 99)}"

dial.off("new_editor")
puts "off_beats_allow=#{dial.on?("new_editor", 42)},#{dial.on?("new_editor")}"

dial.set("new_editor", percent: 5)
puts "partial_with_allow=#{dial.on?("new_editor", 42)},#{dial.on?("new_editor")}"

dial.disallow("new_editor", 42)
puts "after_disallow_42=#{dial.status("new_editor").allowed_count}"

dial.on("new_editor")
puts "on_everyone=#{dial.on?("new_editor")},#{dial.on?("new_editor", "nobody")}"
puts "audit_count=#{audit.length} first=#{audit[0]} last=#{audit[-1]} pcts=#{audit_percents.length}"

# 4. Caching: 100,000 checks trigger exactly 1 store read; refresh delay propagates external changes
fresh_store = SpinDial.memory_store
fresh_store.write_percent("new_editor", 500)
fresh_clock = SpinDial::ManualClock.new(10.0)
reader = SpinDial.new(fresh_store, flags: %w[new_editor fast_search], refresh_seconds: 5.0, clock: fresh_clock)
100_000.times { |i| reader.on?("new_editor", i) }
puts "reads_for_100k=#{fresh_store.read_count}"

fresh_store.write_on("fast_search")
fresh_clock.advance(4.9)
before_refresh = reader.on?("fast_search")
fresh_clock.advance(0.2)
after_refresh = reader.on?("fast_search")
puts "refresh_delay=before:#{before_refresh},after:#{after_refresh},reads:#{fresh_store.read_count}"

# 5. Outage resilience: DB down before first load, recovers, then down after load, then recovers
inner = SpinDial.memory_store
inner.write_on("new_editor")
flaky = FlakyStore.new(inner)
flaky.failing = true
errors = []
outage_clock = SpinDial::ManualClock.new(0.0)
resilient = SpinDial.new(
  flaky,
  flags: %w[new_editor],
  refresh_seconds: 5.0,
  clock: outage_clock,
  on_error: ->(e) { errors << e.message }
)

r1 = resilient.on?("new_editor", 1)
outage_clock.advance(10.0)
r2 = resilient.on?("new_editor", 1)
puts "outage_before_load=#{r1},#{r2} errors=#{errors.length}"

flaky.failing = false
outage_clock.advance(5.0)
r3 = resilient.on?("new_editor", 1)

flaky.failing = true
inner.write_off("new_editor")
outage_clock.advance(5.0)
r4 = resilient.on?("new_editor", 1)
outage_clock.advance(5.0)
r5 = resilient.on?("new_editor", 1)
puts "outage_after_load=recovered:#{r3},kept:#{r4},#{r5} errors=#{errors.length}"

flaky.failing = false
outage_clock.advance(5.0)
puts "outage_recovered_again=#{resilient.on?("new_editor", 1)}"

# A broken callback fails no check, and reload! says whether it worked
flaky.failing = true
broken = SpinDial.new(flaky, flags: %w[new_editor], on_error: ->(_e) { raise ArgumentError, "mine" })
puts "broken_callback=#{broken.on?("new_editor", 1)} reload=#{broken.reload!}"
flaky.failing = false
puts "reload_again=#{broken.reload!}"

# While one thread waits for a slow store, the others go on with what they have
class SlowStore
  attr_accessor :delay

  def initialize = @delay = 0.0

  def load_into(snapshot)
    sleep @delay
    snapshot.put(SpinDial::FlagState.new(flag: "new_editor", mode: SpinDial::FlagState::ON))
  end
end
slow = SlowStore.new
slow_clock = SpinDial::ManualClock.new(0.0)
waiting = SpinDial.new(slow, flags: %w[new_editor], clock: slow_clock)
waiting.on?("new_editor")
slow_clock.advance(10.0)
slow.delay = 1.0
loader = Thread.new { waiting.on?("new_editor") }
sleep 0.2
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
answer = waiting.on?("new_editor")
puts "others_go_on=#{answer},#{Process.clock_gettime(Process::CLOCK_MONOTONIC) - started < 0.5},#{loader.value}"

# 6. Concurrent threads: two changes at once both survive
t_store = SpinDial.memory_store
t_dial = SpinDial.new(t_store, flags: %w[new_editor], refresh_seconds: 0.0)
t1 = Thread.new { t_dial.allow("new_editor", 101) }
t2 = Thread.new { t_dial.allow("new_editor", 202) }
t3 = Thread.new { t_dial.set("new_editor", percent: 12.5) }
t1.join
t2.join
t3.join
st = t_dial.status("new_editor")
puts "threads_both_survive=#{st.allowed_ids.join(",")} pct=#{st.percent}"

# 7. RoadCLI operator commands
cli = FakeCLI.new
out = CaptureIO.new
err = CaptureIO.new
cli_dial = SpinDial.new(SpinDial.memory_store, flags: %w[new_editor fast_search])
SpinDial::RoadCLI.register(cli, cli_dial, out:, err:)
c1 = cli.run("dial set", %w[new_editor 5.25])
c2 = cli.run("dial allow", %w[new_editor 42])
c3 = cli.run("dial on", %w[fast_search])
c4 = cli.run("dial list", [])
c5 = cli.run("dial disallow", %w[new_editor 42])
c6 = cli.run("dial off", %w[new_editor])
c_bad = cli.run("dial set", %w[new_editor nope])
c_unk = cli.run("dial on", %w[unknown_flag])
puts "cli_codes=#{c1},#{c2},#{c3},#{c4},#{c5},#{c6},#{c_bad},#{c_unk}"
puts "cli_out=#{out.lines.join(" | ")}"
puts "cli_err=#{err.lines.join(" | ")}"

# RoadCLI with lazy connector (opens/closes per command)
conn_store = SpinDial.memory_store
connector = DialConnector.new(conn_store, %w[new_editor])
conn_cli = FakeCLI.new
conn_out = CaptureIO.new
conn_err = CaptureIO.new
SpinDial::RoadCLI.register(conn_cli, connector, out: conn_out, err: conn_err)
cc1 = conn_cli.run("dial set", %w[new_editor 10])
cc2 = conn_cli.run("dial list", [])
puts "cli_conn=#{cc1},#{cc2} opens=#{connector.opens} closes=#{connector.closes} out=#{conn_out.lines.join(" | ")}"

down_store = FlakyStore.new(SpinDial.memory_store)
down_store.failing = true
down_cli = FakeCLI.new
down_out = CaptureIO.new
down_err = CaptureIO.new
SpinDial::RoadCLI.register(down_cli, SpinDial.new(down_store, flags: %w[new_editor], on_error: ->(e) { e }), out: down_out, err: down_err)
puts "cli_down=#{down_cli.run("dial list", [])} out=#{down_out.lines.length} err=#{down_err.lines.join}"

# 8. Validation guards
puts "guard_unknown=#{refusal { dial.on?("typo", 1) }}"
puts "guard_empty_flags=#{refusal { SpinDial.new(store, flags: []) }}"
puts "guard_pct_high=#{refusal { dial.set("new_editor", percent: 101) }}"
puts "guard_pct_step=#{refusal { dial.set("new_editor", percent: 1.005) }}"
puts "guard_actor_empty=#{refusal { dial.allow("new_editor", "") }}"
puts "guard_refresh_neg=#{refusal { SpinDial.new(store, flags: %w[a], refresh_seconds: -1) }}"
