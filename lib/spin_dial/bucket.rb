# frozen_string_literal: true
# strict: true

require "zlib"

module SpinDial
  # Deterministic 0.01% rollout bucketing and input normalization.
  # The hash formula (`Zlib.crc32("#{flag}:#{actor_id}") % 10_000`) is fixed across releases.
  module Bucket
    SCALE = 10_000

    def self.for(flag, actor)
      flag_str = normalize_flag(flag)
      actor_str = normalize_actor_id(actor)
      crc = Zlib.crc32("#{flag_str.b}:#{actor_str.b}").to_i # strict: allow Zlib.crc32 returns Integer
      crc % SCALE
    end

    def self.normalize_flag(flag)
      raise ArgumentError, "flag must be a non-empty String or Symbol" unless flag.is_a?(String) || flag.is_a?(Symbol)

      str = flag.to_s.strip # strict: allow String or Symbol flag name
      raise ArgumentError, "flag must not be empty" if str.empty?

      str
    end

    def self.normalize_actor_id(actor)
      if actor.is_a?(Integer)
        actor.to_s
      elsif actor.is_a?(String)
        str = actor.to_s # strict: allow validated String actor id
        raise ArgumentError, "actor id must not be empty" if str.empty?

        str
      else
        raise ArgumentError, "actor id must be an Integer or String"
      end
    end

    def self.percent_to_bps(percent)
      val = validate_finite_number(percent)
      raise ArgumentError, "percent must be between 0 and 100" if val < 0.0 || val > 100.0

      scaled = val * 100.0
      bps = scaled.round
      raise ArgumentError, "percent precision is 0.01% steps" if (scaled - bps.to_f).abs > 1e-6

      bps
    end

    def self.validate_finite_number(percent)
      raise ArgumentError, "percent must be a number between 0 and 100" unless percent.is_a?(Integer) || percent.is_a?(Float)

      val = percent.to_f # strict: allow Integer or Float percent
      raise ArgumentError, "percent must be a finite number between 0 and 100" if val.nan? || val.infinite?

      val
    end
    private_class_method :validate_finite_number

    def self.format_bps(bps)
      whole = bps / 100
      frac = bps % 100
      return "#{whole}%" if frac == 0

      frac_str = frac < 10 ? "0#{frac}" : frac.to_s
      "#{whole}.#{frac_str}%"
    end
  end
end
