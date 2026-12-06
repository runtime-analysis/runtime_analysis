# runtime_analysis

A stack trace tells you where a nil was used. `ra where_nil_comes_from` tells you which method
returned it, in which recorded runs, and what raised afterwards:

```text
NoMethodError: undefined method 'unlock!' for nil
  app/models/scheduler.rb:13:in 'advance'
```

```text
$ ra where_nil_comes_from Curriculum#next_after

Curriculum#next_after
· nil returns and nil arguments
Curriculum#next_after  returned nil
  1 of 31 app runs · 0 of 2 spec calls
  1 of 1 unwound with NoMethodError in Scheduler#advance (app/models/scheduler.rb:13)
  otherwise returned Book
```

`next_after` returned nil once, in a request, and in none of its specs. That run is the one that
raised.

This gem is the recorder. It runs inside your tests or your app and writes down each call your code
makes: who called which method, from which line, with which classes, and what came back. The `ra`
binary reads that recording and answers questions from it, in your terminal, for your coding agent
over MCP and in your editor over LSP.

## Install

```sh
curl -fsSL https://www.runtimeanalyz.ing/install.sh | sh   # the ra binary, and a walk through sign-in and the recorder gem
ra record                                                   # runs your tests once and changes no file in your project
ra verify_mock spec                                         # the stubs that differ from your real code
```

The installer offers `gem install runtime_analysis` for the Ruby your project runs on. You do not
add the gem to your Gemfile to try it: `ra record` loads it into the command, and `git status`
shows nothing new afterwards. The gem ships no executable, so the binary is the only `ra`.

## The free tools

One line from each, on the
[example Rails app](https://github.com/runtime-analysis/rails_example):

```text
$ ra where_nil_comes_from Curriculum#next_after
  1 of 1 unwound with NoMethodError in Scheduler#advance (app/models/scheduler.rb:13)
$ ra verify_mock spec/models/enrollment_spec.rb
  the real one returns an Array whose elements receive #unlocked?, #title
$ ra what_calls Finance::Accounts#debit
  Transfer#call                  app/services/transfer.rb:9           5  via public_send
$ ra what_it_receives Report#summary_line
    classes   Book 65 · RSpec::Mocks::InstanceVerifyingDouble 1
$ ra who_actually_answered app/billing/billing/checkout.rb:15
never answered here    Mailer::Legacy, SlackNotifier, SmsNotifier
```

They need a free account, made the first time `ra login` runs. The 29 Pro tools read the same
recording; [www.runtimeanalyz.ing](https://www.runtimeanalyz.ing) lists them with their prices.

## In your process

The recorder wraps each method defined under `app` and `lib` and writes a row for each call to
files in `tmp/runtime_analysis`. A C extension does the wrapping and a thread of its own does the
writing, so your code never waits on the disk. When the buffer is full a row is dropped and
counted. An exception your method raises reaches your code unchanged.

It writes class names, method names, file paths, line numbers, the ids Ruby gives objects during a
run, and exception classes. It never writes a value: no strings, numbers, attributes, SQL or
`inspect` output. It makes no network call.

### Probing a method's values

To tell whether a method is asked the same thing over and over, name it in `config.probe`, or in
`RUNTIME_ANALYSIS_PROBE` separated by commas, the way the tools print it: `Graph.run` for a class
method, `Order#total` for an instance method.

```ruby
RuntimeAnalysis.configure { |c| c.probe = ["Pricing.rate", "Order#total"] }
```

Each call to a probed method also writes its receiver, its arguments and what it returned. An
Integer, Float, Symbol, `true`, `false`, `nil` or a String of up to 128 bytes is written as a hash
of the value and its class, so equal values match and the value itself is not in the file. Ruby
seeds `hash` afresh in each process, so two hashes compare only within the process that wrote them.
Any other object is written as its object id. Calls to other methods are recorded as before, and a
probed method costs more than the rest because it never takes the C extension's fast path.
`RUNTIME_ANALYSIS_PROBE=*` probes every method; it is there to measure the cost and nothing else.

On Redmine's 5,917 tests, recording at the lowest tier used 15.9% more CPU than not recording.
[What recording costs](https://www.runtimeanalyz.ing/performance) has the rest of the
measurements.

It runs on CRuby 3.2 and later, on Linux and macOS, and installing it needs a C compiler and make.
A project's source is read with prism 1.3 and later, prism 2 included, its Sorbet sigs with
sorbet-runtime 0.5.11162 and later, and its RBS files with rbs 3.8 and later, rbs 4 included. The
suite runs against the oldest and the newest of each.

## In production

On a server, record only the requests that fail:

```ruby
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
```

A healthy request writes nothing, and a failed one is written as one file. In a Rails app the gem
puts its middleware first in the stack, and an ActiveJob job or a rake task that raises is kept
too. For Sidekiq, add the `runtime_analysis-sidekiq` gem.

The second block is how the recorder learns which requests failed: your error tracker tells it,
from the tracker's own callback. That one is for Sentry.
[Configuration](https://www.runtimeanalyz.ing/configuration#your-error-tracker) has Honeybadger's,
and a prompt that has your coding agent write the callback for any other tracker. An error that is
a method called on nil then arrives at the tracker with a `nil_origin` context:

> `upcase` was called on nil returned by Account#nickname (app/models/account.rb:6), in
> Report#title, during GET /title

The context also says what kind of nil it was and the line it came from: a NULL column, a lookup
that matched nothing, a missing key, an unset `ENV` variable. For a NULL column it lists up to five
lines of your code that could have written it. Most of that is read from an index that
`ra nil_index` builds from your source in CI or at deploy, into
`config/runtime_analysis/nil_index.json`. All of it is in this gem, with no licence check, and it
goes to your own tracker and nowhere else.

`c.ring` is the most one request can hold on each recording thread, in bytes or as `"2MB"`, and 8MB
when you leave it out. `RuntimeAnalysis.stats[:largest_request]` says how much your largest request
took. An exception raised inside the recorder is caught and counted in `stats[:errors]`, your call
carries on, and after ten of them the recorder switches itself off for the process.

Nobody has run it in production yet. A Rails server has frozen with the gem enabled in development,
under concurrent requests during a code reload.
[Questions](https://www.runtimeanalyz.ing/questions#can-it-take-my-app-down) covers both and the
other limits.

## Source

This gem's source is at
[github.com/runtime-analysis/runtime_analysis](https://github.com/runtime-analysis/runtime_analysis).
Configuration, CI setup, tiers, errors-only recording and adaptive mode are described at
[www.runtimeanalyz.ing/configuration](https://www.runtimeanalyz.ing/configuration), and what
leaves your machine at [www.runtimeanalyz.ing/data](https://www.runtimeanalyz.ing/data).

## License

Copyright (c) 2026. All rights reserved. Licensed by Espíritos Algébricos – Unipessoal Lda under the
[PolyForm Shield License 1.0.0](LICENSE.txt). The source is available: you may use it, change it and
share it for any purpose except providing a product that competes with it.
