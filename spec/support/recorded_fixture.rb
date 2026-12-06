# frozen_string_literal: true

require_relative "named_constants"
require "fileutils"
require_relative "scratch_directory"

module RecordedFixture
  DOMAIN = <<~RUBY
    module Fx
      class Book
        attr_reader :title, :weeks

        def initialize(title, weeks:, unlocked: true)
          @title = title
          @weeks = weeks
          @unlocked = unlocked
        end

        def unlocked? = @unlocked
        def unlock!(_student) = self
      end

      class Curriculum
        attr_reader :books

        def self.for(_student) = new([Book.new("Algebra", weeks: 3), Book.new("Geometry", weeks: 4, unlocked: false)])
        def initialize(books) = @books = books
        def unlocked_for(student) = books.select { |book| eligible?(book, student) }
        def eligible?(_book, _student) = true
        def next_after(book) = books[books.index(book) + 1]
        def weeks_for(book) = book.weeks
        def archived_books = []
      end

      class Enrollment
        attr_reader :curriculum, :student

        def initialize(curriculum:, student:)
          @curriculum = curriculum
          @student = student
        end

        def unlock_next = curriculum.unlocked_for(student).select(&:unlocked?).map(&:title)
      end

      class Scheduler
        def advance(enrollment, book) = enrollment.curriculum.next_after(book).unlock!(enrollment.student)
      end

      class Report
        def summary_line(book) = "\#{book.title} \u00b7 \#{book.weeks} weeks"
        def legacy_totals = 0
      end
    end
  RUBY

  module_function

  def dir
    @dir ||= record!
  end

  def record!
    dir = ScratchDirectory.make("ra-fixture")
    domain = write_domain(dir)
    configure(dir, File.dirname(domain))
    RuntimeAnalysis.start!
    load domain
    scenario
    RuntimeAnalysis.finish!
    File.join(dir, "recording")
  end

  def write_domain(dir)
    path = File.join(dir, "app", "fx.rb")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, DOMAIN)
    path
  end

  def configure(dir, app_dir)
    RuntimeAnalysis.instance_variable_set(:@configuration, nil)
    RuntimeAnalysis.configure do |c|
      c.included = [app_dir]
      c.recording_dir = File.join(dir, "recording")
      c.tier = 4
      c.environment = "test"
      c.label = "fixture"
    end
  end

  def scenario
    curriculum = fx[:Curriculum].for(:student)
    enrollment = fx[:Enrollment].new(curriculum: curriculum, student: :student)
    RuntimeAnalysis.with_entry_point("./spec/models/enrollment_spec.rb:8") { enrollment.unlock_next }
    RuntimeAnalysis.with_entry_point("./spec/models/curriculum_spec.rb:40") { curriculum.archived_books }
    3.times do |visit|
      RuntimeAnalysis.with_entry_point("GET /dashboard (DashboardController#show)") { dashboard(enrollment, visit) }
    end
  end

  def dashboard(enrollment, visit)
    enrollment.unlock_next
    enrollment.curriculum.books.each { |book| fx[:Report].new.summary_line(book) }
    advance_past_the_end(enrollment) if visit.zero?
  end

  def advance_past_the_end(enrollment)
    fx[:Scheduler].new.advance(enrollment, enrollment.curriculum.books.last)
  rescue NoMethodError
    nil
  end

  def source = DOMAIN

  def fx = Fx.extend(NamedConstants)
end
