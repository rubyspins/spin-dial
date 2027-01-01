# Changelog

## Unreleased

- The gem's files have no `# frozen_string_literal: true`: run Ruby with `--enable-frozen-string-literal` to freeze string literals, as Spinel does.

## 0.1.0

- Initial release: deterministic percentage feature flags and allowlists for CRuby and Spinel (`flipper` equivalent).
- Zero-dependency core with `SpinDial::MemoryStore`, fixed `Zlib.crc32("#{flag}:#{actor_id}") % 10_000` bucketing in 0.01% steps, bounded snapshot caching (`refresh_seconds`), outage fallback, and `on_change` audit callbacks.
- Optional `spin_dial/spinoff` store for SQLite and PostgreSQL using Spinoff dataset operations with no raw SQL and concurrency-safe writes.
- Optional `spin_dial/road_cli` operator commands (`dial list`, `dial set`, `dial on`, `dial off`, `dial allow`, `dial disallow`).
