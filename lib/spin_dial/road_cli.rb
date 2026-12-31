# frozen_string_literal: true
# strict: true

require_relative "../spin_dial"

module SpinDial
  # Operator commands for Road::CLI (or any CLI implementing #command(name, desc, &block)).
  module RoadCLI
    def self.register(cli, dial, out: $stdout, err: $stderr)
      register_read_commands(cli, dial, out:, err:)
      register_toggle_commands(cli, dial, out:, err:)
      register_actor_commands(cli, dial, out:, err:)
      cli
    end

    def self.register_read_commands(cli, dial, out:, err:)
      cli.command("dial list", "List all feature flags and their current state") do |args| # strict: allow CLI registration
        run_list(dial, args, out:, err:)
      end
      nil
    end
    private_class_method :register_read_commands

    def self.register_toggle_commands(cli, dial, out:, err:)
      cli.command("dial set", "Set rollout percentage (0 to 100 in 0.01% steps)") do |args| # strict: allow CLI registration
        run_set(dial, args, out:, err:)
      end
      cli.command("dial on", "Turn a feature flag on for everyone") do |args| # strict: allow CLI registration
        run_toggle(dial, :on, args, out:, err:)
      end
      cli.command("dial off", "Turn a feature flag off for nobody") do |args| # strict: allow CLI registration
        run_toggle(dial, :off, args, out:, err:)
      end
      nil
    end
    private_class_method :register_toggle_commands

    def self.register_actor_commands(cli, dial, out:, err:)
      cli.command("dial allow", "Always allow a flag for one person") do |args| # strict: allow CLI registration
        run_actor(dial, :allow, args, out:, err:)
      end
      cli.command("dial disallow", "Remove a person from a flag allowlist") do |args| # strict: allow CLI registration
        run_actor(dial, :disallow, args, out:, err:)
      end
      nil
    end
    private_class_method :register_actor_commands

    def self.run_list(dial, args, out:, err:)
      return usage(err, "usage: dial list") unless args.empty?

      dial.reload!
      dial.list.each { |state| out.puts state.summary } # strict: allow output stream
      0
    end
    private_class_method :run_list

    def self.run_set(dial, args, out:, err:)
      return usage(err, "usage: dial set FLAG PERCENT") unless args.length == 2

      flag = args[0].to_s
      percent = parse_percent(args[1].to_s)
      return usage(err, "invalid percent: #{args[1].inspect}") if percent.nil?

      dial.set(flag, percent:)
      out.puts dial.status(flag).summary # strict: allow output stream
      0
    rescue ArgumentError => e
      usage(err, e.message)
    end
    private_class_method :run_set

    def self.run_toggle(dial, action, args, out:, err:)
      return usage(err, "usage: dial #{action} FLAG") unless args.length == 1

      flag = args[0].to_s
      action == :on ? dial.on(flag) : dial.off(flag)
      out.puts dial.status(flag).summary # strict: allow output stream
      0
    rescue ArgumentError => e
      usage(err, e.message)
    end
    private_class_method :run_toggle

    def self.run_actor(dial, action, args, out:, err:)
      return usage(err, "usage: dial #{action} FLAG ID") unless args.length == 2

      flag = args[0].to_s
      actor = args[1].to_s
      action == :allow ? dial.allow(flag, actor) : dial.disallow(flag, actor)
      out.puts dial.status(flag).summary # strict: allow output stream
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
