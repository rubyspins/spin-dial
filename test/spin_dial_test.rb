require "spin_dial"

puts "version=#{SpinDial::VERSION}"
puts "init_count=#{SpinDial.init_count}"
puts "ascii=#{SpinDial.label("ruby")}"
puts "trimmed=#{SpinDial.label("  spinel  ")}"
puts "unicode=#{SpinDial.label("ルビー ruby")}"
puts "tags=#{SpinDial.join_tags(["ruby", "", "  ", "ルビー", nil, "native"])}"
puts "empty_tags=#{SpinDial.join_tags([])}"

begin
  SpinDial.label("   ")
  puts "blank_error=missed"
rescue ArgumentError => e
  puts "blank_error=#{e.message}"
end

begin
  SpinDial.label(nil)
  puts "nil_error=missed"
rescue ArgumentError => e
  puts "nil_error=#{e.message}"
end
