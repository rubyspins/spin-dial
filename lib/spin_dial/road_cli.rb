# frozen_string_literal: true
# strict: true

require_relative "../spin_dial"

module SpinDial
  # Operator commands for Road::CLI (or any CLI implementing #command(name, desc, &block)).
  # Accepts either a Dial directly or a connector object responding to #with_dial { |dial| ... }.
  module RoadCLI
    def self.register(cli, target, out: $stdout, err: $stderr)
      register_read_commands(cli, target, out:, err:)
      register_toggle_commands(cli, target, out:, err:)
      register_actor_commands(cli, target, out:, err:)
      cli
    end

    def self.register_read_commands(cli, target, out:, err:)
      cli.command("dial list", "List all feature flags and their current state") do |args| # strict: allow CLI registration
        run_list(target, args, out:, err:)
      end
      nil
    end
    private_class_method :register_read_commands

    def self.register_toggle_commands(cli, target, out:, err:)
      cli.command("dial set", "Set rollout percentage (0 to 100 in 0.01% steps)") do |args| # strict: allow CLI registration
        run_set(target, args, out:, err:)
      end
      cli.command("dial on", "Turn a feature flag on for everyone") do |args| # strict: allow CLI registration
        run_toggle(target, :on, args, out:, err:)
      end
      cli.command("dial off", "Turn a feature flag off for everyone") do |args| # strict: allow CLI registration
        run_toggle(target, :off, args, out:, err:)
      end
      nil
    end
    private_class_method :register_toggle_commands

    def self.register_actor_commands(cli, target, out:, err:)
      cli.command("dial allow", "Always allow a flag for one person") do |args| # strict: allow CLI registration
        run_actor(target, :allow, args, out:, err:)
      end
      cli.command("dial disallow", "Remove a person from a flag allowlist") do |args| # strict: allow CLI registration
        run_actor(target, :disallow, args, out:, err:)
      end
      nil
    end
    private_class_method :register_actor_commands

    def self.with_dial(target)
      return yield(target) if target.is_a?(Dial)

      target.with_dial { |dial| yield(dial) } # strict: allow connector object yielding Dial
    end
    private_class_method :with_dial

    def self.run_list(target, args, out:, err:)
      return usage(err, "usage: dial list") unless args.empty?

      read = false
      with_dial(target) do |dial|
        read = dial.reload!
        dial.list.each { |state| out.puts state.summary } if read # strict: allow output stream
      end
      return 0 if read

      err.puts "the flags could not be read" # strict: allow error stream
      1
    end
    private_class_method :run_list

    def self.run_set(target, args, out:, err:)
      return usage(err, "usage: dial set FLAG PERCENT") unless args.length == 2

      flag = args[0].to_s
      percent = parse_percent(args[1].to_s)
      return usage(err, "invalid percent: #{args[1].inspect}") if percent.nil?

      with_dial(target) do |dial|
        dial.set(flag, percent:)
        out.puts dial.status(flag).summary # strict: allow output stream
      end
      0
    rescue ArgumentError => e
      usage(err, e.message)
    end
    private_class_method :run_set

    def self.run_toggle(target, action, args, out:, err:)
      return usage(err, "usage: dial #{action} FLAG") unless args.length == 1

      flag = args[0].to_s
      with_dial(target) do |dial|
        action == :on ? dial.on(flag) : dial.off(flag)
        out.puts dial.status(flag).summary # strict: allow output stream
      end
      0
    rescue ArgumentError => e
      usage(err, e.message)
    end
    private_class_method :run_toggle

    def self.run_actor(target, action, args, out:, err:)
      return usage(err, "usage: dial #{action} FLAG ID") unless args.length == 2

      flag = args[0].to_s
      actor = args[1].to_s
      with_dial(target) do |dial|
        action == :allow ? dial.allow(flag, actor) : dial.disallow(flag, actor)
        out.puts dial.status(flag).summary # strict: allow output stream
      end
      0
    rescue ArgumentError => e
      usage(err, e.message)
    end
    private_class_method :run_actor

    def self.usage(err, message)
      err.puts message # strict: allow error stream
      2
    end
    private_class_method :usage

    def self.parse_percent(raw)
      return nil if raw.empty?

      dots = 0
      digits = 0
      raw.each_byte do |byte|
        if byte >= 48 && byte <= 57
          digits += 1
        elsif byte == 46
          dots += 1
          return nil if dots > 1
        else
          return nil
        end
      end
      return nil if digits == 0

      raw.to_f
    end
    private_class_method :parse_percent
  end
end
