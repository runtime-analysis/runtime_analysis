# frozen_string_literal: true

module RecordedValues
  DOMAIN = <<~RUBY
    module Vx
      class Lesson
        attr_reader :title, :minutes

        def initialize(title, minutes)
          @title = title
          @minutes = minutes
        end

        def summary = "\#{title} (\#{minutes} min)"
      end

      class Catalog
        def initialize(lessons)
          @lessons = lessons
        end

        def find(title) = @lessons.find { |lesson| lesson.title == title }
        def all = @lessons
      end

      class Planner
        def initialize(catalog)
          @catalog = catalog
        end

        def plan(title)
          lesson = @catalog.find(title)
          return nil unless lesson

          heading = lesson.summary
          announce(heading, lesson)
        end

        def announce(text, lesson)
          "\#{text}: \#{lesson.title}"
        end

        def total_minutes
          total = 0
          @catalog.all.each do |lesson|
            total += minutes_of(lesson)
          end
          total
        end

        def minutes_of(lesson) = lesson.minutes

        def titles
          @catalog.all.map { |lesson| lesson.title }
        end

        def shouted
          names = titles.map { |title| title.upcase }
          lengths = titles.flat_map { |title| [title.length] }
          [names, lengths]
        end
      end

      class Event
        def initialize(payload)
          @payload = payload
        end

        def method_missing(name, *)
          name.start_with?("payload_") ? @payload[name.to_s.delete_prefix("payload_").to_sym] : super
        end

        def respond_to_missing?(name, include_private = false)
          name.start_with?("payload_") || super
        end
      end

      class Badge
        def initialize(name)
          @name = name
        end
      end

      class Registry
        def self.default = new
        def award(kind, name) = kind.new(name)
        def kinds = [Badge]
      end

      class Listener
        def created(event)
          const_name = event.payload_type.downcase.capitalize
          label = "\#{const_name}Creation"
          width = label.length + 2
          shouted = const_name.upcase
          empty = shouted.empty?
          [label, width, shouted, empty]
        end
      end
    end
  RUBY
end
