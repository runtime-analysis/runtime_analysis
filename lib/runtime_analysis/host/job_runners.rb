# frozen_string_literal: true

module RuntimeAnalysis
  module Host
    module JobRunners
      module ActiveJobExecution
        def perform_now = RuntimeAnalysis.job("#{self.class.name}#perform") { super }
      end

      module RakeTask
        def execute(*) = RuntimeAnalysis.job("rake #{name}") { super }
      end

      module_function

      def install
        rake_task&.prepend(RakeTask)
      end

      def active_job(base) = base.prepend(ActiveJobExecution)

      def rake_task
        Rake::Task if defined?(Rake::Task)
      end
    end
  end
end
