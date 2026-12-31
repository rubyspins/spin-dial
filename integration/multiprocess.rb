require "spin_dial/spinoff"

# Two-process integration check:
#   mode=writer DB_PATH FLAG ACTOR_ID PERCENT
#   mode=reader DB_PATH FLAG
mode = ARGV[0]
db_path = ARGV[1]

db = Spinoff.sqlite(db_path, journal_mode: "wal", busy_timeout: 5000)
SpinDial::SpinoffStore.install(db)
store = SpinDial::SpinoffStore.new(db)
dial = SpinDial.new(store, flags: %w[new_editor fast_search], refresh_seconds: 0.05)

if mode == "writer"
  actor = ARGV[2]
  percent = ARGV[3]
  dial.allow("new_editor", actor) unless actor.nil? || actor.empty?
  dial.set("new_editor", percent: percent.to_f) unless percent.nil? || percent.empty?
elsif mode == "reader"
  # Poll until both process writes are visible within the refresh window
  seen = false
  40.times do
    st = dial.status("new_editor")
    if st.allowed_ids.include?("p1") && st.allowed_ids.include?("p2") && st.percent_bps == 1500
      seen = true
      break
    end
    sleep 0.02
  end
  puts "multiprocess_ok=#{seen}"
end

db.close
