require_relative "lib/spin_dial/version"

Gem::Specification.new do |spec|
  spec.name = "spin-dial"
  spec.version = SpinDial::VERSION
  spec.authors = ["Ruby Spins contributors"]
  spec.summary = "Feature flags with deterministic percentage rollouts and allowlists for CRuby and Spinel."
  spec.description = "Dial features up from 0.01% to 100%, allow specific actors, or shut a flag off for " \
                     "everyone (flipper equivalent). Zero-dependency core with optional Spinoff (SQLite and " \
                     "PostgreSQL) storage and Road::CLI commands on CRuby and Spinel."
  spec.license = "MIT"
  spec.homepage = "https://github.com/rubyspins/spin-dial"
  spec.metadata["changelog_uri"] = "https://github.com/rubyspins/spin-dial/blob/main/CHANGELOG.md"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.required_ruby_version = ">= 3.4"

  # Explicit file list works before the first git commit and ships both require spellings.
  spec.files = [
    "CHANGELOG.md",
    "LICENSE",
    "README.md",
    "spin.toml",
    "spin-dial.rb",
    "spin_dial.rb",
    *Dir.glob("spin_dial/*.rb", base: __dir__).sort,
    *Dir.glob("lib/**/*.rb", base: __dir__).sort,
    *Dir.glob("sig/**/*.rbs", base: __dir__).sort
  ].uniq
  spec.require_paths = ["lib"]
  # rbs -I sig validate checks the signatures in sig/ (bin/verify runs it).
  spec.add_development_dependency "rbs", ">= 3.4", "< 5"
  spec.metadata["rubygems_mfa_required"] = "true"
end
