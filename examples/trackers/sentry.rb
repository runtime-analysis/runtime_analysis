# frozen_string_literal: true

RuntimeAnalysis.configure do |c|
  c.errors_only = true
  c.error_signal = :tracker
end

Sentry.add_global_event_processor do |event, hint|
  RuntimeAnalysis.reported(hint.is_a?(Hash) && hint[:exception]) do |origin|
    event.contexts[:nil_origin] = origin
    event.tags = event.tags.merge(nil_origin: origin[:returned_by]) if origin[:returned_by]
  end
  event
end

RuntimeAnalysis.start!
