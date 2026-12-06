# frozen_string_literal: true

module ShownHints
  module_function

  def on(text, line_text, hints)
    lines = text.lines
    line = lines.index { |candidate| candidate.include?(line_text) }
    here = hints.select { |hint| hint[:position][:line] == line }.sort_by { |hint| -hint[:position][:character] }
    here.reduce(lines[line].chomp.dup) { |code, hint| code.insert(hint[:position][:character], label(hint)) }.strip
  end

  def label(hint)
    "#{" " if hint[:paddingLeft]}#{hint[:label]}#{" " if hint[:paddingRight]}"
  end
end
