# SpinDial

Feature flags you can turn up slowly from 0.01% to 100%, allow for specific people, or shut off for everyone — a CRuby and Spinel replacement for `flipper`.

> Flags are not permissions. Never use a feature flag to guard private data, and remove a flag once everyone has it.

## Install

```ruby
# Gemfile
gem "spin-dial"
```

```toml
# spin.toml
[dependencies]
spin-dial = { git = "https://github.com/rubyspins/spin-dial.git", ref = "v0.1.0" }
```

## Usage

```ruby
require "spin_dial"

store = SpinDial.memory_store
DIAL = SpinDial.new(store, flags: %w[new_editor fast_search], refresh_seconds: 5.0) do |change|
  puts "flag changed: #{change}"
end

DIAL.set("new_editor", percent: 5)
DIAL.allow("new_editor", 42)         # always on for this person
DIAL.on?("new_editor", user.id)      # true for 42 and 5% of ids
DIAL.on("new_editor")                # everyone (including checks with no actor)
DIAL.off("new_editor")               # nobody, even those allowed
```

### Rules and split

- **Declared flags only:** checking or changing an unlisted flag raises `ArgumentError`. A declared flag with nothing saved is off.
- **Precedence:** off wins (even over allowed people), then allowed people, then the percentage (in `0.01%` steps). `allow` on a flag that was turned off is kept, but the flag stays off until `set` or `on`. Without an actor, only `on` (100%) returns `true`.
- **Stable split:** `Zlib.crc32("#{flag}:#{actor_id}") % 10_000`. Ids are `Integer` or non-empty `String` (`42` and `"42"` are the same person). Raising a percentage never removes anyone; lowering never adds anyone; each flag has an independent split.
- **Caching & outages:** reads use an in-memory snapshot reloaded at most once every `refresh_seconds` (default `5.0`s — turning a flag off in another process takes up to `refresh_seconds` to propagate) and reset automatically after `fork`. If the store is down, the last known snapshot stays active; if none was ever loaded, flags answer off. The error is reported once per outage, to `on_error:` or as a warning. While one thread reloads, the others go on with the flags they have. `reload!` says whether it worked.

### Spinoff store (SQLite and PostgreSQL)

Core `spin-dial` has no dependencies. Require `spin_dial/spinoff` to persist flags with `spin-off` (no raw SQL):

```ruby
require "spin_dial/spinoff"

SpinDial::SpinoffStore.install(db) # creates spin_dial_flags and spin_dial_allows
DIAL = SpinDial.new(SpinDial::SpinoffStore.new(db), flags: %w[new_editor fast_search])
```

### Road::CLI commands

```ruby
require "spin_dial/road_cli"

SpinDial::RoadCLI.register(cli, DIAL) # or pass a connector implementing #with_dial { |dial| ... }
# Adds: dial list, dial set FLAG PERCENT, dial on FLAG, dial off FLAG,
#       dial allow FLAG ID, dial disallow FLAG ID
```

## Not supported

Web UI, A/B test statistics, custom groups/rules by country or plan, schedules, non-boolean flag values, and reading Flipper's tables.

## Verify

```sh
./bin/verify --index
./bin/lint
./bin/strict
./bin/check_stores
```
