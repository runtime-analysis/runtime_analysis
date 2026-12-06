# Tell my error tracker where a nil came from

You are working in a Ruby app that has the `runtime_analysis` gem. Write the few lines that connect
it to the error tracker this app already uses, and prove they work. Change only
`config/initializers/runtime_analysis.rb`, and the `Gemfile` if step 5 says so.

## What the gem gives you

```ruby
RuntimeAnalysis.configure do |c|
  c.errors_only = true        # write only the requests that fail
  c.error_signal = :tracker   # a request has failed when the tracker reports an error
end

RuntimeAnalysis.reported(error) do |origin|
  # put origin on the tracker's event
end
```

`reported` keeps the request the error happened in. When the error is a method called on nil, it
calls the block with a Hash that says where the nil came from. For any other error the block is not
called. A block that raises is caught by the gem.

The Hash has `:sentence`, one line for a person, such as "`upcase` was called on nil returned by
Account#nickname (app/models/account.rb:6), in Report#title, during GET /title". It also has
`:called`, `:raised_in`, `:raised_at`, `:returned_by`, `:returned_at`, `:request`, `:kind`, and
others that depend on the kind of nil. Put the whole Hash on the event under the name `nil_origin`.
If the tracker has searchable tags, tag the event `nil_origin` with `origin[:returned_by]` when
that key is there.

## Rules

- Call `reported` where the tracker has already decided to send the error, after its own ignore
  rules. An error the tracker drops must not reach `reported`, or its request is written for nothing.
- Add to the tracker's callbacks. If the app already has a callback of the same kind, leave it
  working.
- Leave the error's message, backtrace and grouping as the tracker made them.
- Do nothing slow in the block: no network, no database, no logging to a remote service.

## Steps

1. Find the tracker and its version in `Gemfile.lock`. If the app has none, stop and say so.
2. Read how that version calls back before it sends an error, in the installed gem's own source
   (`bundle info <gem> --path`). Do not go by memory: these callbacks change between versions.
3. Read the app's existing tracker configuration, so that you add to it.
4. Write `config/initializers/runtime_analysis.rb`. If the file exists, keep what is in it.
5. If `Gemfile.lock` has `sidekiq`, add `gem "runtime_analysis-sidekiq"` to the `Gemfile`.
6. Prove it. With the tracker's own test transport or backend, so that nothing is sent, run code
   that calls a method on a nil that one of the app's methods returned, let the tracker report
   it, and show the event's `nil_origin`. If the app has a test suite, do this in a test and leave
   the test in place.
7. Report: the tracker and version you read, the callback you used and why it runs after the
   ignore rules, the file you wrote, and the `nil_origin` from step 6.

## Two that are already written

For Sentry, last run on 2026-11-29 against sentry-ruby and sentry-rails 7.3, in a Rails app:

```ruby
Sentry.add_global_event_processor do |event, hint|
  RuntimeAnalysis.reported(hint.is_a?(Hash) && hint[:exception]) do |origin|
    event.contexts[:nil_origin] = origin
    event.tags = event.tags.merge(nil_origin: origin[:returned_by]) if origin[:returned_by]
  end
  event
end
```

For Honeybadger, written against 6.10.2 on 2026-11-28 and never run. Its `before_notify` runs before
its ignore rules, which is why the first line is there:

```ruby
Honeybadger.configure do |config|
  config.before_notify do |notice|
    next if notice.ignore?

    RuntimeAnalysis.reported(notice.exception) do |origin|
      context = notice.context || {}
      notice.context = { nil_origin: origin }.merge(context) if context.is_a?(Hash)
    end
  end
end
```

If this app's version of either differs, check the callback still exists and still runs where
these assume.
