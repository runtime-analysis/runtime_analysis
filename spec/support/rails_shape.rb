# frozen_string_literal: true

module Rails
  def self.env = "shape"

  class Railtie
    Initializer = Struct.new(:name, :after, :block)

    class Configuration
      def after_initialize(&block)
        after_initialize_blocks << block
      end

      def after_initialize_blocks
        @after_initialize_blocks ||= []
      end
    end

    class << self
      def initializer(name, after: nil, &block)
        initializers << Initializer.new(name, after, block)
      end

      def initializers
        @initializers ||= []
      end

      def config
        @config ||= Configuration.new
      end

      def boot(app)
        railtie = new
        initializers.each { |initializer| railtie.instance_exec(app, &initializer.block) }
        config.after_initialize_blocks.each(&:call)
      end
    end
  end
end

module ActiveSupport
  class << self
    def on_load(name, &block)
      load_hooks[name] << block
    end

    def run_load_hooks(name, base)
      load_hooks[name].each { |hook| base.class_eval(&hook) }
    end

    def load_hooks
      @load_hooks ||= Hash.new { |hooks, name| hooks[name] = [] }
    end
  end

  class Reloader
    class << self
      def to_run(&block)
        callbacks[:run] << block
      end

      def to_complete(&block)
        callbacks[:complete] << block
      end

      def reload
        callbacks[:run].each(&:call)
        yield
      ensure
        callbacks[:complete].each(&:call)
      end

      def callbacks
        @callbacks ||= { run: [], complete: [] }
      end
    end
  end
end
