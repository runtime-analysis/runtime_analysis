# frozen_string_literal: true

RuntimeAnalysis.configure do |c|
  c.errors_only = true
  c.error_signal = :tracker
end

Honeybadger.configure do |config|
  config.before_notify do |notice|
    next if notice.ignore?

    RuntimeAnalysis.reported(notice.exception) do |origin|
      context = notice.context || {}
      notice.context = { nil_origin: origin }.merge(context) if context.is_a?(Hash)
    end
  end
end

RuntimeAnalysis.start!
