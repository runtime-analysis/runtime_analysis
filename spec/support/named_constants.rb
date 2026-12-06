# frozen_string_literal: true

module NamedConstants
  def [](name) = const_get(name)
end
