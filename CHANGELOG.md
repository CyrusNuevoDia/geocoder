[2.4.0] - 2026-12-01

### Changes

- Add `Geocoder.HttpClient.Req`, an optional HTTP client built on Req. HTTPoison
  stays the default; opt in with `worker_config: [http_client: Geocoder.HttpClient.Req]`
  and add `{:req, "~> 0.7"}` to your dependencies
- Emit telemetry events for geocoding requests (`[:geocoder, :request, ...]`,
  with cache hit/miss) and provider HTTP requests (`[:geocoder, :http, :request, ...]`).
  See `Geocoder.Telemetry`. This adds `telemetry` (`~> 1.0`) as a dependency
- Add routing strategies to `Geocoder.Supervisor`: with `strategy: :fallback` and a list
  of `:pools`, a call tries the next pool when one fails or times out; with
  `strategy: :split`, each call goes to a pool picked by `:weight` (random, or always the
  same for a given query with `sticky: true`). `Geocoder.call/2` and `Geocoder.call_list/2`
  are routed automatically. Adds the `[:geocoder, :route, ...]` telemetry events
- Add a `:name` option to `Geocoder.Supervisor`, so several supervisors (each with its
  own pool and store) can be started in the same application
- A per-call `worker_config` (`Geocoder.call(q, worker_config: [...])`) is now merged over
  the worker configuration of the pool instead of replacing it, as the README always
  said. Keys you do not pass (`:key`, `:http_client`, ...) now come from the pool and no
  longer fall back to the library defaults
- Add guides to the documentation: architecture, HTTP clients (including Req), multiple
  pools, falling back to another provider, splitting traffic and custom workers. Rework the README and fix
  outdated module documentation
- Fix the `:stream_to` option of `Geocoder.call/2`, which crashed the worker and never
  sent a result
- Fix `Geocoder.Providers.Fake` crashing the store when nothing is found: `call/2` now
  returns `{:error, nil}` and `call_list/2` returns `{:ok, []}`

[2.3.0] - 2026-11-30

### Changes

- Change minimum Elixir version to 1.17 and minimum Erlang/OTP version to 27.
  Elixir 1.16 and below top out at OTP 26, and OTP 26 and below are end-of-life.
- Prune the CI matrix to Elixir/OTP pairs that actually exist
- Allow `httpoison` 3.x in addition to 2.x, so downstream apps can opt into
  hackney 4 (which fixes several CVEs in hackney 1.x) without being forced onto it

[2.2.2] - 2025-07-18

### Changes

- Fix HTTPoison client to handle non-200 status codes

[2.2.1] - 2024-12-17

### Changes

- Fix Geocoder.Providers.Fake returns {:error, nil} when nothing is found on call_list/1 #131

[2.2.0] - 2024-12-16

### Changes

- Change minimum Elixir version to 1.14 as 1.13 is about to be no longer supported
- Package updates
- Support default worker configuration
- Fix some missing typespecs

[2.1.0] - 2024-12-16

### Changes

- Version was skipped accidentally. but same as 2.2.0

[2.0.1] - 2023-08-18

### Changes

- Updates Copyright

[2.0.0] - 2023-08-10

** BREAKING**

This version will break how the geocoder starts. While we have kept the API similar and proposed a forward change, you will still need to add geocoder to your application tree. See changes below on how to migrate.

### Changes

- Rearchitected per the the [Elixir recommendation](https://hexdocs.pm/elixir/library-guidelines.html#avoid-spawning-unsupervised-processes) as well as [Chris Keathley](https://keathley.io/blog/reusable-libraries.html). No more an application is started. Instead a `Geocoder.Supervisor` was created to supervise the necessary processes. Also all configurations are now removed from the :geocoder application. Instead it is all specified in the supervisor allowing for more flexibility and to even start multiple pools
- Added support for configurable http client. Currently implemented out of the box HTTPoison and Hackney. Defaults to HTTPoison.
- Added support for configurable JSON codec. Currently implemented out of the box Json and JSX. Defaults to Jason.
- Support multiple parallel supervisor (so you can potentially use multiple provider, each with their own pool)
- Consolidated configuration to not use Application.get_env
- Improved documentation in general
- Cleanup code and configured Credo to improve maintenance

### Migrating from 1.x versions

1. add to your supervising tree the geocoder supervisor
2. Convert your configuration to the new format (the one you had under `config :geocoder, ...`)
3. Remove all the `config :geocoder, ...` from your config/*

that's it! should just work out of the box as we will default the processes name for you to be compatible.

[1.1.6] - 2023-07-23

### Changes

- Update package dependencies (Towel)
- Add partial_match on Geocoder Response by @dev-cruz in #93

[1.1.5] - 2022-08-24

### Changes

- Misc doc changes by @kianmeng in #67
- Fix store child spec to accept config by @ckhrysze in #73
- Increase precision default by @sfusato in #91

[1.1.4] - 2021-09-15

### Changes

- Fix store child spec to accept config by @ckhrysze in #73

[1.1.3] - 2021-09-03

### Changes

- Add elixir 1.12 to test suite by in #72
- Add support for suburbs to OpenSteetMaps by @iloveitaly and @ancyturtle in #71

[1.1.2] - 2021-05-17

### Changes

- Elixir 1.11 support

For any  prior versions, see github commit directly
